#!/usr/bin/env bash
# Negative control for flow/core/equiv.sh: change one gate in a scratch copy of
# one module (its first AND2x2 becomes an OR2x2) and require the same script to
# report that module not equivalent. The committed netlist is only read. ASAP7
# is a predictive PDK; nothing here is fabricated.
#
# usage: flow/core/equiv_planted.sh <netlist.v> <asap7-checkout>
#          [--module <name>] [--map-dir <dir>] [--out <dir>]
#
#   --module   the module to change (default: cve2_decoder)
#   --map-dir  register maps of the clean run, so the changed module is asked
#              about with the same map, not one derived from the change
# Exit status: 0 the planted change was caught; 1 it was not; 2 bad invocation.
set -euo pipefail

usage() { echo "usage: equiv_planted.sh <netlist.v> <asap7-checkout> [--module <name>] [--map-dir <dir>] [--out <dir>]" >&2; exit 2; }
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[[ $# -ge 2 ]] || usage
NETLIST="$1" ASAP7="$2" MODULE=cve2_decoder OUT="" PASS=(); shift 2
while [[ $# -gt 0 ]]; do
  case "$1" in
    --module) MODULE="${2:?--module takes a value}" ;;
    --out) OUT="${2:?--out takes a directory}"; PASS+=("--out" "$OUT") ;;
    --map-dir) PASS+=("$1" "${2:?$1 takes a value}") ;;
    *) usage ;;
  esac
  shift 2
done
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

python3 -I "$REPO/flow/core/equiv_lib.py" plant "$NETLIST" "$MODULE" >"$TMP/netlist.v"

# Read only the summary emitted by this invocation, after any requested records
# were published. A setup or publication failure can also return exit 1.
rc=0
"$REPO/flow/core/equiv.sh" "$TMP/netlist.v" "$ASAP7" --module "$MODULE" --print-summary \
  --tool-versions "$(dirname "$NETLIST")/tool-versions.txt" ${PASS[@]+"${PASS[@]}"} >"$TMP/summary.json" || rc=$?
[[ -n "$OUT" ]] || cat "$TMP/summary.json"
[[ $rc == 1 ]] || { echo "equiv_planted.sh: FAIL: expected exit 1 (not equivalent), got $rc" >&2; exit 1; }
python3 -I - "$TMP/summary.json" "$MODULE" <<'CHECK'
import json, sys

path, module = sys.argv[1:]
try:
    with open(path) as src:
        summary = json.load(src)
    result = summary["modules"][module]
    confirmed = (summary["exit_status"] == 1 and result["verdict"] == "not_equivalent"
                 and result["replay_confirmed"] is True)
except (OSError, ValueError, KeyError, TypeError):
    confirmed = False
if not confirmed:
    sys.exit(f"equiv_planted.sh: FAIL: no replay-confirmed mismatch for {module} in this run")
CHECK
echo "equiv_planted.sh: ok: replay confirmed the planted gate change in $MODULE" >&2
