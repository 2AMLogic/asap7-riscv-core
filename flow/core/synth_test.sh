#!/usr/bin/env bash
# Offline tests of synthesis proof validation and record assembly.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/asap7-synth-test.XXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT

# Run the Python embedded in the driver without fetching a PDK or running EDA tools.
sed -n "/<<'ADDER_PROOF'/,/^ADDER_PROOF$/p" "$HERE/synth.sh" | sed '1d;$d' >"$SCRATCH/proof.py"
sed -n "/<<'SYNTH_RECORD'/,/^SYNTH_RECORD$/p" "$HERE/synth.sh" | sed '1d;$d' >"$SCRATCH/record.py"
test -s "$SCRATCH/proof.py"
test -s "$SCRATCH/record.py"
sed -n "/<<'REPLAY'/,/^REPLAY$/p" "$HERE/synth.sh" | sed '1d;$d' >"$SCRATCH/replay.py"
test -s "$SCRATCH/replay.py"

python3 -I - "$HERE" "$SCRATCH" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

here, scratch = map(Path, sys.argv[1:])
response_path = scratch / "response.json"
response = json.loads((here / "records/2026-12-29/adder-sklansky/synth.json").read_text())

def check_proofs():
    response_path.write_text(json.dumps(response))
    return subprocess.run(
        [sys.executable, "-I", scratch / "proof.py", response_path, "sklansky"],
        check=False,
    ).returncode

assert check_proofs() == 0, "complete Sklansky proofs must pass"
arithmetic = response["arithmetic"]
candidate = arithmetic["candidates"][0]
proofs = candidate["adder_equivalence"]
failures = {
    "missing widths": {"adder_widths": []},
    "missing candidate": {"candidates": []},
    "wrong candidate": {"candidates": [candidate | {"architecture": "kogge-stone"}]},
    "disqualified": {"candidates": [candidate | {"disqualified_reason": "proof failed"}]},
    "empty proofs": {"candidates": [candidate | {"adder_equivalence": []}]},
    "missing proof": {"candidates": [candidate | {"adder_equivalence": proofs[1:]}]},
    "failed proof": {"candidates": [
        candidate | {"adder_equivalence": [proofs[0] | {"status": "not_equivalent"}, *proofs[1:]]},
    ]},
}
for reason, changes in failures.items():
    response["arithmetic"] = arithmetic | changes
    assert check_proofs() == 1, f"{reason} must be refused"

hierarchical = {"netlist_sha256": "a" * 64, "instance_count": 3, "area_um2": 1.0}
response_path.write_text(json.dumps(hierarchical))
request = scratch / "request.json"
request.write_text("{}")
counts = {"AND2x2_ASAP7_75t_R": 2, "INVx1_ASAP7_75t_R": 2}
stats = scratch / "netlist-stats.json"
stats.write_text(json.dumps({"design": {
    "area": 1.5, "num_cells": 4, "num_cells_by_type": counts,
}}))
archived_sha = "b" * 64

def build_record(variant, flat_stats):
    result = subprocess.check_output([
        sys.executable, "-I", scratch / "record.py", response_path,
        archived_sha, request, variant, flat_stats,
    ])
    return json.loads(result)

flat = build_record("flatten", stats)
assert flat["netlist_sha256"] == archived_sha
assert flat["instance_count"] == sum(counts.values()) and flat["instance_counts_by_type"] == counts
assert flat["area_um2"] == 1.5
assert flat["klt_hierarchical_response"] == hierarchical

default = build_record("", "")
assert default["netlist_sha256"] == archived_sha
assert default["netlist_sha256_as_emitted_by_klt"] == hierarchical["netlist_sha256"]
assert default["instance_count"] == hierarchical["instance_count"]
# The replay must go through klt's launcher (child environment, time bound,
# process group). Stub klt and check what the driver asks of it.
stub = scratch / "stub/klayout_tools"
stub.mkdir(parents=True)
(stub / "__init__.py").write_text("")
(stub / "synthesize_timeout.py").write_text(
    "def bind_yosys_timeout(request, error_cls): pass\n")
(stub / "synthesize_netlist_normalize.py").write_text(
    "def normalize_source_paths(text, sources): return text\n")
(stub / "synthesize.py").write_text("""\
import os
class SynthesizeError(Exception): pass
def _strip_signed_qualifiers(text): return text
def _run_yosys(script, *, cwd):
    if os.path.basename(script) == "hang.ys":
        raise SynthesizeError("yosys did not complete")
    with open(script + ".ran", "w") as f:
        f.write(cwd)
""")
netlist = scratch / "replay.v"
netlist.write_text("module m; endmodule\n")

def replay(script):
    boot = f"import sys; sys.path.insert(0, {str(stub.parent)!r}); exec(open(sys.argv.pop(1)).read())"
    return subprocess.run(
        [sys.executable, "-I", "-c", boot, scratch / "replay.py",
         scratch / script, netlist, scratch, "source.v"],
        check=False, capture_output=True, text=True,
    )

assert replay("replay.ys").returncode == 0
assert (scratch / "replay.ys.ran").read_text() == str(scratch)
failed = replay("hang.ys")
assert failed.returncode == 1 and "did not complete" in failed.stderr
assert not any(line.strip().startswith(("yosys -q -s", '( cd "$W" && yosys'))
               for line in (here / "synth.sh").read_text().splitlines()), "bare yosys replay"
print("synth proof, replay and record tests passed")
PY
