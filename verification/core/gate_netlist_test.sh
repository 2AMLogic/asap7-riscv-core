#!/usr/bin/env bash
# Check the DUT selected by the gate harness against both committed gate runs.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
python3 -I - <<'PY'
import hashlib
import json
import sys

sys.path.insert(0, ".")
from archtest_common import NETLIST, REPO

actual = {
    "path": NETLIST.relative_to(REPO).as_posix(),
    "sha256": hashlib.sha256(NETLIST.read_bytes()).hexdigest(),
}
records = REPO / "verification" / "records" / "2026-11-15"
errors = []
for name in ("gate-core-archtest.json", "gate-core-archtest-negative-control.json"):
    record = records / name
    expected = json.loads(record.read_text()).get("netlist")
    if not isinstance(expected, dict):
        errors.append(f"{name}: missing or invalid netlist object")
        continue
    for field, value in actual.items():
        recorded = expected.get(field)
        if recorded != value:
            errors.append(f"{name}: netlist.{field} records {recorded!r}, checkout has {value!r}")
if errors:
    sys.exit("\n".join(errors))
print(f"Both gate records match {actual['path']} (sha256 {actual['sha256']})")
PY
