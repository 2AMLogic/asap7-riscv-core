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

# A proof result is delivered only after its summary and any requested records.
# Helpers can exit the shell themselves (including with status 1 on I/O errors).
SCRATCH="" publish_tmp="" proof_status=3 publishing=0
finish() {
  local status="$1"
  if (( publishing )); then record_rollback; fi
  if [[ -n "$publish_tmp" ]]; then rm -rf -- "$publish_tmp" || exit 3; fi
  if [[ -n "$SCRATCH" && ${KEEP_SCRATCH:-0} != 1 ]]; then rm -rf -- "$SCRATCH" || exit 3; fi
  case "$status" in
    0) exit "$proof_status" ;;
    2) exit 2 ;;  # refused invocation
    *) exit 3 ;;
  esac
}
trap 'finish "$?"' EXIT

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=flow/core/record_publish.sh
source "$REPO/flow/core/record_publish.sh"
EQUIV_KLT=klayout-tools@git+https://github.com/2AMLogic/klayout-tools@b37cfc81f05a7577295bb6e6c07c97884b33c9d0
TOP=cve2_rv32imc_wrapper
CELL_LIB=asap7sc7p5t_28_R

OUT="" TOOL_VERSIONS="" PRINT_SUMMARY=0 ARGS=() PASS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --print-summary) PRINT_SUMMARY=1 ;;
    --out|--tool-versions|--module|--timeout-s|--map-dir)
      [[ -n "${2:-}" ]] || die "$1 takes a value"
      case "$1" in
        --out) OUT="$2" ;;
        --tool-versions) TOOL_VERSIONS="$2" ;;
        *) PASS+=("$1" "$2") ;;
      esac
      shift ;;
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
existing_dir=0
if [[ -n "$OUT" ]]; then
  if [[ -d "$OUT" ]]; then
    existing_dir=1
    shopt -s nullglob
    records=("$OUT"/*.json)
    if (( ${#records[@]} )) || [[ -e "$OUT/tool-versions.txt" ]]; then
      die "records already exist in $OUT (records are append-only evidence)"
    fi
  elif [[ -e "$OUT" || -L "$OUT" ]]; then
    die "not a directory: $OUT"
  fi
fi

PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"
klt_cmd "$EQUIV_KLT"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/asap7-equiv.XXXXXX")"

"$REPO/flow/core/fetch.sh" "$SCRATCH/upstream" >&2
# shellcheck source=flow/core/sv2v.sh
source "$REPO/flow/core/sv2v.sh"
sv2v_ensure "$REPO/flow/build"
W="$SCRATCH/work"; mkdir -p "$W"
sv2v_convert "$SV2V" "$SCRATCH/upstream" "$REPO/rtl/$TOP.sv" "$TOP" "$W/$TOP.v"
build_liberty_overlay "$ASAP7" "$SCRATCH/pdk" "$CELL_LIB" SS

proof_status=0
python3 -I "$REPO/flow/core/equiv_lib.py" --netlist "$NETLIST" --gold "$W/$TOP.v" \
  --liberty "$SCRATCH/pdk/lib/${CELL_LIB}_SS.lib" --tool-versions "$TOOL_VERSIONS" \
  --klt "${KLT[*]}" --work "$W" --out "$SCRATCH/out" ${PASS[@]+"${PASS[@]}"} || proof_status=$?
python3 -I "$REPO/flow/core/equiv_lib.py" check-summary "$SCRATCH/out/summary.json" "$proof_status" \
  || die "no valid summary for proof exit $proof_status" 3

if [[ -z "$OUT" ]]; then
  cat "$SCRATCH/out/summary.json"
  exit 0  # finish returns the proof status
fi

# Stage on the destination filesystem for atomic directory publication. Keep an
# existing directory (including unrelated files) and use exclusive file links
# there, with the common provenance file first and the summary installed last.
if (( existing_dir )); then
  stage="$SCRATCH/record"
else
  parent="$(dirname -- "$OUT")"
  mkdir -p -- "$parent"
  publish_tmp="$(mktemp -d -- "$parent/.equiv.XXXXXX")"
  stage="$publish_tmp/record"
fi
mkdir -- "$stage"
reports=()
for f in "$SCRATCH"/out/*.json; do
  name="${f##*/}"
  record_write "$stage/$name" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME" <"$f"
  if [[ "$name" != summary.json ]]; then reports+=("$name"); fi
done

hash_row() {
  local digest
  digest="$(sha "$2")"
  printf '%-13s sha256:%s\n' "$1" "$digest"
}

# provenance_rows labels the klt version with PIN_KLT.
PIN_KLT="$EQUIV_KLT"
if [[ -n "${KLT_CMD:-}" ]]; then PIN_KLT="KLT_CMD override"; fi
klt_version="$("${KLT[@]}" version)" || klt_version=unknown
{
  provenance_rows flow/core/equiv.sh "$klt_version"
  echo "klt_default_pin: $EQUIV_KLT"
  python3 -I "$REPO/flow/core/equiv_lib.py" tool-identity "${KLT[@]}"
  echo "sv2v:         $SV2V_VERSION  (release asset sha256 $PIN_SV2V_SHA)"
  echo "iverilog:     $(iverilog -V 2>&1 | head -1)"
  hash_row "reuse.lock.json:" "$REPO/reuse.lock.json"
  hash_row "wrapper:" "$REPO/rtl/$TOP.sv"
  hash_row "converted_verilog:" "$W/$TOP.v"
  hash_row "liberty_corner: RVT SS (merged, as shipped)" "$SCRATCH/pdk/lib/${CELL_LIB}_SS.lib"
  hash_row "netlist:" "$NETLIST"
} >"$stage/tool-versions.txt"
record_leak_guard "$stage"
if [[ -n "$publish_tmp" ]]; then
  rename_noreplace "$stage" "$OUT"
else
  record_publish_begin "$OUT"
  publishing=1
  record_publish "$stage" "$OUT" tool-versions.txt "${reports[@]}" summary.json
  publishing=0
fi
if [[ $PRINT_SUMMARY == 1 ]]; then
  cat "$SCRATCH/out/summary.json"
fi
echo "equiv.sh: records -> $OUT (exit $proof_status)" >&2
