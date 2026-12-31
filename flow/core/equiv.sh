#!/usr/bin/env bash
# RTL-to-netlist equivalence of the core netlist, module by module (issue #461):
# fetch the pinned CVE2 closure, convert it with the pinned sv2v, check it
# against the netlist's recorded converted_verilog hash, and run `klt equiv`
# (engine yosys-sequential) for each module (flow/core/equiv_lib.py).
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured.
#
# usage: flow/core/equiv.sh <netlist.v> <asap7-checkout> [--out <dir>]
#          [--module <name>]... [--tool-versions <file>] [--timeout-s <N>]
#          [--map-dir <dir>] [--print-summary]
#
#   --out            write the reports, summary.json and tool-versions.txt
#                    there (refused if it already holds records); default:
#                    scratch only, summary on stdout
#   --print-summary  also emit the summary on stdout after publishing --out
#   --module         prove only these (default: decoder, ALU, register file,
#                    load-store unit, controller, clock gate)
#   --tool-versions  the netlist's provenance file (default: the
#                    tool-versions.txt beside the netlist)
#   --map-dir        use the <module>.map.json register maps in <dir> instead of
#                    deriving them (flow/core/equiv_map.py)
#
# Environment: KLT_CMD overrides the klt run. The default is EQUIV_KLT below, a
# throwaway uvx environment. It is newer than the flow's spec pin because the
# pin takes no register map and mis-imports the flip-flop's Liberty; the spec
# pin is unchanged.
#
# Exit status: 0 every requested module equivalent; 1 a replay-confirmed counterexample; 2
# refused invocation; 3 inconclusive (never a pass).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
EQUIV_KLT=klayout-tools@git+https://github.com/2AMLogic/klayout-tools@b37cfc81f05a7577295bb6e6c07c97884b33c9d0
TOP=cve2_rv32imc_wrapper
CELL_LIB=asap7sc7p5t_28_R

OUT="" TOOL_VERSIONS="" PRINT_SUMMARY=0 ARGS=() PASS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --print-summary) PRINT_SUMMARY=1 ;;
    --out) OUT="${2:?--out takes a directory}"; shift ;;
    --tool-versions) TOOL_VERSIONS="${2:?--tool-versions takes a file}"; shift ;;
    --module|--timeout-s) PASS+=("$1" "${2:?$1 takes a value}"); shift ;;
    --map-dir) PASS+=("$1" "${2:?--map-dir takes a directory}"); shift ;;
    -*) die "unknown option: $1" ;;
    *) ARGS+=("$1") ;;
  esac
  shift
done
[[ ${#ARGS[@]} == 2 ]] || die "usage: flow/core/equiv.sh <netlist.v> <asap7-checkout> [options]"
[[ -f "${ARGS[0]}" ]] || die "no such netlist: ${ARGS[0]}"
[[ -d "${ARGS[1]}" ]] || die "not a directory: ${ARGS[1]}"
NETLIST="$(cd "$(dirname "${ARGS[0]}")" && pwd)/$(basename "${ARGS[0]}")"
ASAP7="$(cd "${ARGS[1]}" && pwd)"
TOOL_VERSIONS="${TOOL_VERSIONS:-$(dirname "$NETLIST")/tool-versions.txt}"
[[ -z "$OUT" ]] || ! compgen -G "$OUT/*.json" >/dev/null \
  || die "records already exist in $OUT (records are append-only evidence)"

PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"
PIN_KLT="$EQUIV_KLT"
klt_cmd "$PIN_KLT"
setup_scratch equiv

"$REPO/flow/core/fetch.sh" "$SCRATCH/upstream" >&2
# shellcheck source=flow/core/sv2v.sh
source "$REPO/flow/core/sv2v.sh"
sv2v_ensure "$REPO/flow/build"
W="$SCRATCH/work"; mkdir -p "$W"
sv2v_convert "$SV2V" "$SCRATCH/upstream" "$REPO/rtl/$TOP.sv" "$TOP" "$W/$TOP.v"
build_liberty_overlay "$ASAP7" "$SCRATCH/pdk" "$CELL_LIB" SS

rc=0
python3 -I "$REPO/flow/core/equiv_lib.py" --netlist "$NETLIST" --gold "$W/$TOP.v" \
  --liberty "$SCRATCH/pdk/lib/${CELL_LIB}_SS.lib" --tool-versions "$TOOL_VERSIONS" \
  --klt "${KLT[*]}" --work "$W" --out "$SCRATCH/out" ${PASS[@]+"${PASS[@]}"} || rc=$?
[[ -f "$SCRATCH/out/summary.json" ]] || die "no summary was produced (exit $rc)" 3

if [[ -z "$OUT" ]]; then
  cat "$SCRATCH/out/summary.json"
  exit "$rc"
fi
mkdir -p "$OUT"
for f in "$SCRATCH"/out/*.json; do
  record_write "$OUT/$(basename "$f")" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME" <"$f"
done
{
  provenance_rows flow/core/equiv.sh "$("${KLT[@]}" version 2>&1 | head -1 || true)"
  echo "klt_python:   $(uvx --quiet --from "$PIN_KLT" python --version 2>&1)"
  echo "sv2v:         $SV2V_VERSION  (release asset sha256 $PIN_SV2V_SHA)"
  echo "klt_source:   $PIN_KLT"
  echo "iverilog:     $(iverilog -V 2>&1 | head -1)"
  echo "reuse.lock.json: sha256:$(sha "$REPO/reuse.lock.json")"
  echo "wrapper:      sha256:$(sha "$REPO/rtl/$TOP.sv")"
  echo "converted_verilog: sha256:$(sha "$W/$TOP.v")"
  echo "liberty_corner: RVT SS (merged, as shipped)  sha256:$(sha "$SCRATCH/pdk/lib/${CELL_LIB}_SS.lib")"
  echo "netlist:      sha256:$(sha "$NETLIST")"
} >"$OUT/tool-versions.txt"
record_leak_guard "$OUT"
if [[ $PRINT_SUMMARY == 1 ]]; then
  cat "$SCRATCH/out/summary.json"
fi
echo "equiv.sh: records -> $OUT (exit $rc)" >&2
exit "$rc"
