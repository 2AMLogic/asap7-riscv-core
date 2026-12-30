#!/usr/bin/env bash
# Negative control for flow/core/equiv.sh: change one gate in a scratch copy of
# one module (the first AND2x2 of cve2_decoder becomes an OR2x2) and require
# the same script to report that module not equivalent. The committed netlist
# is only read. ASAP7 is a predictive PDK; nothing here is fabricated.
#
# usage: flow/core/equiv_planted.sh <netlist.v> <asap7-checkout> [--out <dir>]
# Exit status: 0 the planted change was caught; 1 it was not.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[[ $# -ge 2 ]] || { echo "usage: equiv_planted.sh <netlist.v> <asap7-checkout> [--out <dir>]" >&2; exit 2; }
NETLIST="$1" ASAP7="$2"; shift 2
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

awk '/^module .*cve2_decoder *\(/ { inside = 1 }
     inside && !done && sub(/AND2x2_ASAP7_75t_R/, "OR2x2_ASAP7_75t_R") { done = 1 }
     /^endmodule/ { inside = 0 }
     { print }
     END { exit !done }' "$NETLIST" >"$TMP/netlist.v" \
  || { echo "equiv_planted.sh: no AND2x2 found in cve2_decoder" >&2; exit 1; }

rc=0
"$REPO/flow/core/equiv.sh" "$TMP/netlist.v" "$ASAP7" --module cve2_decoder \
  --tool-versions "$(dirname "$NETLIST")/tool-versions.txt" "$@" || rc=$?
[[ $rc == 1 ]] || { echo "equiv_planted.sh: FAIL: expected exit 1 (not equivalent), got $rc" >&2; exit 1; }
echo "equiv_planted.sh: ok: the planted gate change is reported not equivalent" >&2
