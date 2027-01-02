"""Offline self-test for the lockstep driver (lockstep.py).

    python3 -I verification/core/test_lockstep_driver.py

No simulator, no Spike, no toolchain and no network: the real main() runs in
both modes over two tiny fixture programs, with the Spike trace provider,
the disassembly, the program build, the DUT conversion, the corpus build and
cocotb's runner stood in by stubs that count every invocation. The runner
stub plays the bench (test_lockstep.py): it feeds each spec's reference to
the real comparator (lockstep_compare.Lockstep) with a matching DUT stream,
corrupts the write-back the spec names, and writes the stats and JUnit files
the driver reads, so the driver's verdict is reached through the comparator
the real lane uses.

It pins issue #302: one reference and one disassembly per program per
invocation, however many simulations compare against them; the negative
control still detecting the committed mismatch; and the full suite's report
taking the longer program's reference count from the trace its simulation
compared against.

It pins issue #323: an invocation's own artifacts stay in the run directory.
The longer program is simulated from <run-dir> in both modes, the full suite
copies no lockstep-prog.* into the shared corpus directory BUILD/tests,
--negative-control creates nothing under BUILD at all, and paths.env is read
once per invocation.

It pins issue #325: the toolchain helpers (assemble_elf, symbols, disasm) and
the paths.env read live in spike_trace as one copy for lockstep.py and the
Spike self-test, each helper drives the tool beside paths.env's GCC, and the
spike_trace.py entry point reads paths.env once however many ELFs it traces.

It pins issue #327: the real disasm() reads one encoding field of 4 or 8 hex
digits off each objdump -d row, so a mnemonic made only of hex digits (`add`)
survives beside 32-bit and compressed rows, and the file, section and symbol
headers make no entries.

It pins issue #481: the digest the gate record and the lockstep record name
their input files by is one definition in archtest_common that both drivers
import, the SHA-256 of the file's bytes in lowercase hex, and a missing file
raises instead of yielding a digest.

Exit status: 0 every case passed; 1 a case failed.
"""

import contextlib
import copy
import io
import json
import subprocess
import sys
import tempfile
import types
from pathlib import Path
from unittest import mock
from xml.etree import ElementTree as ET

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from archtest_common import MEM_WORDS, sha256  # noqa: E402
from lockstep_compare import Lockstep  # noqa: E402
from selftest_result import check, summary  # noqa: E402

# lockstep.py imports cocotb's runner at module scope and names the cocotb
# version in its report; neither exists outside the venv, so both are stood
# in before the driver is imported.
tools = types.ModuleType("cocotb_tools")
tools.runner = types.ModuleType("cocotb_tools.runner")
tools.runner.get_runner = None
cocotb = types.ModuleType("cocotb")
cocotb.__version__ = "0.0 (self-test stub)"
sys.modules.update({"cocotb_tools": tools, "cocotb_tools.runner": tools.runner,
                    "cocotb": cocotb})

import lockstep  # noqa: E402
import spike_trace as st  # noqa: E402

TOHOST = 0x8000_1000
ENTRY = 0x8000_0080
CORPUS = ["I-add-01"]
COMMITTED = (HERE.parent / "records" / "2026-11-20"
             / "lockstep-core-archtest-negative-control.json")


def insn(pc, enc, rd=None, rd_val=None, stores=()):
    """One reference record, in spike_trace.parse()'s shape."""
    return {"pc": pc, "enc": enc, "len": 4, "priv": 3, "rd": rd, "rd_val": rd_val,
            "csr": [], "loads": [], "stores": list(stores)}


def as_json(obj):
    """obj as the bench reads it back from the spec file (tuples -> lists)."""
    return json.loads(json.dumps(obj))


HALT = (TOHOST, 1)  # the retiring store that ends a run
TRACES = {
    "I-add-01.elf": [insn(ENTRY, 0x00652023, stores=[HALT])],  # sw t1,0(t0)
    "lockstep-prog.elf": [
        insn(ENTRY, 0x00500413, rd=8, rd_val=5),               # addi s0,zero,5: the control's target
        insn(ENTRY + 4, 0x04000513, rd=10, rd_val=64),         # addi a0,zero,64
        insn(ENTRY + 8, 0x00652023, stores=[HALT]),            # sw t1,0(t0)
    ],
}
DISASM = {ENTRY: "li\ts0,5", ENTRY + 4: "li\ta0,64", ENTRY + 8: "sw\tt1,0(t0)"}
LONG = f"{lockstep.LONG_NAME}.elf"


class TraceProvider:
    """Stands in for spike_trace.trace_for: every request is counted, and the
    fixture trace of the program asked for is returned as a fresh copy."""

    def __init__(self):
        self.requests = []

    def __call__(self, elf, tohost):
        self.requests.append((Path(elf).name, tohost))
        return copy.deepcopy(TRACES[Path(elf).name])


class Disassembly:
    """Stands in for lockstep.disasm(): every request is counted."""

    def __init__(self):
        self.requests = []

    def __call__(self, _p, elf):
        self.requests.append(Path(elf).name)
        return dict(DISASM)


class StubRunner:
    """Stands in for cocotb's runner.

    test() plays test_lockstep.py for the spec it is given: a DUT stream
    matching the reference, the injected write-back bit flipped before the
    comparison, and the stats and JUnit files written the way the bench
    writes them.

    fault="clean" corrupts retirement 2 of every run, so the clean run fails
    on a retirement the control did not choose. fault="other" leaves the
    clean run intact but corrupts retirement 2 of the injected run instead
    of the one it names.
    """

    def __init__(self, fault=None):
        self.fault = fault
        self.runs = []  # the spec of every simulation, in order
        self.images = []  # each simulation's +HEX= plusarg, in order

    def build(self, **_kw):
        pass

    def test(self, *, extra_env, results_xml, plusargs, **_kw):
        spec = json.loads(Path(extra_env["LOCKSTEP_JSON"]).read_text())
        self.runs.append(spec)
        self.images.append(next(a for a in plusargs if a.startswith("+HEX=")))
        disasm = {int(k, 16): v for k, v in spec["disasm"].items()}
        corrupt = tuple(int(x) for x in spec["inject"].split(":")) if spec["inject"] else None
        if self.fault == "clean" or (self.fault == "other" and corrupt):
            corrupt = (2, 0)
        cmp_ = Lockstep(spec["name"], spec["reference"], spec["tohost"])
        stats = {"retirements": 0, "cycles": 0, "mismatch": None}
        for cycle, r in enumerate(spec["reference"]):
            obs = {"order": cycle + 1, "pc": r["pc"], "insn": r["enc"], "trap": 0,
                   "priv": r["priv"], "rd_addr": r["rd"] or 0,
                   "rd_wdata": r["rd_val"] if r["rd"] not in (None, 0) else 0,
                   "mem_rmask": 0, "mem_wmask": 0, "mem_addr": 0, "mem_wdata": 0,
                   "cycle": cycle}
            if r["stores"]:
                obs.update(mem_wmask=0xF, mem_addr=r["stores"][0][0],
                           mem_wdata=r["stores"][0][1])
            if corrupt and cmp_.n + 1 == corrupt[0]:
                obs["rd_wdata"] ^= 1 << corrupt[1]
            m = cmp_.retirement(obs)
            stats["retirements"], stats["cycles"] = cmp_.n, cycle
            if m is not None:
                stats["mismatch"] = dict(m, text=m.format_text(disasm))
                break
        Path(extra_env["LOCKSTEP_STATS"]).write_text(json.dumps(stats))
        root = ET.Element("testsuites")
        tc = ET.SubElement(ET.SubElement(root, "testsuite"), "testcase", name=spec["name"])
        if stats["mismatch"] is not None:
            ET.SubElement(tc, "failure", message=stats["mismatch"]["text"])
        ET.ElementTree(root).write(results_xml)


def drive(negative, runner):
    """The real main() with every external stood in.

    Returns what the run left behind: the exit status, record.json, the
    trace and disassembly requests, how often paths() was called, everything
    under BUILD, and image_of, the +HEX= plusarg each program must be
    simulated from: the longer program's from the run directory, the
    corpus's from BUILD/tests. The corpus build is stood in by a stub that,
    like build_tests.py, creates its output directory."""
    traces, disasm = TraceProvider(), Disassembly()
    paths_calls = []
    with tempfile.TemporaryDirectory(prefix="asap7-lockstep-driver.") as scratch, \
            contextlib.ExitStack() as stack:
        tmp = Path(scratch)
        run_dir, build = tmp / "run", tmp / "build"
        long_meta = {"name": lockstep.LONG_NAME, "tohost": TOHOST,
                     "source": "verification/core/lockstep_prog.S",
                     "source_sha256": "0" * 64}

        def build_long_program(_p, out):
            for ext in ("elf", "hex"):
                (out / f"{lockstep.LONG_NAME}.{ext}").write_bytes(b"stub")
            return dict(long_meta)

        def run(cmd, **_kw):
            if cmd == ["iverilog", "-V"]:
                return subprocess.CompletedProcess(
                    cmd, 0, stdout="Icarus Verilog version 13.0 (stable) (v13_0)\n")
            if cmd[1:3] == ["-I", str(HERE / "build_tests.py")]:
                tests_dir = Path(cmd[3])
                tests_dir.mkdir(parents=True, exist_ok=True)
                (tests_dir / "tests.json").write_text(json.dumps(CORPUS))
                for n in CORPUS:
                    (tests_dir / f"{n}.json").write_text(json.dumps({"tohost": TOHOST}))
                return subprocess.CompletedProcess(cmd, 0)
            raise AssertionError(f"the driver ran an unexpected command: {cmd}")

        def paths():
            paths_calls.append(1)
            return {}

        stack.enter_context(mock.patch.multiple(
            lockstep, BUILD=build, build_long_program=build_long_program,
            convert_rvfi=lambda _p, out: out / "stub_rvfi.v",
            get_runner=lambda _sim: runner, disasm=disasm, paths=paths,
            subprocess=types.SimpleNamespace(run=run)))
        stack.enter_context(mock.patch.object(lockstep.st, "trace_for", traces))
        with contextlib.redirect_stdout(io.StringIO()):
            rc = lockstep.main(run_dir, negative)
        record = json.loads((run_dir / "record.json").read_text())
        under_build = sorted(str(f.relative_to(build)) for f in build.rglob("*")) \
            if build.exists() else []
        image_of = {lockstep.LONG_NAME: f"+HEX={run_dir / f'{lockstep.LONG_NAME}.hex'}",
                    **{n: f"+HEX={build / 'tests' / f'{n}.hex'}" for n in CORPUS}}
    return types.SimpleNamespace(rc=rc, record=record, traces=traces.requests,
                                 disasms=disasm.requests, paths_calls=len(paths_calls),
                                 under_build=under_build, image_of=image_of)


def images_where_built(run, runner):
    """Every simulation loaded its program's image from where that program
    was built (run_dir for the longer program, BUILD/tests for the corpus)."""
    return [run.image_of[s["name"]] for s in runner.runs] == runner.images


print("# 1. the negative control: one reference, both simulations, the committed mismatch")
runner = StubRunner()
run = drive(True, runner)
control = run.record["control"]
committed = json.loads(COMMITTED.read_text())["control"]
check(run.rc == 0 and control["outcome"] == "detected",
      f"the control is detected and lockstep.py exits 0 (got exit {run.rc}, {control['outcome']})")
FIELDS = ("outcome", "ordinal", "pc", "rd", "expected", "observed", "message")
check({k: control[k] for k in FIELDS} == {k: committed[k] for k in FIELDS},
      "it reports the ordinal, pc, destination and expected/observed values of the committed "
      f"record {COMMITTED.parent.name}/{COMMITTED.name}")
check(run.traces == [(LONG, TOHOST)],
      f"Spike is asked for the reference once ({len(run.traces)} requests: {run.traces})")
check(run.disasms == [LONG],
      f"the program is disassembled once ({len(run.disasms)} requests: {run.disasms})")
check([s["inject"] for s in runner.runs] == [None, "1:0"],
      f"both simulations ran, clean then injected ({len(runner.runs)} runs: "
      f"{[s['inject'] for s in runner.runs]})")
check([s["reference"] for s in runner.runs] == [as_json(TRACES[LONG])] * 2,
      "both simulations compared against the one requested reference")
check(control["clean_retirements"] == len(TRACES[LONG]),
      "the clean run's retirement count is reported")
check(images_where_built(run, runner),
      "both simulations load the longer program's image from the run directory "
      f"({runner.images})")
check(run.under_build == [],
      f"--negative-control creates nothing under BUILD ({len(run.under_build)} entries: "
      f"{run.under_build})")
check(run.paths_calls == 1,
      f"paths() is called once per invocation ({run.paths_calls} calls)")

print()
print("# 2. the control still refuses a failed clean run and an unrelated failure")
runner = StubRunner(fault="clean")
run = drive(True, runner)
check(run.rc == 1 and run.record["control"]["outcome"] == "clean-run-failed",
      f"a failed clean run is clean-run-failed, exit {run.rc}")
check(len(runner.runs) == 1,
      f"no injected simulation follows it ({len(runner.runs)} runs)")
check(len(run.traces) == 1, f"and one reference was requested for it ({len(run.traces)} requests)")
runner = StubRunner(fault="other")
run = drive(True, runner)
check(run.rc == 1 and run.record["control"]["outcome"] == "NOT-DETECTED",
      f"an injected run failing on another retirement is NOT-DETECTED, exit {run.rc}")
check([s["inject"] for s in runner.runs] == [None, "1:0"] and len(run.traces) == 1,
      "after both simulations ran against the one reference")

print()
print("# 3. the full suite: one reference per program, the report's count from the compared trace")
runner = StubRunner()
run = drive(False, runner)
programs = [f"{n}.elf" for n in CORPUS] + [LONG]
check(run.rc == 0 and run.record["tests_run"] == len(programs) and run.record["tests_failed"] == 0,
      f"every program matches and lockstep.py exits 0 (exit {run.rc}, {run.record['tests_run']} run, "
      f"{run.record['tests_failed']} failed)")
check(run.traces == [(n, TOHOST) for n in programs],
      f"each program's reference is requested once, and the report requests none "
      f"({len(run.traces)} requests: {[n for n, _t in run.traces]})")
check(run.disasms == programs,
      f"each program is disassembled once ({len(run.disasms)} requests: {run.disasms})")
check([s["name"] for s in runner.runs] == [n[:-4] for n in programs]
      and not any(s["inject"] for s in runner.runs),
      f"one clean simulation per program ({[s['name'] for s in runner.runs]})")
longer = run.record["longer_program"]
in_sim = next(t["retirements"] for t in run.record["tests"] if t["test"] == lockstep.LONG_NAME)
check(longer["retirements"] == len(TRACES[LONG]) == longer["retired_in_sim"] == in_sim,
      "the report's reference count is the length of the trace the simulation compared "
      f"against, and the DUT retired as many (reference {longer['retirements']}, "
      f"in sim {longer['retired_in_sim']})")
check(images_where_built(run, runner),
      "the longer program is simulated from the run directory, the corpus from BUILD/tests "
      f"({runner.images})")
check(run.under_build == ["tests", "tests/I-add-01.json", "tests/tests.json"],
      f"only the corpus build is under BUILD, no lockstep-prog copy ({run.under_build})")
check(run.paths_calls == 1,
      f"paths() is called once per invocation, not once per program ({run.paths_calls} calls)")

print()
print("# 4. the toolchain helpers: one copy in spike_trace for lockstep.py and the Spike self-test (#325)")
GCC = "/toolchain/bin/riscv-none-elf-gcc"  # paths.env's GCC; nm and objdump sit beside it
P = {"GCC": GCC}
NM = ("80001000 T cve2_act_halt\n80002000 T tohost\n80003000 T begin_signature\n"
      "80003010 T end_signature\n         U undefined\n")
OBJDUMP = ("Disassembly of section .text.init:\n\n80000080 <rvtest_entry_point>:\n"
           " 80000080:\t00652023           \tsw\tt1,0(t0)\n"
           " 80000084:\t00000013           \tnop\n"
           " 80000086:\t8046              \tret\n")
COMMIT = "core   0: 3 0x80000080 (0x00652023) mem 0x80002000 0x00000001\n"  # the sw to NM's tohost


def toolchain(cmds):
    """Stands in for subprocess.run inside spike_trace: records every command
    and answers nm and objdump the way the pinned toolchain prints."""

    def run(cmd, **_kw):
        cmds.append(cmd)
        name = Path(cmd[0]).name
        return subprocess.CompletedProcess(
            cmd, 0, stdout={"riscv-none-elf-nm": NM, "riscv-none-elf-objdump": OBJDUMP}.get(name, ""))

    return run


check(st.MEM_BYTES == 4 * MEM_WORDS == 0x200000,
      f"spike_trace's RAM window is archtest_common's MEM_WORDS in bytes ({st.MEM_BYTES:#x})")
check(lockstep.disasm is st.disasm, "lockstep.disasm is spike_trace's, not a second copy")

with tempfile.TemporaryDirectory(prefix="asap7-toolchain.") as scratch:
    src, elf, other = (Path(scratch) / n for n in ("prog.S", "prog.elf", "other.elf"))
    src.write_text("    nop\n")
    beside = f"{Path(GCC).parent}/riscv-none-elf-"
    paths_calls, traced = [], []

    def paths():
        paths_calls.append(1)
        return P

    def run_spike(elf, timeout=600):
        traced.append(Path(elf).name)
        return COMMIT

    cmds = []
    with mock.patch.multiple(st, paths=paths, run_spike=run_spike,
                             subprocess=types.SimpleNamespace(run=toolchain(cmds))):
        st.assemble_elf(P, src, elf)
        check(cmds == [[GCC, "-march=rv32imc_zicsr", "-mabi=ilp32", "-static", "-mcmodel=medany",
                        "-fvisibility=hidden", "-nostdlib", "-nostartfiles", "-w",
                        "-T", str(HERE / "link.ld"), str(src), "-o", str(elf)]],
              "assemble_elf builds the source with the pinned GCC and link.ld's bare-metal flags")
        cmds.clear()
        check(st.symbols(P, elf) == {"cve2_act_halt": 0x80001000, "tohost": 0x80002000,
                                     "begin_signature": 0x80003000, "end_signature": 0x80003010}
              and cmds == [[f"{beside}nm", str(elf)]],
              "symbols reads the addressed symbols from the nm beside paths.env's GCC")
        cmds.clear()
        check(st.disasm(P, elf) == {0x80000080: "sw\tt1,0(t0)", 0x80000084: "nop", 0x80000086: "ret"}
              and cmds == [[f"{beside}objdump", "-d", str(elf)]],
              "disasm keys the objdump -d text by pc, from the objdump beside the same GCC")
        cmds.clear()
        with contextlib.redirect_stdout(io.StringIO()) as out:
            rc = st.main(["spike_trace.py", str(elf), str(other)])
    reported = [l.split(":")[0] for l in out.getvalue().splitlines()]
    check(rc == 0 and traced == reported == ["prog.elf", "other.elf"],
          f"spike_trace.py runs Spike once per ELF and reports one line each (exit {rc}: "
          f"{traced}, reported {reported})")
    check(len(paths_calls) == 1,
          f"paths.env is read once for both ELFs, not once per ELF ({len(paths_calls)} calls)")
    check(cmds == [[f"{beside}nm", str(elf)], [f"{beside}nm", str(other)]],
          f"and each ELF's tohost comes from the pinned nm ({cmds})")

print()
print("# 5. disasm: a mixed-width objdump listing keeps every mnemonic; headers make no entries (#327)")
# objdump -d as the pinned toolchain prints it: 32-bit rows carry an 8-hex-digit
# encoding, compressed rows 4. `add` is the one RV32IMC mnemonic made only of
# hex digits, so it is the one a greedy encoding run swallows.
MIXED = ("\nprog.elf:     file format elf32-littleriscv\n\n"
         "\nDisassembly of section .text.init:\n\n"
         "80000080 <rvtest_entry_point>:\n"
         " 80000080:\t0062a023           \tsw\tt1,0(t0)\n"
         " 80000084:\t00b50533           \tadd\ta0,a0,a1\n"
         " 80000088:\t8082              \tret\n"
         "\n"
         "8000008a <loop>:\n"
         " 8000008a:\tfff50513           \taddi\ta0,a0,-1\n"
         " 8000008e:\t058d              \taddi\ta1,a1,3\n"
         " 80000090:\t9002              \tebreak\n"
         " 80000092:\t10500073           \twfi\n"
         " 80000096:\tb7ed              \tj\t80000080 <rvtest_entry_point>\n"
         " 80000098:\t952e              \tadd\ta0,a0,a1\n")
MIXED_TEXT = {0x80000080: "sw\tt1,0(t0)", 0x80000084: "add\ta0,a0,a1", 0x80000088: "ret",
              0x8000008a: "addi\ta0,a0,-1", 0x8000008e: "addi\ta1,a1,3", 0x80000090: "ebreak",
              0x80000092: "wfi", 0x80000096: "j\t80000080 <rvtest_entry_point>",
              0x80000098: "add\ta0,a0,a1"}
mixed_cmds = []


def mixed_objdump(cmd, **_kw):
    mixed_cmds.append(cmd)
    return subprocess.CompletedProcess(cmd, 0, stdout=MIXED)


with mock.patch.object(st, "subprocess", types.SimpleNamespace(run=mixed_objdump)):
    got = lockstep.disasm(P, Path("prog.elf"))
check(got.get(0x80000084) == "add\ta0,a0,a1",
      f"an add row maps to its full instruction text, mnemonic included (got {got.get(0x80000084)!r})")
check(got == MIXED_TEXT,
      "every row of a mixed-width listing maps its pc to its complete instruction text, "
      f"and the file, section and symbol headers make no entries (got "
      f"{ {f'{pc:#x}': t for pc, t in got.items()} })")
check(mixed_cmds == [[f"{Path(GCC).parent}/riscv-none-elf-objdump", "-d", "prog.elf"]],
      f"the real disasm() ran objdump -d once for the ELF, from beside paths.env's GCC ({mixed_cmds})")

print()
print("# 6. the file digest: one copy in archtest_common for the gate and lockstep records (#481)")
import runner as gate_runner  # noqa: E402  (runner.py; its cocotb import is stood in above)

check(lockstep.sha256 is gate_runner.sha256 is sha256,
      "lockstep.sha256 and runner.sha256 are archtest_common's, not second copies")
with tempfile.TemporaryDirectory(prefix="asap7-digest.") as scratch:
    known, missing = Path(scratch) / "abc", Path(scratch) / "missing"
    known.write_bytes(b"abc")
    got = sha256(known)
    check(got == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
          f"a file's digest is the SHA-256 of its bytes in lowercase hex (got {got})")
    try:
        got = sha256(missing)
    except FileNotFoundError:
        got = None
    check(got is None, f"a missing file raises FileNotFoundError, not a digest (got {got!r})")

print()
sys.exit(summary("test_lockstep_driver"))
