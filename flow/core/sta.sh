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
#   STA_SPLIT_CORNERS=1 publishes one native request/report per period and corner.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=flow/core/record_publish.sh
source "$REPO/flow/core/record_publish.sh"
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
INPUT_REV="$(git -C "$REPO" rev-parse HEAD)"
ASAP7="$(cd "$1" && pwd)"
EXPORT="$(cd "$2" && pwd)"
setup_scratch sta
DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
OUT="$REPO/flow/core/records/$DATE/sta"
[[ ! -e "$OUT" && ! -L "$OUT" ]] || die "flow/core/records/$DATE/sta exists (records are append-only evidence)"

# Use the same repository revision for the spec pins and the routed export.
mkdir -p "$SCRATCH/spec"
for f in spec/pdk-bringup.md spec/core.md; do
  git -C "$REPO" cat-file blob "$INPUT_REV:$f" >"$SCRATCH/$f"
done
PIN_UPSTREAM="$(REPO="$SCRATCH" spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(REPO="$SCRATCH" spec_sha 'Cell library')" || exit 1
PIN_PDK="$(REPO="$SCRATCH" spec_sha 'PDK (DRM')" || exit 1
PIN_KLT="$(REPO="$SCRATCH" spec_klt_pin)" || exit 1
CELLS="$ASAP7/asap7sc7p5t_28"
PDK="$ASAP7/asap7_pdk_r1p7"
check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$CELLS" "$PIN_CELLS" "submodule asap7sc7p5t_28"
check_pin "$PDK" "$PIN_PDK" "submodule asap7_pdk_r1p7"
klt_cmd "$PIN_KLT"

# ---- the routed export must be the recorded one -------------------------------
git -C "$REPO" cat-file blob "$INPUT_REV:$EXPORT_RECORD" >"$SCRATCH/route-export.json"
for f in "$TOP.def" "$TOP.v"; do
  cp -- "$EXPORT/$f" "$SCRATCH/$f"
done
python3 -I - "$SCRATCH/route-export.json" "$TOP.def" "$TOP.v" >"$SCRATCH/route.sha256" <<'PYTHON'
import json, sys
with open(sys.argv[1]) as record:
    artifacts = json.load(record)["bundle"]["artifacts"]
for name in sys.argv[2:]:
    (digest,) = [a["sha256"] for a in artifacts if a["filename"] == name]
    print(f"{digest}  {name}")
PYTHON
( cd "$SCRATCH" && sha256sum --check --strict route.sha256 ) || die "routed inputs do not match $INPUT_REV:$EXPORT_RECORD" 1
grep -q "^DESIGN $TOP ;" "$SCRATCH/$TOP.def" || die "the DEF design is not $TOP" 1
grep -q "^module $TOP\b" "$SCRATCH/$TOP.v" || die "the routed Verilog has no module $TOP" 1

# ---- libraries: pinned SS/TT/FF, SIMPLE FF replaced by the corrected file -----
# Feed the shared Liberty builder a private snapshot of the pinned decks, and
# write the two LEFs from their pinned objects. A checkout at the expected HEAD
# can still have modified or untracked files. These are the only PDK files the
# timing run reads; the routing drivers' GDS and layer map are not staged.
PINNED="$SCRATCH/pinned"
mkdir -p "$PINNED/asap7sc7p5t_28"
git -C "$CELLS" archive --format=tar "$PIN_CELLS" 'LIB/NLDM/*_RVT_*_nldm_*.lib.7z' \
  | tar -xf - -C "$PINNED/asap7sc7p5t_28"
R="$SCRATCH/pdk"
build_liberty_overlay "$PINNED" "$R" "$CELL_LIB" SS TT FF
# OpenROAD runs in SCRATCH. Relative names leave host path characters out of Tcl.
TECH_LEF="pdk/libs/$CELL_LIB/techlef/${CELL_LIB}__nom.tlef"
CELL_LEF="pdk/libs/$CELL_LIB/lef/$CELL_LIB.lef"
mkdir -p "$SCRATCH/${TECH_LEF%/*}" "$SCRATCH/${CELL_LEF%/*}"
git -C "$CELLS" cat-file blob "$PIN_CELLS:techlef_misc/asap7_tech_1x_201209.lef" >"$SCRATCH/$TECH_LEF"
git -C "$CELLS" cat-file blob "$PIN_CELLS:LEF/asap7sc7p5t_28_R_1x_220121a.lef" >"$SCRATCH/$CELL_LEF"
git -C "$CELLS" cat-file blob "$FF_FIX_REV:$FF_FIX_PATH" >"$SCRATCH/simple_ff.7z" \
  || die "cannot read $FF_FIX_PATH at $FF_FIX_REV (fetch the upstream history)" 1
[[ "$(sha "$SCRATCH/simple_ff.7z")" == "$FF_FIX_SHA" ]] || die "corrected SIMPLE FF archive digest mismatch" 1
rm "$R"/lib/7z/asap7sc7p5t_SIMPLE_RVT_FF_nldm_*.lib
uvx --quiet --from py7zr python -I -c \
  'import py7zr,sys; py7zr.SevenZipFile(sys.argv[1]).extractall(sys.argv[2])' \
  "$SCRATCH/simple_ff.7z" "$R/lib/7z"
# Evidence for decision 0024: the header and delay-ratio check on the set as published.
python3 -I "$REPO/flow/core/ff_simple_check.py" --require-corner-headers "$R/lib/7z" "$SCRATCH/ff-simple-fix.json"
# The corrected file reuses two template names of the SEQ group with other index
# values, which merge_lib refuses. Rename them in this file only (definitions and
# references; every table carries its own index_1/index_2, so no data changes).
sed -i -E 's/\((delay_template_7x7|power_template_7x7)\)/(\1_simple_ff)/g' \
  "$R"/lib/7z/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib
python3 -I "$REPO/flow/merge_lib.py" "$R/lib/${CELL_LIB}_FF.lib" "${CELL_LIB}_FF" "$R"/lib/7z/*_RVT_FF_nldm_*.lib

# ---- parasitics: OpenRCX on the routed DEF ------------------------------------
fetch_checked "$RCX_URL" "$SCRATCH/rcx_patterns.rules" "$RCX_SHA" || exit 1
cat >"$SCRATCH/extract.tcl" <<TCL
read_lef $TECH_LEF
read_lef $CELL_LEF
read_def $TOP.def
define_process_corner -ext_model_index 0 X
extract_parasitics -ext_model_file rcx_patterns.rules
write_spef $TOP.spef
exit
TCL
( cd "$SCRATCH" && openroad -no_splash -exit extract.tcl ) >"$SCRATCH/extract.log" 2>&1 \
  || { tail -30 "$SCRATCH/extract.log" >&2; die "parasitic extraction failed" 1; }
[[ -s "$SCRATCH/$TOP.spef" ]] || { tail -30 "$SCRATCH/extract.log" >&2; die "no SPEF written" 1; }

# OpenRCX stamps the run time; pin it so the SPEF digest reproduces.
sed -i 's/^\*DATE .*/*DATE "not recorded"/' "$SCRATCH/$TOP.spef"

# ---- one klt sta request per period, the same DEF and SPEF at three corners ---
STAGE="$SCRATCH/record"; mkdir -p "$STAGE"
# klt builds an absolute Tcl script pathname from its request directory. The
# pinned OpenROAD splits that pathname on spaces when sourcing its script.
# On Linux, /proc/self/cwd names this same scratch directory in both processes.
request_dir=.
[[ ! -d /proc/self/cwd ]] || request_dir=/proc/self/cwd
run_request() {
  local p="$1" name="$2" corners="$3"
  # klt writes .klt/sta alongside the request. Each period keeps its own
  # scripts, metrics and logs, with hard links to the same checked inputs.
  mkdir "$SCRATCH/$name"
  cd "$SCRATCH/$name"
  ln -- "$SCRATCH/$TOP.def" "$SCRATCH/$TOP.spef" .
  cat >"$name.request.json" <<JSON
{"def": "$TOP.def",
 "spef": "$TOP.spef",
 "hdl_toplevel": "$TOP",
 "pdk": {"cell_library": "$CELL_LIB", "corners": [$corners]},
 "constraints": {"clock_port": "clk_i", "clock_period_ns": $p, "propagated_clock": true}}
JSON
  cp "$name.request.json" "$STAGE/"
  if ! "${KLT[@]}" sta "$request_dir/$name.request.json" --pdk asap7 --pdk-root "$R" --format json \
      >"$name.json" 2>"$name.err"; then
    head -c 3000 "$name.json" "$name.err" >&2
    die "klt sta failed ($name)" 1
  fi
  cmp "$STAGE/$name.request.json" "$name.request.json" || die "STA request changed ($name)" 1
  python3 -I "$REPO/flow/core/validate_sta.py" "$name.request.json" "$name.json" "$R"
  record_write "$STAGE/$name.json" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME" <"$name.json"
}
names=(ff-simple-fix.json tool-versions.txt)
pids=()
# A single multicorner response per period is the default. Large designs can
# instead run independent native corner reports concurrently on the same SPEF.
groups=(all)
[[ ${STA_SPLIT_CORNERS:-0} != 1 ]] || groups=(SS TT FF)
for p in "${PERIODS[@]}"; do
  for group in "${groups[@]}"; do
    name="sta-${p%.*}ns"
    corners='"SS", "TT", "FF"'
    if [[ $group != all ]]; then name+="-$group"; corners="\"$group\""; fi
    names+=("$name.json" "$name.request.json")
    run_request "$p" "$name" "$corners" &
    pids+=("$!")
  done
done
rc=0
for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
[[ $rc -eq 0 ]] || die "STA record incomplete" 1

# ---- record -------------------------------------------------------------------
V_OPENROAD="$(openroad_version)" || exit 1
{
  provenance_rows flow/core/sta.sh "$("${KLT[@]}" version 2>&1 | head -1)"
  echo "openroad:     $V_OPENROAD"
  echo "asap7_pdk_r1p7: $PIN_PDK"
  echo "command:      flow/core/sta.sh <asap7-checkout> <export-dir>"
  echo "split_corners: ${STA_SPLIT_CORNERS:-0}"
  echo "input_rev:    $INPUT_REV"
  echo "sta_script:   sha256:$(sha "$REPO/flow/core/sta.sh")"
  echo "export_record: $EXPORT_RECORD"
  for f in "$TOP.def" "$TOP.v" "$TOP.spef"; do echo "input_$f: sha256:$(sha "$SCRATCH/$f")"; done
  echo "parasitics:   OpenRCX (openroad extract_parasitics), one rule set for all corners"
  echo "rcx_rules:    $RCX_URL sha256:$RCX_SHA"
  echo "simple_ff_templates: delay_template_7x7 and power_template_7x7 renamed *_simple_ff before the merge"
  echo "simple_ff_fix: asap7sc7p5t_28@$FF_FIX_REV:$FF_FIX_PATH sha256:$FF_FIX_SHA"
  echo "tech_lef:     sha256:$(sha "$SCRATCH/$TECH_LEF")"
  echo "cell_lef:     sha256:$(sha "$SCRATCH/$CELL_LEF")"
  for f in "$R"/lib/7z/*.lib; do echo "liberty $(basename "$f"): sha256:$(sha "$f")"; done
  for c in SS TT FF; do echo "liberty_merged_$c: sha256:$(sha "$R/lib/${CELL_LIB}_$c.lib")"; done
} >"$STAGE/tool-versions.txt"
cp "$SCRATCH/ff-simple-fix.json" "$STAGE/"
# The dated sweep becomes visible in one rename. Copy only the expected
# members beside the destination, even if SCRATCH is on another filesystem.
mkdir -p -- "${OUT%/*}"
publish_tmp="$(mktemp -d -- "${OUT%/*}/.sta.XXXXXX")"
trap 'rm -rf -- "$publish_tmp"; [[ ${KEEP_SCRATCH:-0} == 1 ]] || rm -rf -- "$SCRATCH"' EXIT
# Keep the copies private (mktemp -d is 0700) while giving the published
# directory and its files their normal creation permissions and default ACL.
mkdir -- "$publish_tmp/sta"
for name in "${names[@]}"; do
  cat -- "$STAGE/$name" >"$publish_tmp/sta/$name"
done
record_leak_guard "$publish_tmp/sta"
rename_noreplace "$publish_tmp/sta" "$OUT"
echo "sta.sh: record -> ${OUT#"$REPO"/}" >&2
