#!/usr/bin/env bash
# Pre-route timing of the committed core netlist (issue #450): the pinned
# place-and-route request (par_request, flow/lib.sh) stopped at its "cts"
# stage -- no global or detailed route -- once with the corrected Liberty merge
# and once with the pre-fix one, then OpenSTA on each placement at SS and TT
# with the corrected library. Writes a dated record under
# flow/core/records/<date>/ (append-only; it holds no netlist.v or par.json,
# so no other flow selects it).
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured. Timing is
# predicted and wire delays are placement estimates, not extracted.
#
# usage: flow/core/preroute_timing.sh <asap7-checkout>   (pins as for par.sh)
#        flow/core/preroute_timing.sh <asap7-checkout> --netlist <path> --label <name>
#
# The second form (issue #454) times one named netlist, committed at HEAD, with
# the corrected library only: place + CTS once, then STA at 1.0 and 2.0 ns at SS
# and TT. It writes flow/core/records/<date>/preroute-<name>/.
# env: RECORD_DATE, KLT_CMD, KEEP_SCRATCH as in flow/core/par.sh
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=flow/core/record_publish.sh
source "$REPO/flow/core/record_publish.sh"
# shellcheck source=flow/core/committed_gds.sh
source "$REPO/flow/core/committed_gds.sh"
TOP=cve2_rv32imc_wrapper
CELL_LIB=asap7sc7p5t_28_R
# Parent of 52ce9cb, the commit that added the Liberty template union.
OLD_MERGE_REV=10453cd9376ca9c1206f7dcd02b1c58e8b135a54

usage="usage: flow/core/preroute_timing.sh <asap7-checkout> [--netlist <path> --label <name>]"
CANDIDATE=""
LABEL=""
if [[ $# -eq 5 && $2 == --netlist && $4 == --label ]]; then
  CANDIDATE="$3"
  LABEL="$5"
  [[ "$LABEL" =~ ^[a-z0-9-]+$ ]] || die "$usage"
else
  [[ $# -eq 1 ]] || die "$usage"
fi
[[ -d $1 ]] || die "$usage"
ASAP7="$(cd "$1" && pwd)"
PERIODS=(1.0 2.0)
PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
PIN_PDK="$(spec_sha 'PDK (DRM')" || exit 1
PIN_KLT="$(spec_klt_pin)" || exit 1
check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"
check_pin "$ASAP7/asap7_pdk_r1p7" "$PIN_PDK" "submodule asap7_pdk_r1p7"
klt_cmd "$PIN_KLT"
setup_scratch preroute
if [[ -z "$CANDIDATE" ]]; then
  record_date_gate core
else
  DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
  OUT="$REPO/flow/core/records/$DATE/preroute-$LABEL"
  [[ ! -e "$OUT" ]] || die "flow/core/records/$DATE/preroute-$LABEL exists (records are append-only evidence)"
fi

INPUT_REV="$(git -C "$REPO" rev-parse --verify 'HEAD^{commit}')"
NETLIST_SRC="${CANDIDATE:-$(committed_record_path "$INPUT_REV" netlist.v)}"
[[ -n "$NETLIST_SRC" ]] || die "no committed netlist at HEAD" 1
git -C "$REPO" cat-file blob "$INPUT_REV:$NETLIST_SRC" >"$SCRATCH/netlist.v" \
  || die "$NETLIST_SRC is not committed at HEAD" 1

# ---- two overlays differing only in the Liberty merge ------------------------
OVERLAYS=(new old)
RUNS=(new old repeat)
if [[ -n "$CANDIDATE" ]]; then OVERLAYS=(new); RUNS=(new); fi
for v in "${OVERLAYS[@]}"; do
  R="$SCRATCH/pdk_$v"; mkdir -p "$R"
  build_liberty_overlay "$ASAP7" "$R" "$CELL_LIB" SS TT
  stage_physical_overlay "$ASAP7" "$R" "$CELL_LIB"
done
if [[ -z "$CANDIDATE" ]]; then
  git -C "$REPO" cat-file blob "$OLD_MERGE_REV:flow/merge_lib.py" >"$SCRATCH/merge_lib_old.py" \
    || die "cannot read flow/merge_lib.py at $OLD_MERGE_REV (needs full history)" 1
  for c in SS TT; do
    python3 -I "$SCRATCH/merge_lib_old.py" "$SCRATCH/pdk_old/lib/${CELL_LIB}_$c.lib" \
      "${CELL_LIB}_$c" "$SCRATCH"/pdk_old/lib/7z/*_RVT_"$c"_nldm_*.lib
  done
fi

# ---- place + CTS; "repeat" is a second corrected-library run -----------------
for v in "${RUNS[@]}"; do
  W="$SCRATCH/work_$v"; mkdir -p "$W"
  lib=$v; [[ $v != repeat ]] || lib=new
  cp "$SCRATCH/netlist.v" "$W/${TOP}_synth.v"
  par_request "$TOP" clk_i "$CELL_LIB" \
    | python3 -I -c 'import json,sys; d=json.load(sys.stdin); d["target_stage"]="cts"; print(json.dumps(d))' \
      >"$W/par.req.json"
  echo "preroute_timing.sh: place + CTS ($v)" >&2
  rc=0; start=$SECONDS
  ( cd "$W" && "${KLT[@]}" place-and-route par.req.json --pdk asap7 \
      --pdk-root "$SCRATCH/pdk_$lib" --format json ) >"$W/response.json" 2>"$W/klt.err" || rc=$?
  echo "preroute_timing.sh: $v finished in $((SECONDS - start)) s (exit $rc)" >&2
  if [[ $rc -ne 0 ]] || ! python3 -I "$REPO/flow/record_lib.py" usable "$W/response.json"; then
    head -c 3000 "$W/response.json" "$W/klt.err" >&2
    die "klt place-and-route failed for $v" 1
  fi
  ODB="$W/.klt/place-and-route/${TOP}_cts.odb"
  [[ -s "$ODB" ]] || die "no CTS checkpoint for $v" 1
  [[ -s "$W/.klt/place-and-route/${TOP}.cts.def" ]] || die "no CTS DEF for $v" 1
done

# ---- STA: each library variant's placement, corrected library, SS and TT -----
# The containerised openroad mounts only the working and temp directories.
cp "$REPO/flow/core/preroute_sta.tcl" "$SCRATCH/"
run_sta() {  # variant corner period report-name
  OPENROAD_STA_ODB="$SCRATCH/work_$1/.klt/place-and-route/${TOP}_cts.odb" \
  OPENROAD_STA_LIB="$SCRATCH/pdk_new/lib/${CELL_LIB}_$2.lib" \
  OPENROAD_STA_OUT="$SCRATCH/$4" OPENROAD_STA_PERIOD="$3" \
    openroad -no_splash -exit "$SCRATCH/preroute_sta.tcl" >"$SCRATCH/$4.log" 2>&1 \
    || { tail -30 "$SCRATCH/$4.log" >&2; die "STA failed ($4)" 1; }
}
for c in SS TT; do
  if [[ -n "$CANDIDATE" ]]; then
    for p in "${PERIODS[@]}"; do run_sta new "$c" "$p" "sta_new_p${p}_$c"; done
  else
    for v in new old; do run_sta "$v" "$c" 1.0 "sta_${v}_$c"; done
  fi
done

# ---- record ------------------------------------------------------------------
KLT_V="$("${KLT[@]}" version 2>&1 | head -1 || true)"
V_OPENROAD="$(openroad_version)" || exit 1
STAGE="$SCRATCH/record"; mkdir -p "$STAGE"
if [[ -n "$CANDIDATE" ]]; then
  SUMMARY=(--candidate "$SCRATCH" "$TOP" "$INPUT_REV" "$NETLIST_SRC" "$(sha "$SCRATCH/netlist.v")" "${PERIODS[@]}")
else
  SUMMARY=("$SCRATCH" "$TOP" "$INPUT_REV" "$NETLIST_SRC" "$(sha "$SCRATCH/netlist.v")" "$OLD_MERGE_REV")
fi
python3 -I "$REPO/flow/core/preroute_summary.py" "${SUMMARY[@]}" \
  | record_write "$STAGE/preroute-timing.json" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME"
{
  provenance_rows flow/core/preroute_timing.sh "$KLT_V"
  echo "openroad:     $V_OPENROAD"
  echo "asap7_pdk_r1p7: $PIN_PDK"
  echo "command:      flow/core/preroute_timing.sh <asap7-checkout>${CANDIDATE:+ --netlist $CANDIDATE --label $LABEL}"
  echo "input_rev:    $INPUT_REV"
  [[ -n "$CANDIDATE" ]] || echo "old_merge_rev: $OLD_MERGE_REV"
  echo "tech_lef_source:  sha256:$(sha "$TECH_SRC")"
  echo "cell_lef:     sha256:$(sha "$CELL_LEF_SRC")"
  for v in "${OVERLAYS[@]}"; do
    for c in SS TT; do
      echo "liberty_${v}_$c: sha256:$(sha "$SCRATCH/pdk_$v/lib/${CELL_LIB}_$c.lib")"
    done
  done
  echo "input_netlist: $NETLIST_SRC  sha256:$(sha "$SCRATCH/netlist.v")"
  echo "sta_script:   sha256:$(sha "$REPO/flow/core/preroute_sta.tcl")"
} >"$STAGE/tool-versions.txt"

# Stage reports: the klt responses and the OpenSTA text reports, host paths
# redacted, one gzip per file so the record stays small.
mkdir -p "$STAGE/reports"
keep() {  # src name
  sed -e "s|$SCRATCH|<scratch>|g" -e "s|$ASAP7|<asap7-checkout>|g" \
      -e "s|$REPO|<repo>|g" -e "s|$HOME|<home>|g" "$1" | gzip -9n >"$STAGE/reports/$2.gz"
}
for v in "${RUNS[@]}"; do keep "$SCRATCH/work_$v/response.json" "klt_${v}_response.json"; done
for f in "$SCRATCH"/sta_*.rpt; do keep "$f" "$(basename "$f")"; done
if zgrep -lE '(/home/|/tmp/|/Users/|/root/)' "$STAGE"/reports/*.gz >&2; then
  die "a stage report leaks an absolute host path" 1
fi
record_leak_guard "$STAGE"

record_publish_begin "$OUT"
mkdir -p "$OUT/reports"
if ! { record_publish "$STAGE" "$OUT" preroute-timing.json tool-versions.txt \
       && cp -n "$STAGE"/reports/*.gz "$OUT/reports/"; }; then
  rm -rf "$OUT/reports"; record_rollback
  die "publishing the record failed; retry the run" 1
fi
echo "preroute_timing.sh: record -> ${OUT#"$REPO"/}" >&2
