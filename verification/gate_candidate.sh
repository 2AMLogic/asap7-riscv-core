#!/usr/bin/env bash
# Zero-delay gate-level riscv-arch-test of a named netlist (issue #454), with
# the programs, cell models, testbench and excluded.json of
# `run.sh --core --gate`, simulated by Verilator (core/gate_candidate.py says
# why). That mode's own selection (core/archtest_common.py NETLIST) and its
# Icarus simulator are left as they are.
#
#   verification/gate_candidate.sh <netlist-in-repo> [--negative-control]
#
# Writes <run-dir>/record.json (netlist path and hash, programs, failures).
# ASAP7 is a predictive PDK; functional only, no timing is checked.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=verification/lib.sh
. "$HERE/lib.sh"
usage="usage: gate_candidate.sh <netlist-in-repo> [--negative-control]"
[ $# -ge 1 ] && [ -f "$1" ] || die "$usage"
NETLIST="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
NEGATIVE=()
if [ $# -eq 2 ] && [ "$2" = --negative-control ]; then
  NEGATIVE=(--negative-control)
elif [ $# -ne 1 ]; then
  die "$usage"
fi

check_version verilator \
  "$(verilator --version | sed -n '1s/^Verilator \([0-9][0-9.]*\).*/\1/p')"
check_version python \
  "$(python3 -c 'import platform; print(platform.python_version())')"
VENV="$HERE/.venv"
setup_venv "$VENV" "$HERE/requirements.txt"
"$HERE/core/setup.sh"

RUN_DIR="$HERE/runs/gate-$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$RUN_DIR"
echo "run dir: $RUN_DIR"
rc=0
"$VENV/bin/python" "$HERE/core/gate_candidate.py" "$NETLIST" "$RUN_DIR" "${NEGATIVE[@]}" || rc=$?
if [ ${#NEGATIVE[@]} -gt 0 ]; then
  negative_control_verdict "$VENV/bin/python" "$rc" "$RUN_DIR/results.xml" \
    ': 1/[0-9]+ signature words differ'
  exit 0
fi
exit "$rc"
