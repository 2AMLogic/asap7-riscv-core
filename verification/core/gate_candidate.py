"""runner.py --gate with another netlist as the DUT (issue #454).

Usage: python gate_candidate.py <netlist> <run-dir> [--negative-control]

archtest_common.NETLIST is replaced before runner imports it, so the run and
its record.json name the netlist given here. The simulator is Verilator, not
runner.py's Icarus: event-driven Icarus needed minutes per program on this
netlist. Programs, signatures, excluded.json, testbench and the vendor cell
Verilog are the same. Verilator is 2-state, so this run does not check X
propagation; uninitialised state starts from a fixed-seed random value.
"""

import json
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import archtest_common  # noqa: E402

archtest_common.NETLIST = Path(sys.argv[1]).resolve()

import runner  # noqa: E402
from cocotb_tools import runner as cocotb_runner  # noqa: E402

VLT = Path(__file__).resolve().parent / "verilator_public.vlt"
# cocotb passes `make -j <up to the CPU count>`; this host is shared.
cocotb_runner.MAX_PARALLEL_BUILD_JOBS = 2
BUILD_ARGS = ["--timing", "--x-initial", "unique", "--x-assign", "unique",
              "-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-SPECIFYIGN"]
RUN_ARGS = ["+verilator+rand+reset+2", "+verilator+seed+1"]


class TopOnlyPublic(cocotb_runner.Verilator):
    """cocotb's Verilator runner without --public-flat-rw, which makes every
    net of the netlist public; verilator_public.vlt names what is instead."""

    def _build_command(self):
        verilate, make = super()._build_command()
        verilate.remove("--public-flat-rw")
        return [[*verilate, str(VLT)], make]


class Verilator:
    """runner.py's get_runner result, for Verilator with the run-time seed."""

    def __init__(self):
        self.sim = TopOnlyPublic()

    def build(self, **kwargs):
        self.sim.build(**kwargs)

    def test(self, **kwargs):
        kwargs["plusargs"] = [*RUN_ARGS, *kwargs["plusargs"]]
        return self.sim.test(**kwargs)


runner.get_runner = lambda _: Verilator()
runner.GATE_BUILD_ARGS = BUILD_ARGS
os.environ.setdefault("MAKEFLAGS", "-j2")

run_dir = Path(sys.argv[2]).resolve()
rc = runner.main(run_dir, "--negative-control" in sys.argv[3:], gate=True)

record_path = run_dir / "record.json"
record = json.loads(record_path.read_text())
del record["tools"]["iverilog"], record["tools"]["iverilog_build_args"]
record["mode"] = "gate-level, zero-delay functional, 2-state, pre-layout (no SDF, no timing)"
record["tools"]["verilator"] = subprocess.run(
    ["verilator", "--version"], capture_output=True, text=True, check=True).stdout.strip()
record["tools"]["verilator_build_args"] = BUILD_ARGS
record["tools"]["verilator_run_args"] = RUN_ARGS
record_path.write_text(json.dumps(record, indent=2) + "\n")
sys.exit(rc)
