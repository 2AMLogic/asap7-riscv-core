#!/usr/bin/env python3
"""Per-module RTL-to-netlist equivalence for flow/core/equiv.sh (issues #461, #478).

Invoked by path (`python3 -I`), never imported. ASAP7 is a predictive PDK;
nothing here is fabricated or measured, and no timing is claimed.

usage: equiv_lib.py --netlist <v> --gold <converted.v> --liberty <lib>
                    --tool-versions <txt> --klt <cmd> --work <dir> --out <dir>
                    [--module <base>]... [--timeout-s N] [--map-dir <dir>]
       equiv_lib.py plant <netlist.v> <base>  (write the negative control to stdout)

Writes <out>/<module>.json (the klt equiv report), <out>/summary.json and, per
module, <out>/<module>.request.json (what klt was asked) and, for a module
with flip-flops, <out>/<module>.map.json (the register map, derived by
flow/core/equiv_map.py, or read from --map-dir).
Exit: 0 every requested module equivalent; 1 a replay-confirmed counterexample;
3 inconclusive
(missing module boundary, hash mismatch, timeout, tool error, unsupported, or a
failed or unconfirmed cell-model check).
"""
import argparse
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import time

TOP = "cve2_rv32imc_wrapper"
MODULES = (
    "cve2_decoder",
    "cve2_alu",
    "cve2_register_file_ff",
    "cve2_load_store_unit",
    "cve2_controller",
    "cve2_clock_gate",
)
DFF = "DFFASRHQNx1_ASAP7_75t_R"
LATCH = "DLLx1_ASAP7_75t_R"
MAPPER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "equiv_map.py")
# The gate side's Liberty reads in a klt stage-1 script: everything between
# stashing the gold design and reading the gate netlist.
IMPORT_RE = re.compile(r"^design -stash gold_design\n(.*?)^read_verilog ", re.M | re.S)

# A module header in a Yosys netlist: an escaped identifier ends at whitespace,
# a plain one may abut the port list.
MODULE_RE = re.compile(r"^module (\\\S+|[A-Za-z_][\w$]*)\s*\(.*?^endmodule$", re.M | re.S)

# Truth table of the two sequential cells, from their Liberty ff/latch groups.
# DFFASRHQNx1: next_state !D, clear !SETN (IQN=0), preset !RESETN (IQN=1),
# clear_preset_var1 L (clear wins), QN = IQN. DLLx1: transparent while CLK low.
# Releasing one asynchronous control while the other stays active is not tested:
# the edge-sensitive Verilog that write_verilog emits cannot express it.
CELL_TB = """module tb;
  reg C = 0, D = 0, R = 1, S = 1; wire QN, Q; integer bad = 0;
  %(dff)s f(.CLK(C), .D(D), .QN(QN), .RESETN(R), .SETN(S));
  %(latch)s l(.CLK(C), .D(D), .Q(Q));
  task want(input got, input exp); begin if (got !== exp) bad = bad + 1; end endtask
  task tick; begin #1 C = 1; #1 C = 0; #1; end endtask
  initial begin
    #1 R = 0; #1 want(QN, 1); tick; want(QN, 1); R = 1; #1 want(QN, 1);
    D = 1; tick; want(QN, 0); D = 0; tick; want(QN, 1); D = 1; tick; want(QN, 0);
    R = 0; #1 want(QN, 1); R = 1; #1;
    S = 0; #1 want(QN, 0); D = 0; tick; want(QN, 0); R = 0; #1 want(QN, 0);
    S = 1; R = 1; #1; tick; want(QN, 1);
    $display("%(dff)s=%%0d", bad);
    D = 1; #1 want(Q, 1); D = 0; #1 want(Q, 0); C = 1; D = 1; #1 want(Q, 0);
    C = 0; #1 want(Q, 1);
    $display("BAD=%%0d", bad);
  end
endmodule
""" % {"dff": DFF, "latch": LATCH}


def sha(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def base_name(name):
    """`$paramod$<hash>\\m` and `$paramod\\m\\P=v` both name module m."""
    name = name.lstrip("\\")
    return name.split("\\")[1] if name.startswith("$paramod") else name


def netlist_modules(text):
    """{escaped-name-without-backslash: module text}."""
    return {m.group(1).lstrip("\\"): m.group(0) for m in MODULE_RE.finditer(text)}


def leaf_module(mods, base):
    """Select the unique netlist leaf with the requested base name."""
    names = [n for n in mods if base_name(n) == base]
    if len(names) != 1:
        raise ValueError(f"netlist has {len(names)} module boundaries for {base} (need exactly 1)")
    body = mods[names[0]]
    for other in mods:
        if other != names[0] and re.search(r"^\s*\\?%s\s" % re.escape(other), body, re.M):
            raise ValueError(f"{base} instantiates netlist module {other}; not handled")
    return names[0], body


def extract(mods, base):
    """(netlist name, module text renamed to <base>) or (None, reason)."""
    try:
        name, body = leaf_module(mods, base)
    except ValueError as exc:
        return None, str(exc)
    return name, MODULE_RE.sub(
        lambda m: m.group(0).replace("module " + m.group(1), "module " + base, 1), body) + "\n"


def plant(netlist, base):
    """Change the first AND2x2 instance in the same leaf module a proof would select."""
    _, body = leaf_module(netlist_modules(netlist), base)
    changed, count = re.subn(r"^([ \t]*)AND2x2_ASAP7_75t_R(?=[ \t]+\S+\s*\()",
                             r"\g<1>OR2x2_ASAP7_75t_R", body, count=1, flags=re.MULTILINE)
    if not count:
        raise ValueError(f"no AND2x2 instance found in {base}")
    return netlist.replace(body, changed, 1)


def replay_confirmed(report):
    trace = report.get("counterexample")
    return isinstance(trace, dict) and trace.get("confirmed_by_simulation") is True


def verdict(returncode, report):
    status = report.get("status") if isinstance(report, dict) else None
    if returncode == 0 and status == "equivalent":
        return "equivalent"
    if returncode == 3 and status == "counterexample" and replay_confirmed(report):
        return "not_equivalent"
    return "inconclusive"


def register_count(report):
    """Matched flip-flops as klt's coverage block states them; never a guessed 0."""
    regs = ((report or {}).get("coverage") or {}).get("registers")
    if not regs:
        return "not reported"
    if regs.get("gold") == 0 and regs.get("gate") == 0:
        return "not applicable (no registers)"
    return {k: regs.get(k) for k in ("gold", "gate", "compared")}


def overall(verdicts):
    if "not_equivalent" in verdicts:
        return 1
    return 0 if verdicts and all(v == "equivalent" for v in verdicts) else 3


def check_summary(path, status, module=None):
    """Does this run's summary substantiate the exit code (and any named mismatch)?"""
    try:
        with open(path) as src:
            summary = json.load(src)
        modules = summary["modules"]
        if not isinstance(modules, dict) or summary["exit_status"] != status:
            return False
        if status == 1:
            results = [modules[module]] if module is not None else modules.values()
            return any(isinstance(m, dict) and m.get("verdict") == "not_equivalent"
                       and m.get("replay_confirmed") is True for m in results)
        return status in (0, 3)
    except (OSError, ValueError, KeyError, TypeError):
        return False


def recorded_hash(tool_versions):
    with open(tool_versions) as fh:
        m = re.search(r"^converted_verilog:\s*sha256:([0-9a-f]{64})", fh.read(), re.M)
    return m.group(1) if m else None


def elaborated_parameters(gold, work):
    """{module name: {param: int}} of the design elaborated from the top."""
    out = os.path.join(work, "hierarchy.json")
    subprocess.run(
        ["yosys", "-q", "-p", f'read_verilog "{gold}"; hierarchy -top {TOP}; proc; write_json "{out}"'],
        check=True, capture_output=True)
    with open(out) as fh:
        design = json.load(fh)["modules"]
    return {n: {k: int(v, 2) for k, v in (m.get("parameter_default_values") or {}).items()}
            for n, m in design.items()}


def tool_identity(command):
    """Read provenance from the same klt command selected for this proof."""
    def metadata(*args):
        try:
            result = subprocess.run([*command, *args, "--format", "json"], check=True,
                                    capture_output=True, text=True)
            payload = json.loads(result.stdout)
        except (OSError, ValueError, subprocess.CalledProcessError):
            return {}
        return payload if isinstance(payload, dict) else {}

    build = metadata("version")
    commit = build.get("git_commit")
    if not isinstance(commit, str) or not re.fullmatch(r"[0-9a-f]{40}", commit):
        commit = "unknown"
    elif build.get("dirty") is True:
        commit += " (dirty)"
    python = metadata("env-provenance", "emit").get("python_version")
    runtime = f"Python {python}" if isinstance(python, str) and python else "unknown"
    print(f"klt_source:   {commit}")
    print(f"klt_python:   {runtime}")


def run_klt(klt, d, timeout_s):
    """(exit status, report) of `klt equiv request.json` run in d."""
    try:
        proc = subprocess.run(
            shlex.split(klt) + ["equiv", "request.json", "--format", "json"],
            cwd=d, capture_output=True, text=True, timeout=6 * timeout_s + 600)
        rc, stdout, stderr = proc.returncode, proc.stdout, proc.stderr
    except (subprocess.TimeoutExpired, OSError) as exc:
        rc, stdout, stderr = None, "", str(exc)
    try:
        report = json.loads(stdout)
    except ValueError:
        report = None
    if not isinstance(report, dict):
        report = {"error": "klt equiv produced no JSON report object", "exit": rc, "stderr": stderr[-2000:]}
    return rc, report


def proof_import(d, report):
    """The resolved Yosys executable and its stage-1 Liberty reads, if both are known."""
    yosys = report.get("yosys_binary")
    if not isinstance(yosys, str) or not os.path.isabs(yosys):
        return None
    try:
        with open(os.path.join(d, ".klt", "equiv", "equiv_seq_stage1.ys")) as fh:
            m = IMPORT_RE.search(fh.read())
    except OSError:
        return None
    return (yosys, m.group(1)) if m else None


def probe_import(klt, liberty, work):
    """Ask klt to prove a two-cell netlist against itself and return the
    Yosys executable and Liberty reads used in that proof."""
    d = os.path.join(work, "cell_probe")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "probe.v"), "w") as fh:
        fh.write("module probe(input c, input d, input r, input s, output qn, output q);\n"
                 f"  {DFF} f(.CLK(c), .D(d), .QN(qn), .RESETN(r), .SETN(s));\n"
                 f"  {LATCH} l(.CLK(c), .D(d), .Q(q));\nendmodule\n")
    side = {"sources": ["probe.v"], "top": "probe", "liberty": liberty}
    with open(os.path.join(d, "request.json"), "w") as fh:
        json.dump({"gold": side, "gate": side, "engine": "yosys-sequential"}, fh)
    _, report = run_klt(klt, d, 120)
    return proof_import(d, report)


def check_cell_models(yosys, reads, work, label):
    """Truth-table mismatches of the sequential cells imported by the Yosys
    commands `reads`, per cell and in total (BAD); 0 total means they simulate
    as their Liberty groups state."""
    cells = os.path.join(work, f"cells_{label}.v")
    script = os.path.join(work, f"cells_{label}.ys")
    with open(script, "w") as fh:
        fh.write(f'{reads.rstrip()}\nwrite_verilog -noattr "{cells}"\n')
    subprocess.run([yosys, "-q", "-s", script], check=True, capture_output=True)
    with open(cells) as fh:
        mods = netlist_modules(fh.read())
    tb = os.path.join(work, f"cell_tb_{label}.v")
    with open(tb, "w") as fh:
        fh.write(CELL_TB + mods[DFF] + "\n" + mods[LATCH] + "\n")
    subprocess.run(["iverilog", "-g2012", "-s", "tb", "-o", tb + "vp", tb], check=True, capture_output=True)
    out = subprocess.run(["vvp", tb + "vp"], check=True, capture_output=True, text=True).stdout
    counts = {k: int(v) for k, v in (w.split("=", 1) for w in out.split() if "=" in w)}
    if DFF in counts:
        counts[LATCH] = counts["BAD"] - counts[DFF]
    return counts


def validate_map(doc):
    """Validate the fields consumed by the proof request and its summary."""
    def name(value):
        return isinstance(value, str) and bool(value.strip())

    def names(value):
        return isinstance(value, list) and all(name(item) for item in value)

    if not isinstance(doc, dict) or "register_map" not in doc:
        raise ValueError("expected a JSON object with a register_map field")
    for key in ("gold_bits", "gate_flip_flops"):
        count = doc.get(key)
        if type(count) is not int or count < 0:
            raise ValueError(f"{key} must be a nonnegative integer")
    for key, valid_value in (("register_map", name), ("unresolved_gate", names)):
        entries = doc.get(key)
        if not isinstance(entries, dict) or not all(name(k) and valid_value(v) for k, v in entries.items()):
            raise ValueError(f"missing or invalid {key} entries")
    if not names(doc.get("unpaired_gold")):
        raise ValueError("unpaired_gold must list register names")


def register_map(base, params, d, args):
    """The map document for the module in d: read from --map-dir, else derived."""
    if args.map_dir:
        path = os.path.join(args.map_dir, base + ".map.json")
    else:
        path = os.path.join(d, "map.json")
        cmd = [sys.executable, "-I", MAPPER, "--gold", os.path.join(d, "gold.v"), "--top", base,
               "--gate", os.path.join(d, "gate.v"), "--liberty", args.liberty,
               "--work", os.path.join(d, "map"), "--out", path]
        for k, v in sorted(params.items()):
            cmd += ["--param", f"{k}={v}"]
        subprocess.run(cmd, check=True, capture_output=True, text=True)
    with open(path) as fh:
        doc = json.load(fh)
    validate_map(doc)
    return doc


def pairing(report, sent):
    """How klt's register-transition check paired the bits, and whether every
    pair it lists for a mapped flip-flop is the one the request stated."""
    check = report.get("transition_check") or {}
    listed = {g[0]: e.get("names") or [] for e in check.get("mapping") or [] for g in e.get("gate") or []
              if len(g) == 1}
    return {
        "status": check.get("status"),
        "registers": check.get("registers"),
        "proven": check.get("proven"),
        "pairs_listed": len(check.get("mapping") or []),
        "pairs_as_requested": sum(
            1 for g, n in sent.items() if n in listed.get(g, []) or f"{n}[0]" in listed.get(g, [])),
        "complemented": len(check.get("complemented_registers") or []),
        "reason": (check.get("reason") or "")[:600] or None,
    }


TIE_RE = re.compile(r"TIEHIx1_ASAP7_75t_R\s+\S+\s*\(\s*\.H\((\S+?)\)")
CONTROLS = {"SETN": "clear", "RESETN": "preset"}  # flip-flop pin: the Liberty attribute it drives


def block(text, start):
    """The brace-delimited Liberty group that begins at `start`, with its end."""
    depth = 0
    for i in range(text.index("{", start), len(text)):
        depth += {"{": 1, "}": -1}.get(text[i], 0)
        if depth == 0:
            return text[start:i + 1], i + 1
    raise ValueError("unbalanced Liberty group")


def specialise_ties(gate_text, lib_text):
    """Diagnostic only: (gate, Liberty, {pin: flip-flops}) with each flip-flop's
    tied-high set or reset pin removed, by moving the instance to a derived
    cell that has no such control. ValueError unless every flip-flop has
    exactly one of the two pins driven by a tie-high cell."""
    ties, count = set(TIE_RE.findall(gate_text)), {}

    def instance(m):
        pins = dict(re.findall(r"\.(\w+)\(\s*([^()]*?)\s*\)", m.group(0)))
        tied = [p for p in CONTROLS if pins.get(p) in ties]
        if len(tied) != 1:
            raise ValueError(f"a flip-flop has {len(tied)} tied-high controls, not exactly 1")
        count[tied[0]] = count.get(tied[0], 0) + 1
        return re.sub(r",?\s*\.%s\([^()]*\)" % tied[0], "",
                      m.group(0).replace(DFF, "DIAG_NO_" + tied[0]))

    gate = re.sub(r"^\s*%s\s.*?\);" % DFF, instance, gate_text, flags=re.M | re.S)
    cell, _ = block(lib_text, lib_text.index(f"cell ({DFF})"))
    extra = []
    for pin in sorted(count):
        new, n = re.subn(r'\n[ \t]*%s : "!%s";' % (CONTROLS[pin], pin), "",
                         cell.replace(f"cell ({DFF})", f"cell (DIAG_NO_{pin})"))
        if n != 1:
            raise ValueError(f"the Liberty cell has no {CONTROLS[pin]} on {pin}")
        new = re.sub(r"\n[ \t]*clear_preset_var[12][ \t]*:.*", "", new)
        start = new.index(f"pin ({pin})")
        _, end = block(new, start)
        extra.append(new[:start] + new[end:])
    last = lib_text.rindex("}")
    return gate, lib_text[:last] + "\n".join(extra) + "\n}\n", count


def tie_diagnostic(base, request, args):
    """Re-run one unproven module with its tied-off controls removed. It says
    whether the tie-off is what blocks the proof; it is never a verdict."""
    src = os.path.join(args.work, base)
    d = os.path.join(src, "tie")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(src, "gate.v")) as fh, open(args.liberty) as lib:
        gate, liberty, count = specialise_ties(fh.read(), lib.read())
    for name, text in (("gate.v", gate), ("cells.lib", liberty)):
        with open(os.path.join(d, name), "w") as fh:
            fh.write(text)
    with open(os.path.join(src, "gold.v"), "rb") as fh, open(os.path.join(d, "gold.v"), "wb") as out:
        out.write(fh.read())
    changed = dict(request, gate=dict(request["gate"], liberty="cells.lib"))
    with open(os.path.join(d, "request.json"), "w") as fh:
        json.dump(changed, fh)
    _, report = run_klt(args.klt, d, args.timeout_s)
    with open(os.path.join(args.out, base + ".tie-diagnostic.json"), "w") as fh:
        json.dump(report, fh)
    return {
        "note": "diagnostic only, not a verdict: netlist copy and Liberty copy are both modified",
        "tied_controls_removed": count,
        "klt_status": report.get("status"),
        "klt_pairing": pairing(report, request.get("register_map") or {}),
    }


def prove(base, gold, gate_text, params, args):
    d = os.path.join(args.work, base)
    os.makedirs(d, exist_ok=True)
    gold_copy = os.path.join(d, "gold.v")
    with open(gold, "rb") as src, open(gold_copy, "wb") as dst:
        dst.write(src.read())
    with open(os.path.join(d, "gate.v"), "w") as fh:
        fh.write(gate_text)
    request = {
        "gold": {"sources": ["gold.v"], "top": base},
        "gate": {"sources": ["gate.v"], "top": base, "liberty": args.liberty},
        "engine": "yosys-sequential",
        "timeout_s": args.timeout_s,
    }
    if params:
        request["gold"]["parameters"] = params
    if re.search(r"^\s*input rst_ni;", gate_text, re.M):
        request["reset"] = {"input": "rst_ni", "active_level": 0}
    mapped = None
    if re.search(r"^\s*%s\s" % DFF, gate_text, re.M):
        mapped = register_map(base, params, d, args)
        if mapped["register_map"]:
            request["register_map"] = mapped["register_map"]
        with open(os.path.join(args.out, base + ".map.json"), "w") as fh:
            json.dump(mapped, fh, indent=1)
    for path in (os.path.join(d, "request.json"), os.path.join(args.out, base + ".request.json")):
        with open(path, "w") as fh:
            json.dump(request, fh)
    start = time.monotonic()
    rc, report = run_klt(args.klt, d, args.timeout_s)
    return rc, report, request, mapped, round(time.monotonic() - start, 1)


def main(argv):
    ap = argparse.ArgumentParser()
    for flag in ("netlist", "gold", "liberty", "tool-versions", "klt", "work", "out"):
        ap.add_argument("--" + flag, required=True)
    ap.add_argument("--module", action="append")
    ap.add_argument("--timeout-s", type=int, default=600)
    ap.add_argument("--map-dir")
    args = ap.parse_args(argv)
    os.makedirs(args.work, exist_ok=True)
    os.makedirs(args.out, exist_ok=True)
    requested = args.module or list(MODULES)

    with open(args.netlist) as fh:
        mods = netlist_modules(fh.read())
    summary = {
        "predicted": True,
        "method": "klt equiv, engine yosys-sequential, per module: RTL (sv2v-converted, unmodified) as gold, "
                  "the netlist module's own text (module header renamed) plus the cell Liberty as gate",
        "netlist_sha256": sha(args.netlist),
        "converted_verilog_sha256": sha(args.gold),
        "modules": {},
    }

    def finish(code, problem=None):
        if problem:
            summary["problem"] = problem
            print(f"equiv: inconclusive: {problem}", file=sys.stderr)
        summary["exit_status"] = code
        with open(os.path.join(args.out, "summary.json"), "w") as fh:
            json.dump(summary, fh, indent=2)
        return code

    try:
        want = recorded_hash(args.tool_versions)
    except OSError:
        want = None
    summary["recorded_converted_verilog_sha256"] = want
    if want != summary["converted_verilog_sha256"]:
        return finish(3, "converted Verilog does not match the netlist's tool-versions.txt "
                         f"(recorded {want}, regenerated {summary['converted_verilog_sha256']})")

    extracted = {base: extract(mods, base) for base in requested}
    if all(name is None for name, _ in extracted.values()):
        for base, (_, reason) in extracted.items():
            summary["modules"][base] = {"verdict": "inconclusive", "reason": reason}
        return finish(3, f"no requested module boundary in the netlist ({len(mods)} module(s) in it); "
                         "per-module proof is not possible")

    args.liberty = os.path.abspath(args.liberty)
    if args.map_dir:
        args.map_dir = os.path.abspath(args.map_dir)
    args.work = os.path.abspath(args.work)
    summary["liberty_sha256"] = sha(args.liberty)
    model = probe_import(args.klt, args.liberty, args.work)
    if model is None:
        return finish(3, "cannot identify the probe proof's Yosys executable and Liberty import")
    yosys, reads = model
    summary["cell_model_yosys_binary"] = yosys
    # The Liberty file is passed to klt as shipped; the plain import is recorded
    # to show what klt's import changes.
    try:
        plain = check_cell_models(yosys, f'read_liberty -ignore_miss_func "{args.liberty}"', args.work, "plain")
        proof = check_cell_models(yosys, reads, args.work, "proof")
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as exc:
        return finish(3, f"cannot check sequential cell models with {yosys}: {exc}")
    summary["cell_model_mismatches"] = {"plain_read_liberty": plain, "proof_import": proof}
    summary["plain_read_liberty_model_matches"] = plain.get("BAD") == 0
    models_ok = proof.get("BAD") == 0
    summary["sequential_cell_models_match_liberty"] = models_ok
    if not models_ok:
        return finish(3, "the proof's model of the sequential cells does not match their Liberty truth table")
    foreign = sorted({c for t in mods.values() for c in re.findall(r"^\s*((?:DFF|SDF|DLL|DHL|ICG)\w*)\s", t, re.M)}
                     - {DFF, LATCH})
    if foreign:
        return finish(3, f"sequential cells without a checked model: {', '.join(foreign)}")

    elaborated = elaborated_parameters(os.path.abspath(args.gold), args.work)
    for base in requested:
        name, text = extracted[base]
        if name is None:
            summary["modules"][base] = {"verdict": "inconclusive", "reason": text}
        elif name not in elaborated:
            summary["modules"][base] = {
                "verdict": "inconclusive",
                "reason": f"elaborating the RTL gives no module named {name}: parameter values differ"}
        else:
            try:
                rc, report, request, mapped, elapsed = prove(base, args.gold, text, elaborated[name], args)
            except (OSError, ValueError, subprocess.CalledProcessError) as exc:
                summary["modules"][base] = {
                    "verdict": "inconclusive",
                    "reason": f"no register map: {(getattr(exc, 'stderr', None) or str(exc))[-500:]}"}
                print(f"equiv: {base}: inconclusive (no register map)", file=sys.stderr)
                continue
            v = verdict(rc, report)
            # A verdict counts only if this proof imported the cells as checked.
            checked = proof_import(os.path.join(args.work, base), report) == model
            if not checked:
                v = "inconclusive"
            coverage = report.get("coverage") or {}
            result = {
                "verdict": v,
                "klt_status": report.get("status"),
                "netlist_module": name,
                "parameters": elaborated[name],
                "reset_constraint": request.get("reset"),
                "run_time_s": elapsed,
                "matched_registers": register_count(report),
                "equiv_cells": coverage.get("equiv_cells") or "not reported",
                "diagnostics": [d.get("code") for d in report.get("diagnostics") or []],
                "proof_used_checked_cell_import": checked,
            }
            summary["modules"][base] = result
            if report.get("status") == "counterexample":
                result["replay_confirmed"] = replay_confirmed(report)
                if not result["replay_confirmed"]:
                    result["reason"] = "simulation did not confirm the counterexample"
            if not checked:
                result["reason"] = "cannot match the module proof's Yosys executable and Liberty import to the cell check"
            if mapped:
                result["register_map"] = {
                    "source": "--map-dir" if args.map_dir else "derived by flow/core/equiv_map.py",
                    "gold_bits": mapped["gold_bits"],
                    "gate_flip_flops": mapped["gate_flip_flops"],
                    "entries_in_request": len(request.get("register_map") or {}),
                    "unresolved_gate": sorted(mapped["unresolved_gate"]),
                    "unpaired_gold": mapped["unpaired_gold"],
                    "klt_pairing": pairing(report, request.get("register_map") or {}),
                }
                if v == "inconclusive":
                    try:
                        result["tie_diagnostic"] = tie_diagnostic(base, request, args)
                    except (OSError, ValueError) as exc:
                        result["tie_diagnostic"] = {"not_run": str(exc)}
            with open(os.path.join(args.out, base + ".json"), "w") as fh:
                json.dump(report, fh)
        m = summary["modules"][base]
        print(f"equiv: {base}: {m['verdict']} {m.get('reason', '')}".rstrip(), file=sys.stderr, flush=True)

    summary["not_covered"] = {
        "netlist_modules_without_a_proof_request": sorted(n for n in mods if base_name(n) not in requested),
        "other": ["top-level and intermediate-level wiring between modules", "timing", "the routed netlist"],
    }
    return finish(overall([m["verdict"] for m in summary["modules"].values()]))


if __name__ == "__main__":
    if sys.argv[1:2] == ["check-summary"]:
        sys.exit(0 if check_summary(sys.argv[2], int(sys.argv[3]), *sys.argv[4:]) else 1)
    elif sys.argv[1:2] == ["tool-identity"]:
        tool_identity(sys.argv[2:])
    elif sys.argv[1:2] == ["plant"]:
        if len(sys.argv) != 4:
            sys.exit("usage: equiv_lib.py plant <netlist.v> <module>")
        try:
            with open(sys.argv[2]) as src:
                sys.stdout.write(plant(src.read(), sys.argv[3]))
        except (OSError, ValueError) as exc:
            sys.exit(f"equiv: {exc}")
    else:
        sys.exit(main(sys.argv[1:]))
