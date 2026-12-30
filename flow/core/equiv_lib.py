#!/usr/bin/env python3
"""Per-module RTL-to-netlist equivalence for flow/core/equiv.sh (issue #461).

Invoked by path (`python3 -I`), never imported. ASAP7 is a predictive PDK;
nothing here is fabricated or measured, and no timing is claimed.

usage: equiv_lib.py --netlist <v> --gold <converted.v> --liberty <lib>
                    --tool-versions <txt> --klt <cmd> --work <dir> --out <dir>
                    [--module <base>]... [--timeout-s N] [--raw-liberty]

Writes <out>/<module>.json (the klt equiv report) and <out>/summary.json.
Exit: 0 every requested module equivalent; 1 a counterexample; 3 inconclusive
(missing module boundary, hash mismatch, timeout, tool error, unsupported).
--raw-liberty is diagnostic: every verdict is inconclusive, so it never exits 0.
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

# A module header in a Yosys netlist: an escaped identifier ends at whitespace,
# a plain one may abut the port list.
MODULE_RE = re.compile(r"^module (\\\S+|[A-Za-z_][\w$]*)\s*\(.*?^endmodule$", re.M | re.S)
CLEAR_PRESET_RE = re.compile(r"^[ \t]*clear_preset_var[12][ \t]*:.*\n", re.M)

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


def extract(mods, base):
    """(netlist name, module text renamed to <base>) or (None, reason)."""
    names = [n for n in mods if base_name(n) == base]
    if len(names) != 1:
        return None, f"netlist has {len(names)} module boundaries for {base} (need exactly 1)"
    body = mods[names[0]]
    for other in mods:
        if other != names[0] and re.search(r"^\s*\\?%s\s" % re.escape(other), body, re.M):
            return None, f"{base} instantiates netlist module {other}; not handled"
    return names[0], MODULE_RE.sub(
        lambda m: m.group(0).replace("module " + m.group(1), "module " + base, 1), body) + "\n"


def verdict(returncode, report):
    status = report.get("status") if isinstance(report, dict) else None
    if returncode == 0 and status == "equivalent":
        return "equivalent"
    if returncode == 3 and status == "counterexample":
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


def check_cell_models(liberty, work):
    """Fail closed unless Yosys reads the sequential cells as the Liberty states."""
    cells = os.path.join(work, "cells.v")
    subprocess.run(
        ["yosys", "-q", "-p", f'read_liberty -ignore_miss_func "{liberty}"; write_verilog -noattr "{cells}"'],
        check=True, capture_output=True)
    with open(cells) as fh:
        mods = netlist_modules(fh.read())
    tb = os.path.join(work, "cell_tb.v")
    with open(tb, "w") as fh:
        fh.write(CELL_TB + mods[DFF] + "\n" + mods[LATCH] + "\n")
    subprocess.run(["iverilog", "-g2012", "-s", "tb", "-o", tb + "vp", tb], check=True, capture_output=True)
    out = subprocess.run(["vvp", tb + "vp"], check=True, capture_output=True, text=True).stdout
    return "BAD=0" in out.split()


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
    with open(os.path.join(d, "request.json"), "w") as fh:
        json.dump(request, fh)
    start = time.monotonic()
    try:
        proc = subprocess.run(
            shlex.split(args.klt) + ["equiv", "request.json", "--format", "json"],
            cwd=d, capture_output=True, text=True, timeout=6 * args.timeout_s + 600)
        rc, stdout, stderr = proc.returncode, proc.stdout, proc.stderr
    except (subprocess.TimeoutExpired, OSError) as exc:
        rc, stdout, stderr = None, "", str(exc)
    elapsed = round(time.monotonic() - start, 1)
    try:
        report = json.loads(stdout)
    except ValueError:
        report = {"error": "klt equiv produced no JSON report", "exit": rc, "stderr": stderr[-2000:]}
    return rc, report, request, elapsed


def main(argv):
    ap = argparse.ArgumentParser()
    for flag in ("netlist", "gold", "liberty", "tool-versions", "klt", "work", "out"):
        ap.add_argument("--" + flag, required=True)
    ap.add_argument("--module", action="append")
    ap.add_argument("--timeout-s", type=int, default=600)
    ap.add_argument("--raw-liberty", action="store_true")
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

    with open(args.liberty) as fh:
        lib = fh.read()
    if not args.raw_liberty:
        lib, dropped = CLEAR_PRESET_RE.subn("", lib)
        summary["liberty_clear_preset_var_lines_removed"] = dropped
    args.liberty = os.path.abspath(os.path.join(args.work, "cells.lib"))
    with open(args.liberty, "w") as fh:
        fh.write(lib)
    summary["liberty_sha256"] = sha(args.liberty)
    models_ok = check_cell_models(args.liberty, args.work)
    summary["sequential_cell_models_match_liberty"] = models_ok
    if not models_ok and not args.raw_liberty:
        return finish(3, "Yosys's model of the sequential cells does not match their Liberty truth table")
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
            rc, report, request, elapsed = prove(base, args.gold, text, elaborated[name], args)
            v = verdict(rc, report)
            if args.raw_liberty:
                v = "inconclusive"  # diagnostic only: the report is kept, the verdict is never a pass
            coverage = report.get("coverage") or {}
            summary["modules"][base] = {
                "verdict": v,
                "klt_status": report.get("status"),
                "netlist_module": name,
                "parameters": elaborated[name],
                "reset_constraint": request.get("reset"),
                "run_time_s": elapsed,
                "matched_registers": register_count(report),
                "equiv_cells": coverage.get("equiv_cells") or "not reported",
                "diagnostics": [d.get("code") for d in report.get("diagnostics") or []],
            }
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
    sys.exit(main(sys.argv[1:]))
