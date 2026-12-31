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
NETLIST="$1" ASAP7="$2" MODULE=cve2_decoder PASS=(); shift 2
while [[ $# -gt 0 ]]; do
  case "$1" in
    --module) MODULE="${2:?--module takes a value}" ;;
    --map-dir|--out) PASS+=("$1" "${2:?$1 takes a value}") ;;
    *) usage ;;
  esac
  shift 2
done
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

awk -v module="$MODULE" '/^module / && $0 ~ ("[\\\\ ]" module " *\\(") { inside = 1 }
     inside && !done && sub(/AND2x2_ASAP7_75t_R/, "OR2x2_ASAP7_75t_R") { done = 1 }
     /^endmodule/ { inside = 0 }
     { print }
     END { exit !done }' "$NETLIST" >"$TMP/netlist.v" \
  || { echo "equiv_planted.sh: no AND2x2 found in $MODULE" >&2; exit 1; }

rc=0
"$REPO/flow/core/equiv.sh" "$TMP/netlist.v" "$ASAP7" --module "$MODULE" \
  --tool-versions "$(dirname "$NETLIST")/tool-versions.txt" ${PASS[@]+"${PASS[@]}"} || rc=$?
[[ $rc == 1 ]] || { echo "equiv_planted.sh: FAIL: expected exit 1 (not equivalent), got $rc" >&2; exit 1; }
echo "equiv_planted.sh: ok: the planted gate change in $MODULE is reported not equivalent" >&2
