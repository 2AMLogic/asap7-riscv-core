#!/usr/bin/env python3
"""Derive a klt `request.register_map` for one netlist module (issue #478).

Invoked by path (`python3 -I`), never imported by the flow. The netlist's
flip-flops carry generated instance names, so this pairs them with RTL state
bits by behaviour: both sides are simulated from reset with the same seeded
random inputs, and a gate flip-flop is mapped to the one gold bit whose value
trace its stored state equals or complements. The map is a hint only: klt's
SAT proof decides, and a wrong entry cannot prove anything.

The gate's flip-flop cell is evaluated here from its Liberty ff group
(next_state !D, clear !SETN, preset !RESETN, clear wins); it is kept as a
black box in Yosys so that its instance name survives.

usage: equiv_map.py --gold <v> --top <module> [--param K=V]... --gate <v>
                    --liberty <lib> --work <dir> --out <json>
"""
import argparse
import json
import os
import random
import subprocess

DFF = "DFFASRHQNx1_ASAP7_75t_R"
SEED, LANES, CYCLES = 478, 512, 256

GATES = {
    "$_BUF_": lambda m, a: a,
    "$_NOT_": lambda m, a: m ^ a,
    "$_AND_": lambda m, a, b: a & b,
    "$_NAND_": lambda m, a, b: m ^ (a & b),
    "$_OR_": lambda m, a, b: a | b,
    "$_NOR_": lambda m, a, b: m ^ (a | b),
    "$_XOR_": lambda m, a, b: a ^ b,
    "$_XNOR_": lambda m, a, b: m ^ a ^ b,
    "$_ANDNOT_": lambda m, a, b: a & (m ^ b),
    "$_ORNOT_": lambda m, a, b: a | (m ^ b),
    "$_MUX_": lambda m, a, b, s: (a & (m ^ s)) | (b & s),
}
INPUT_PORTS = ("A", "B", "S")


def yosys_json(script, out):
    subprocess.run(["yosys", "-q", "-p", f'{script}; write_json "{out}"'], check=True, capture_output=True)
    with open(out) as fh:
        return json.load(fh)["modules"]


class Design:
    """One flat module: combinational gates in order, and its flip-flops."""

    def __init__(self, module):
        self.ports = module["ports"]
        self.flops = []  # {name, q, d, set: [(bit, active level, value)]}
        gates = []
        for name, cell in module["cells"].items():
            kind, con = cell["type"], {k: v[0] for k, v in cell["connections"].items()}
            if kind == "$scopeinfo":
                continue
            if kind == DFF:
                # QN is the stored state IQN. Later entries win: clear over preset.
                self.flops.append({"name": name, "q": con["QN"], "d": con["D"], "invert": True,
                                   "async": [(con["RESETN"], 0, 1), (con["SETN"], 0, 0)]})
            elif kind.startswith("$_DFF_"):
                code = kind[len("$_DFF_"):-1]
                flop = {"name": name, "q": con["Q"], "d": con["D"], "invert": False, "async": []}
                if len(code) == 3:  # clock edge, reset level, reset value
                    flop["async"] = [(con["R"], int(code[1] == "P"), int(code[2]))]
                self.flops.append(flop)
            elif kind in GATES:
                gates.append((GATES[kind], [con[p] for p in INPUT_PORTS if p in con], con["Y"]))
            else:
                raise SystemExit(f"equiv_map: unsupported cell {kind} ({name})")
        producer = {y: i for i, (_, _, y) in enumerate(gates)}
        order, state = [], [0] * len(gates)
        for root in range(len(gates)):
            stack = [root]
            while stack:
                i = stack[-1]
                if state[i] == 2:
                    stack.pop()
                    continue
                state[i] = 1
                todo = [producer[b] for b in gates[i][1] if b in producer and state[producer[b]] != 2]
                if any(state[j] == 1 for j in todo):
                    raise SystemExit("equiv_map: combinational loop")
                if todo:
                    stack.extend(todo)
                else:
                    state[i] = 2
                    order.append(gates[i])
                    stack.pop()
        self.gates = order

    def simulate(self, stimulus, mask):
        """{flop name: the state after each edge, concatenated}."""
        state = {f["q"]: 0 for f in self.flops}
        trace = {f["name"]: 0 for f in self.flops}
        for cycle, inputs in enumerate(stimulus):
            values = {"0": 0, "1": mask, "x": 0, "z": 0}
            for port, p in self.ports.items():
                if p["direction"] == "input":
                    values.update(zip(p["bits"], inputs[port]))

            def settle():
                values.update(state)
                for fn, args, y in self.gates:
                    values[y] = fn(mask, *[values[a] for a in args])

            def asynchronous():
                for f in self.flops:
                    for bit, level, value in f["async"]:
                        on = values[bit] if level else mask ^ values[bit]
                        state[f["q"]] = (state[f["q"]] & (mask ^ on)) | (on if value else 0)

            settle()
            asynchronous()
            settle()
            captured = [mask ^ values[f["d"]] if f["invert"] else values[f["d"]] for f in self.flops]
            for f, v in zip(self.flops, captured):
                state[f["q"]] = v
            asynchronous()
            for f in self.flops:
                trace[f["name"]] |= state[f["q"]] << (cycle * LANES)
        return trace


def stimulus_for(ports, mask):
    """Seeded random inputs, one int of LANES bits per port bit; rst_ni is
    asserted in the first cycle only, and the clock is implicit."""
    rng = random.Random(SEED)
    names = sorted(n for n, p in ports.items() if p["direction"] == "input")
    out = []
    for cycle in range(CYCLES):
        out.append({n: [(mask if cycle else 0) if n == "rst_ni" else rng.getrandbits(LANES)
                        for _ in ports[n]["bits"]] for n in names})
    return out


def state_names(module, design):
    """{gold flop cell name: the klt identifier of its Q net}."""
    by_bit = {}
    for name, net in sorted(module["netnames"].items()):
        if net.get("hide_name"):
            continue
        for i, bit in enumerate(net["bits"]):
            by_bit.setdefault(bit, name if len(net["bits"]) == 1 else f"{name}[{i}]")
    return {f["name"]: by_bit[f["q"]] for f in design.flops}


def match(gold_trace, gate_trace, full):
    """(map {gate: gold}, unresolved gate {name: candidates}, unpaired gold,
    complemented gate names). An entry needs one gold candidate that no other
    gate flip-flop also claims."""
    index = {}
    for name, t in gold_trace.items():
        index.setdefault(t, []).append(name)
    candidates = {g: sorted(index.get(t, []) + index.get(full ^ t, [])) for g, t in gate_trace.items()}
    claims = {}
    for names in candidates.values():
        if len(names) == 1:
            claims[names[0]] = claims.get(names[0], 0) + 1
    mapping = {g: c[0] for g, c in candidates.items() if len(c) == 1 and claims[c[0]] == 1}
    unresolved = {g: c for g, c in candidates.items() if g not in mapping}
    unpaired = sorted(set(gold_trace) - set(mapping.values()))
    complemented = sorted(g for g, n in mapping.items() if gate_trace[g] != gold_trace[n])
    return mapping, unresolved, unpaired, complemented


def one_hot(gold_trace, gate_trace, unresolved, unpaired, full):
    """{gate flip-flop: "<register>==<value>"} for each unresolved flip-flop that
    tracks one value of an unpaired multi-bit gold register (or its
    complement): an FSM that synthesis re-encoded. register_map cannot state
    such a flip-flop; this records what it holds."""
    vectors = {}
    for name in unpaired:
        base, sep, index = name.partition("[")
        if sep:
            vectors.setdefault(base, {})[int(index[:-1])] = gold_trace[name]
    decoded = {}
    for base, bits in sorted(vectors.items()):
        if len(bits) > 8:
            continue
        for value in range(1 << len(bits)):
            t = full
            for i, trace in bits.items():
                t &= trace if value >> sorted(bits).index(i) & 1 else full ^ trace
            if t:
                decoded.setdefault(t, f"{base}=={value}")
    return {g: decoded.get(gate_trace[g]) or decoded[full ^ gate_trace[g]] for g in sorted(unresolved)
            if gate_trace[g] in decoded or full ^ gate_trace[g] in decoded}


def main(argv=None):
    ap = argparse.ArgumentParser()
    for flag in ("gold", "top", "gate", "liberty", "work", "out"):
        ap.add_argument("--" + flag, required=True)
    ap.add_argument("--param", action="append", default=[])
    args = ap.parse_args(argv)
    os.makedirs(args.work, exist_ok=True)
    params = "".join(f" -chparam {k} {v}" for k, v in (p.split("=", 1) for p in args.param))
    lower = "proc; flatten; memory_map; opt -nodffe -nosdff; dffunmap; techmap; simplemap"
    gold = yosys_json(f'read_verilog "{args.gold}"; hierarchy -top {args.top}{params}; {lower}',
                      os.path.join(args.work, "gold.json"))[args.top]
    gate = yosys_json(f'read_liberty -ignore_miss_func "{args.liberty}"; read_verilog "{args.gate}"; '
                      f"hierarchy -top {args.top}; blackbox {DFF}; flatten; proc; simplemap",
                      os.path.join(args.work, "gate.json"))[args.top]
    gold_d, gate_d = Design(gold), Design(gate)
    mask = (1 << LANES) - 1
    stimulus = stimulus_for(gold["ports"], mask)
    names = state_names(gold, gold_d)
    gold_trace = {names[k]: v for k, v in gold_d.simulate(stimulus, mask).items()}
    gate_trace = gate_d.simulate(stimulus, mask)
    full = (1 << (LANES * CYCLES)) - 1
    mapping, unresolved, unpaired, complemented = match(gold_trace, gate_trace, full)
    with open(args.out, "w") as fh:
        json.dump({
            "seed": SEED, "lanes": LANES, "cycles": CYCLES,
            "gold_bits": len(gold_trace), "gate_flip_flops": len(gate_trace), "mapped": len(mapping),
            "complemented": len(complemented),
            "unresolved_gate": {k: unresolved[k] for k in sorted(unresolved)},
            "unpaired_gold": unpaired,
            "one_hot_decode": one_hot(gold_trace, gate_trace, unresolved, unpaired, full),
            "register_map": {k: mapping[k] for k in sorted(mapping)},
        }, fh, indent=1)
        fh.write("\n")


if __name__ == "__main__":
    main()
