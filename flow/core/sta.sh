#!/usr/bin/env bash
# Predicted post-route timing of the committed routed core (issue #32, T1 item 5):
# `klt sta` on the routed DEF published by issue #284, at SS, TT and FF, at the
# 1.000 ns target and the 2.000 ns fallback (spec decisions 0003 and 0024).
# Writes flow/core/records/<date>/sta/ (append-only).
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured. Every
# timing figure is a predicted tool result.
#
# usage: flow/core/sta.sh <asap7-checkout> <export-dir>
#   <export-dir>: the unpacked bundle named by
#   flow/core/records/2026-12-29/route-export.json (DEF + routed Verilog).
#   The checkout's asap7sc7p5t_28 history must contain FF_FIX_REV.
# env: RECORD_DATE, KLT_CMD, KEEP_SCRATCH as in flow/core/par.sh
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=fetch_checked.sh
source "$REPO/fetch_checked.sh"
TOP=cve2_rv32imc_wrapper
CELL_LIB=asap7sc7p5t_28_R
EXPORT_RECORD=flow/core/records/2026-12-29/route-export.json
PERIODS=(1.0 2.0)
# Decision 0024: the corrected SIMPLE RVT FF Liberty, a later upstream commit.
FF_FIX_REV=66eaebcda32195db3777da9ba3389fbe509cba76
FF_FIX_PATH=LIB/NLDM/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib.7z
FF_FIX_SHA=4a4c857f91b0fbb5efc96158c8377aa1cdc40edb387899b0dfe97ffb9db519fc
# OpenRCX rules of the ORFS commit flow/lib.sh already cites for the wire RC.
RCX_URL=https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/11aa833a11488c3a540a1d8eb4caa23fd22df703/flow/platforms/asap7/rcx_patterns.rules
RCX_SHA=32a117e5e866d3de1406e8f18d65b6f1857781f156638941a4769e25ef5252cc

[[ $# -eq 2 && -d $1 && -d $2 ]] || die "usage: flow/core/sta.sh <asap7-checkout> <export-dir>"
ASAP7="$(cd "$1" && pwd)"
EXPORT="$(cd "$2" && pwd)"
PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
PIN_PDK="$(spec_sha 'PDK (DRM')" || exit 1
PIN_KLT="$(spec_klt_pin)" || exit 1
check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"
check_pin "$ASAP7/asap7_pdk_r1p7" "$PIN_PDK" "submodule asap7_pdk_r1p7"
klt_cmd "$PIN_KLT"
setup_scratch sta
DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
OUT="$REPO/flow/core/records/$DATE/sta"
[[ ! -e "$OUT" ]] || die "flow/core/records/$DATE/sta exists (records are append-only evidence)"

# ---- the routed export must be the recorded one -------------------------------
recorded() {  # artifact filename -> recorded sha256
  python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); print(next(a["sha256"] for a in r["bundle"]["artifacts"] if a["filename"]==sys.argv[2]))' \
    "$REPO/$EXPORT_RECORD" "$1"
}
for f in "$TOP.def" "$TOP.v"; do
  [[ "$(sha "$EXPORT/$f")" == "$(recorded "$f")" ]] || die "$f does not match $EXPORT_RECORD" 1
  cp "$EXPORT/$f" "$SCRATCH/$f"
done
grep -q "^DESIGN $TOP ;" "$SCRATCH/$TOP.def" || die "the DEF design is not $TOP" 1
grep -q "^module $TOP\b" "$SCRATCH/$TOP.v" || die "the routed Verilog has no module $TOP" 1

# ---- libraries: pinned SS/TT/FF, SIMPLE FF replaced by the corrected file -----
R="$SCRATCH/pdk"; mkdir -p "$R"
build_liberty_overlay "$ASAP7" "$R" "$CELL_LIB" SS TT FF
stage_physical_overlay "$ASAP7" "$R" "$CELL_LIB"
git -C "$ASAP7/asap7sc7p5t_28" cat-file blob "$FF_FIX_REV:$FF_FIX_PATH" >"$SCRATCH/simple_ff.7z" \
  || die "cannot read $FF_FIX_PATH at $FF_FIX_REV (fetch the upstream history)" 1
[[ "$(sha "$SCRATCH/simple_ff.7z")" == "$FF_FIX_SHA" ]] || die "corrected SIMPLE FF archive digest mismatch" 1
rm "$R"/lib/7z/asap7sc7p5t_SIMPLE_RVT_FF_nldm_*.lib
uvx --quiet --from py7zr python -I -c \
  'import py7zr,sys; py7zr.SevenZipFile(sys.argv[1]).extractall(sys.argv[2])' \
  "$SCRATCH/simple_ff.7z" "$R/lib/7z"
# Evidence for decision 0024: the header and delay-ratio check on the set as published.
python3 -I "$REPO/flow/core/ff_simple_check.py" "$R/lib/7z" "$SCRATCH/ff-simple-fix.json"
# The corrected file reuses two template names of the SEQ group with other index
# values, which merge_lib refuses. Rename them in this file only (definitions and
# references; every table carries its own index_1/index_2, so no data changes).
sed -i -E 's/\((delay_template_7x7|power_template_7x7)\)/(\1_simple_ff)/g' \
  "$R"/lib/7z/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib
python3 -I "$REPO/flow/merge_lib.py" "$R/lib/${CELL_LIB}_FF.lib" "${CELL_LIB}_FF" "$R"/lib/7z/*_RVT_FF_nldm_*.lib
# Every file of a corner must state one voltage and temperature.
for c in SS:0.63:100 TT:0.7:25 FF:0.77:0; do
  IFS=: read -r corner v t <<<"$c"
  for f in "$R"/lib/7z/*_RVT_"$corner"_nldm_*.lib; do
    grep -qE "^\s*nom_voltage\s*:\s*$v\s*;" "$f" && grep -qE "^\s*nom_temperature\s*:\s*$t\s*;" "$f" \
      || die "$(basename "$f") is not at $v V / $t C" 1
  done
done

# ---- parasitics: OpenRCX on the routed DEF ------------------------------------
fetch_checked "$RCX_URL" "$SCRATCH/rcx_patterns.rules" "$RCX_SHA" || exit 1
TLEF=("$R/libs/$CELL_LIB/techlef/"*.tlef)
cat >"$SCRATCH/extract.tcl" <<TCL
read_lef ${TLEF[0]}
read_lef $R/libs/$CELL_LIB/lef/$CELL_LIB.lef
read_def $SCRATCH/$TOP.def
define_process_corner -ext_model_index 0 X
extract_parasitics -ext_model_file $SCRATCH/rcx_patterns.rules
write_spef $SCRATCH/$TOP.spef
exit
TCL
( cd "$SCRATCH" && openroad -no_splash -exit extract.tcl ) >"$SCRATCH/extract.log" 2>&1 \
  || { tail -30 "$SCRATCH/extract.log" >&2; die "parasitic extraction failed" 1; }
[[ -s "$SCRATCH/$TOP.spef" ]] || { tail -30 "$SCRATCH/extract.log" >&2; die "no SPEF written" 1; }

# OpenRCX stamps the run time; pin it so the SPEF digest reproduces.
sed -i 's/^\*DATE .*/*DATE "not recorded"/' "$SCRATCH/$TOP.spef"

# ---- one klt sta request per period, the same DEF and SPEF at three corners ---
STAGE="$SCRATCH/record"; mkdir -p "$STAGE"
for p in "${PERIODS[@]}"; do
  name="sta-${p%.*}ns"
  cat >"$SCRATCH/$name.request.json" <<JSON
{"def": "$TOP.def",
 "spef": "$TOP.spef",
 "hdl_toplevel": "$TOP",
 "pdk": {"cell_library": "$CELL_LIB", "corners": ["SS", "TT", "FF"]},
 "constraints": {"clock_port": "clk_i", "clock_period_ns": $p, "propagated_clock": true}}
JSON
  rc=0
  ( cd "$SCRATCH" && "${KLT[@]}" sta "$name.request.json" --pdk asap7 --pdk-root "$R" --format json ) \
    >"$SCRATCH/$name.json" 2>"$SCRATCH/$name.err" || rc=$?
  echo "sta.sh: $name exit $rc" >&2
  [[ $rc -eq 0 ]] || { head -c 3000 "$SCRATCH/$name.json" "$SCRATCH/$name.err" >&2; die "klt sta failed ($name)" 1; }
  cp "$SCRATCH/$name.request.json" "$STAGE/"
  record_write "$STAGE/$name.json" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME" <"$SCRATCH/$name.json"
done

# ---- record -------------------------------------------------------------------
V_OPENROAD="$(openroad_version)" || exit 1
{
  provenance_rows flow/core/sta.sh "$("${KLT[@]}" version 2>&1 | head -1)"
  echo "openroad:     $V_OPENROAD"
  echo "asap7_pdk_r1p7: $PIN_PDK"
  echo "command:      flow/core/sta.sh <asap7-checkout> <export-dir>"
  echo "input_rev:    $(git -C "$REPO" rev-parse HEAD)"
  echo "sta_script:   sha256:$(sha "$REPO/flow/core/sta.sh")"
  echo "export_record: $EXPORT_RECORD"
  for f in "$TOP.def" "$TOP.v" "$TOP.spef"; do echo "input_$f: sha256:$(sha "$SCRATCH/$f")"; done
  echo "parasitics:   OpenRCX (openroad extract_parasitics), one rule set for all corners"
  echo "rcx_rules:    $RCX_URL sha256:$RCX_SHA"
  echo "simple_ff_templates: delay_template_7x7 and power_template_7x7 renamed *_simple_ff before the merge"
  echo "simple_ff_fix: asap7sc7p5t_28@$FF_FIX_REV:$FF_FIX_PATH sha256:$FF_FIX_SHA"
  echo "tech_lef:     sha256:$(sha "$TECH_SRC")"
  echo "cell_lef:     sha256:$(sha "$CELL_LEF_SRC")"
  for f in "$R"/lib/7z/*.lib; do echo "liberty $(basename "$f"): sha256:$(sha "$f")"; done
  for c in SS TT FF; do echo "liberty_merged_$c: sha256:$(sha "$R/lib/${CELL_LIB}_$c.lib")"; done
} >"$STAGE/tool-versions.txt"
cp "$SCRATCH/ff-simple-fix.json" "$STAGE/"
record_leak_guard "$STAGE"
mkdir -p "$OUT"
cp "$STAGE"/* "$OUT/"
echo "sta.sh: record -> ${OUT#"$REPO"/}" >&2
