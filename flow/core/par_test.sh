#!/usr/bin/env bash
# Self-test for flow/core/par.sh, the core place-and-route driver.
#
# Needs no PDK, no klt, no OpenROAD, no network and no netlist: it checks the
# driver's refusal contract (usage, non-checkout, a checkout at the wrong pin
# -- the gate that fires before anything is written), the request template's
# invariants (the decision 0004 floorplan values, the grid settings inherited
# from the verified smoke run of PR #234, the wrapper's netlist, clock port
# and the fixed seed, then the smoke flow's counter through the same shared
# template with its own netlist and clock port; for both, decision 0027's
# M1-M2 via-in-pin bounds, the clock buffer and the cell exclusions that
# cover the ten deviating masters and leave that buffer available), and the
# driver's verification and publication invariants in a
# scratch fixture repository with stubbed router/provenance tools (--check
# against HEAD:layout/cve2_top.gds even on a dirty working tree, the PDK
# overlay the router receives, response validation in both modes, the shared
# record-date gate (an occupied date refuses record mode and is never
# consulted by --check), staging +
# leak-guarding records before publishing
# outputs, their openroad row read through the shared version reader (a pull
# notice on stderr is never recorded; a failed or non-version ask publishes
# nothing), record publication that leaves nothing of the run behind when a
# copy fails partway or another writer holds a record pathname, and the
# --check --export bundle: routed DEF and routed Verilog published with a
# provenance manifest only on the byte-identical path, with every failure
# leaving the requested destination free for a retry).
#
# The request is rendered through the shared writer the driver calls
# (par_request, flow/lib.sh) with the values the driver passes, so a drifted
# setting fails here instead of in a 30-minute place-and-route run; the
# request the driver hands the router is compared with that render byte for
# byte.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and
# this script makes no claim about any design.
#
# usage: flow/core/par_test.sh
# Exit status: 0 every case passed; 1 a case failed.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$REPO/flow/core/test_result.sh"
# shellcheck source=flow/core/core_test_lib.sh
source "$REPO/flow/core/core_test_lib.sh"

W="$(mktemp -d "${TMPDIR:-/tmp}/asap7-partest.XXXXXX")"
cleanup() { rm -rf "$W"; }
trap cleanup EXIT

PAR="$REPO/flow/core/par.sh"

# ---- refusals (nothing written before the checkout gate) -------------------
expect_run "$W/usage.err" 2 "no argument and no ASAP7_DIR refuses (exit 2)" \
  env -u ASAP7_DIR bash "$PAR"

expect_refusal "$W/notgit.err" 2 "a directory that is not a git checkout refuses (exit 2)" \
  "non-checkout refusal names the git check" "not a git checkout" \
  env -u ASAP7_DIR bash "$PAR" "$W"

git init -q "$W/wrongpin"
git -C "$W/wrongpin" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
expect_refusal "$W/wrongpin.err" 2 "a checkout at the wrong pin refuses (exit 2)" \
  "wrong-pin refusal names the spec pin" "spec/pdk-bringup.md pins" \
  env -u ASAP7_DIR bash "$PAR" "$W/wrongpin"

# ---- the request template's invariants --------------------------------------
# Render the request through the shared writer both flow drivers call
# (par_request, flow/lib.sh) with the values each driver passes, and load it
# as JSON: the core's first, the smoke flow's counter after the assertions.
req="$W/par.req.rendered.json"
creq="$W/par.req.counter.json"
par_request_of() (  # toplevel clock-port -- the shared writer's request, on stdout
  source "$REPO/flow/lib.sh"
  par_request "$1" "$2" asap7sc7p5t_28_R
)
if par_request_of cve2_rv32imc_wrapper clk_i >"$req" \
   && python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$req" 2>/dev/null; then
  ok "request template renders to valid JSON"
else
  no "request template renders to valid JSON"
  test_summary flow/core/par_test.sh || exit 1
fi

JSON_DEFAULT="$req"

eq "floorplan utilisation is decision 0004's 60%" "60" "$(j 'd["floorplan"]["utilization_pct"]')"
eq "floorplan aspect ratio is decision 0004's 1.0" "1.0" "$(j 'd["floorplan"]["aspect_ratio"]')"
eq "floorplan site is asap7sc7p5t" "asap7sc7p5t" "$(j 'd["floorplan"]["site"]')"
eq "M4 x offset is the deck grid origin 0.012" "0.012" "$(j 'd["floorplan"]["tracks"][3]["x_offset_um"]')"
eq "M5 y offset is the deck grid origin 0.012" "0.012" "$(j 'd["floorplan"]["tracks"][4]["y_offset_um"]')"
eq "M6 x offset is the deck grid origin 0.016" "0.016" "$(j 'd["floorplan"]["tracks"][5]["x_offset_um"]')"
eq "M7 y offset is the deck grid origin 0.016" "0.016" "$(j 'd["floorplan"]["tracks"][6]["y_offset_um"]')"
eq "M5 strap width is 0.216 (wide-V4 bar applies)" "0.216" "$(j 'd["power"]["straps"][2]["width_um"]')"
eq "M5 strap pitch is a multiple of 0.048" "1.152" "$(j 'd["power"]["straps"][2]["pitch_um"]')"
eq "M6 strap pitch is a multiple of 0.064" "1.152" "$(j 'd["power"]["straps"][3]["pitch_um"]')"
eq "connects[0] snaps the M3/M4 via stubs on-grid" "['M3', 'M4']" "$(j 'd["power"]["connects"][0]["ongrid"]')"
eq "no power.preset (explicit straps kept on measured DRC, decision 0022)" "None" "$(j 'd["power"].get("preset")')"
eq "clock port is the wrapper's clk_i" "clk_i" "$(j 'd["constraints"]["clock_port"]')"
eq "hdl toplevel is the wrapper" "cve2_rv32imc_wrapper" "$(j 'd["hdl_toplevel"]')"
eq "netlist is derived from the top cell" "cve2_rv32imc_wrapper_synth.v" "$(j 'd["netlist"]')"
eq "cell library is the RVT overlay key" "asap7sc7p5t_28_R" "$(j 'd["pdk"]["cell_library"]')"
eq "seed is fixed at 1 (reproducibility claim)" "1" "$(j 'd["seed"]')"
eq "output_dbu_um is 0.00025 (deck measures at 0.25 nm)" "0.00025" "$(j 'd["output_dbu_um"]')"
eq "target stage is route" "route" "$(j 'd["target_stage"]')"
eq "tapcell master is named" "TAPCELL_ASAP7_75t_R" "$(j 'd["library"]["tapcell"]["master"]')"

# The smoke flow (flow/smoke/run.sh) sends the same template for the
# counter: only its top cell, netlist and clock port are its own.
if par_request_of counter clk >"$creq" \
   && python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$creq" 2>/dev/null; then
  ok "the counter request renders to valid JSON"
else
  no "the counter request renders to valid JSON"
fi
eq "counter hdl toplevel is the counter" "counter" "$(j 'd["hdl_toplevel"]' "$creq")"
eq "counter netlist is derived from the top cell" "counter_synth.v" "$(j 'd["netlist"]' "$creq")"
eq "counter clock port is the counter's clk" "clk" "$(j 'd["constraints"]["clock_port"]' "$creq")"
eq "counter cell library is the same RVT overlay key" "asap7sc7p5t_28_R" "$(j 'd["pdk"]["cell_library"]' "$creq")"

# Pin access, clock buffer and cell exclusions (decision 0027), on both
# rendered requests. The ten masters are the pinned klt's
# asap7_rules.SHIPPED_CELL_DEVIATIONS with the RVT suffix. They are spelled
# out here, not read from the template, so a name dropped from the request
# fails. Patterns are matched as klt matches them (case-sensitive fnmatch), so
# a glob that swallows the clock buffer fails too: klt rejects such a request
# only once the router is asked, and this test needs no klt.
DEVIATING="AO33x2 BUFx2 BUFx4 BUFx4f CKINVDCx9p33 ICGx2p67DC ICGx4DC ICGx5p33DC ICGx6p67DC OAI22xp33"
cat >"$W/exclusions.py" <<'PY'
"""usage: exclusions.py <request.json> <question> <base-name>...

Answers one question about library.dont_use and library.cts_buffer, on stdout:
  uncovered     the full names among the given masters that no pattern matches
  buffer-hits   the patterns that match the clock buffer
  buffer-class  "deviating" when the clock buffer is one of the masters, "rvt"
                when it is another RVT cell, else "other"
  listed        the patterns, sorted
"""
import json
import sys
from fnmatch import fnmatchcase

SUFFIX = "_ASAP7_75t_R"
request, question, *bases = sys.argv[1:]
with open(request, encoding="utf-8") as f:
    library = json.load(f)["library"]
patterns = library.get("dont_use", [])
buffer = library.get("cts_buffer", "")
masters = [base + SUFFIX for base in bases]
if question == "uncovered":
    out = [m for m in masters if not any(fnmatchcase(m, p) for p in patterns)]
elif question == "buffer-hits":
    out = [p for p in patterns if fnmatchcase(buffer, p)]
elif question == "buffer-class":
    out = ["deviating" if buffer in masters else "rvt" if buffer.endswith(SUFFIX) else "other"]
elif question == "listed":
    out = sorted(patterns)
else:
    sys.exit(f"unknown question {question!r}")
print(" ".join(out))
PY
excl() {  # request question -- one answer from exclusions.py about the ten masters
  # shellcheck disable=SC2086  # DEVIATING is a word list by design
  python3 -I "$W/exclusions.py" "$1" "$2" $DEVIATING
}
TEN_FULL="$(for m in $DEVIATING; do printf '%s_ASAP7_75t_R\n' "$m"; done | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
insertion_controls() {  # who request
  local who="$1" f="$2"
  eq "$who: via-in-pin is bounded M1 to M2, with no other pin-access key" \
    "{'via_in_pin_bottom_layer': 'M1', 'via_in_pin_top_layer': 'M2'}" "$(j 'd.get("route_pin_access")' "$f")"
  eq "$who: the clock buffer is BUFx5" "BUFx5_ASAP7_75t_R" "$(j 'd["library"].get("cts_buffer")' "$f")"
  eq "$who: the clock buffer is an RVT cell outside the ten masters" "rvt" "$(excl "$f" buffer-class)"
  eq "$who: dont_use leaves none of the ten masters uncovered" "" "$(excl "$f" uncovered)"
  eq "$who: no exclusion covers the clock buffer" "" "$(excl "$f" buffer-hits)"
  eq "$who: dont_use lists the ten full names and nothing else" "$TEN_FULL" "$(excl "$f" listed)"
}
insertion_controls "wrapper" "$req"
insertion_controls "counter" "$creq"
eq "wrapper and counter send the same library and pin-access settings" \
  "$(j '(d["library"], d["route_pin_access"])' "$req")" "$(j '(d["library"], d["route_pin_access"])' "$creq")"

# ---- verification & publication invariants (PDK-free fixture repo) ----------
BIN="$W/bin"
write_tool_stubs --extract-ss
# As a containerised openroad on a cold image cache does, the stub reports
# its image pull on stderr ahead of the version on stdout, and ends the
# version line with a blank. The version, and the exit status, are a test's
# to set.
cat >"$BIN/openroad" <<'STUB'
#!/usr/bin/env bash
echo "Unable to find image locally" >&2
echo "${STUB_OPENROAD_VERSION:-26Q3-1510-g6cb3f2b704 }"
exit "${STUB_OPENROAD_RC:-0}"
STUB
cat >"$BIN/stub-klt" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == artifact ]]; then exec "$(dirname "$0")/stub-artifact" "$@"; fi
if [[ "${1:-}" == "version" ]]; then
  echo "${STUB_KLT_VERSION:-klt 0.10.18}"
  exit 0
fi
if [[ "${1:-}" == "place-and-route" ]]; then
  mkdir -p .klt/place-and-route
  sha256sum cve2_rv32imc_wrapper_synth.v | cut -d' ' -f1 >"${STUB_NETLIST_SEEN:-/dev/null}"
  [[ -z "${STUB_REQ_SEEN:-}" ]] || cp "$2" "$STUB_REQ_SEEN"
  [[ -z "${STUB_EDIT_SRC:-}" ]] || printf 'edited-during-route\n' >"$STUB_EDIT_SRC"
  [[ -z "${STUB_MKDIR_AT:-}" ]] || mkdir -p "$STUB_MKDIR_AT"
  if [[ -n "${STUB_SQUAT_FILE:-}" ]]; then
    mkdir -p -- "$(dirname -- "$STUB_SQUAT_FILE")"
    printf '%s' "${STUB_SQUAT_CONTENT:-}" >"$STUB_SQUAT_FILE"
  fi
  printf '%s' "${STUB_GDS_CONTENT:-committed-gds-v1}" > .klt/place-and-route/cve2_rv32imc_wrapper.gds
  # The routed Verilog carries different bytes from the synthesis input, so a
  # test can tell an exported routed netlist from an exported input netlist.
  [[ -n "${STUB_OMIT_DEF:-}" ]] || printf 'VERSION 5.8 ;\nEND DESIGN\n' > .klt/place-and-route/cve2_rv32imc_wrapper.def
  [[ -n "${STUB_OMIT_V:-}" ]] || printf 'module cve2_rv32imc_wrapper(input clk_i);\n  wire stub_routed_w;\nendmodule\n' > .klt/place-and-route/cve2_rv32imc_wrapper.v
  [[ -z "${STUB_ODB_CONTENT:-}" ]] || printf '%s' "${STUB_ODB_CONTENT}" > .klt/place-and-route/cve2_rv32imc_wrapper.odb
  printf '%s\n' "${STUB_RESPONSE_JSON:-}"
  exit "${STUB_KLT_RC:-0}"
fi
exit 2
STUB
chmod +x "$BIN/openroad" "$BIN/stub-klt"

# Minimal pinned ASAP7 checkout + submodules matching the fixture spec.
FA="$W/asap7"
mkdir -p "$FA/asap7sc7p5t_28/LIB/NLDM" \
         "$FA/asap7sc7p5t_28/LEF" \
         "$FA/asap7sc7p5t_28/GDS" \
         "$FA/asap7sc7p5t_28/techlef_misc" \
         "$FA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10"
for g in AO INVBUF OA SEQ SIMPLE; do
  printf 'stub7z' >"$FA/asap7sc7p5t_28/LIB/NLDM/asap7sc7p5t_${g}_RVT_SS_nldm_stub.lib.7z"
done
printf 'VERSION 5.8 ;\n' >"$FA/asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef"
printf 'stubcellgds' >"$FA/asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds"
printf 'tech LEF fixture\n' >"$FA/asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef"
printf '# layermap\n' >"$FA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap"

init_asap7_fixture

FX="$W/repo"
mkdir -p "$FX/flow/core/records/2026-11-20" "$FX/spec" "$FX/layout"
cp "$REPO/flow/lib.sh" "$REPO/flow/record_lib.py" "$REPO/flow/merge_lib.py" "$FX/flow/"
cp "$PAR" "$REPO/flow/core/record_publish.sh" "$REPO/flow/core/committed_gds.sh" "$REPO/flow/core/artifacts.py" "$FX/flow/core/"
chmod +x "$FX/flow/core/par.sh"
cat >"$FX/spec/pdk-bringup.md" <<EOF
| Upstream repo | $SHA_UP |
| Cell library | $SHA_CELLS |
| PDK (DRM | $SHA_PDK |
EOF
cat >"$FX/spec/core.md" <<'EOF'
- `klt`: release `klayout-tools==0.10.18` is the pinned release for DRC, LVS and the smoke flow.
EOF
printf 'module cve2_rv32imc_wrapper(input clk_i);\nendmodule\n' \
  >"$FX/flow/core/records/2026-11-20/netlist.v"

git init -q "$FX"
fx_commit "fixture without committed layout"

VALID_RESP='{"status":"ok","stage_reached":"route","power":{"pdn":true,"tapcell_master":"TAPCELL_ASAP7_75t_R"}}'

run_par() {  # extra par.sh args: runs $FX/flow/core/par.sh "$FA" with stubbed tools
  PATH="$BIN:$PATH" KLT_CMD="$BIN/stub-klt" env -u ASAP7_DIR bash "$FX/flow/core/par.sh" "$FA" "$@"
}

# 1. --check refuses (exit 2) when HEAD has no committed layout, even if an
# untracked layout/cve2_top.gds exists in the working tree.
printf 'untracked-only' >"$FX/layout/cve2_top.gds"
expect_refusal "$W/uncommitted.err" 2 \
  "--check with only an untracked layout/cve2_top.gds refuses (exit 2)" \
  "--check refusal names HEAD:layout/cve2_top.gds" "HEAD:layout/cve2_top.gds" \
  STUB_GDS_CONTENT="untracked-only" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check

# Commit the baseline layout at HEAD.
printf 'committed-gds-v1' >"$FX/layout/cve2_top.gds"
fx_commit "commit baseline layout" layout/cve2_top.gds

# 2. Clean baseline: --check passes when regenerated GDS matches HEAD and response is valid.
rm -f "$W/seen.req.json"
expect_run "$W/cleancheck.err" 0 "--check exits 0 when GDS matches HEAD and response is valid" \
  STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" STUB_REQ_SEEN="$W/seen.req.json" \
  run_par --check
ok_if "the driver hands the router the request the shared writer renders, byte for byte" cmp -s "$W/seen.req.json" "$req"

# 3. Dirty-baseline regression: router emits different GDS; running record mode
# overwrites working-tree layout/cve2_top.gds, and a subsequent --check must
# still exit 1 against HEAD:layout/cve2_top.gds instead of self-comparing.
expect_run "$W/diff1.err" 1 "--check on clean tree exits 1 when router emits different GDS" \
  STUB_GDS_CONTENT="router-gds-v2" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check

# The run keeps its scratch directory, under a TMPDIR of its own, so 3a can
# read the PDK overlay as the router received it.
STAGE_TMP="$W/stage-tmp"; mkdir -p "$STAGE_TMP"
expect_run "$W/recok.err" 0 "valid record run exits 0" \
  RECORD_DATE=2026-11-22 KEEP_SCRATCH=1 TMPDIR="$STAGE_TMP" \
  STUB_GDS_CONTENT="router-gds-v2" STUB_RESPONSE_JSON="$VALID_RESP" run_par
eq "valid record run updates working-tree layout/cve2_top.gds" "router-gds-v2" "$(cat "$FX/layout/cve2_top.gds")"
if [[ -f "$FX/flow/core/records/2026-11-22/par.json" && -f "$FX/flow/core/records/2026-11-22/tool-versions.txt" ]]; then
  ok "valid record run writes par.json and tool-versions.txt"
else
  no "valid record run writes par.json and tool-versions.txt"
fi
# The openroad row is the shared reader's (openroad_version, flow/lib.sh), the
# way the smoke driver records it: the stdout version alone, with neither the
# image-pull notice the stub puts on stderr nor the version line's blank.
eq "the openroad row is the stdout version alone: no pull notice, no trailing blank" \
  "openroad:     26Q3-1510-g6cb3f2b704" \
  "$(grep '^openroad:' "$FX/flow/core/records/2026-11-22/tool-versions.txt")"

# 3a. The PDK overlay the driver routes on (issue #301) is the one physical
# staging both flow drivers share (stage_physical_overlay, flow/lib.sh): the
# four physical inputs are regular files holding the checkout's bytes --
# copied, not linked, because OpenROAD rejects a symlinked LEF (ORD-0001) --
# and the manifest build_liberty_overlay wrote for SS carries that Liberty
# entry beside the KLayout asset the layer map is registered under. The
# tool-versions.txt provenance rows still identify and hash the staged
# sources, through the names the stager sets.
overlay_manifest_ok() {  # <overlay-root>/klt-pdk.json: the SS Liberty entry beside the KLayout asset
  python3 -I - "$1" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1]))
assert d["liberty"] == {"asap7sc7p5t_28_R": {"SS": "lib/asap7sc7p5t_28_R_SS.lib"}}, d["liberty"]
assert d["assets"] == {"libs_ref": "libs", "klayout": "klayout"}, d["assets"]
lib = os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), d["liberty"]["asap7sc7p5t_28_R"]["SS"])
assert os.path.isfile(lib) and os.path.getsize(lib) > 0, lib
PY
}
overlays=("$STAGE_TMP"/asap7-corepar.*/pdk)
OV="${overlays[0]-}"
[[ -d "$OV" ]] || OV=""
ok_if "the kept scratch directory holds the PDK overlay root" test -n "$OV"
for pair in \
    "asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef=libs/asap7sc7p5t_28_R/lef/asap7sc7p5t_28_R.lef" \
    "asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds=libs/asap7sc7p5t_28_R/gds/asap7sc7p5t_28_R.gds" \
    "asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef=libs/asap7sc7p5t_28_R/techlef/asap7sc7p5t_28_R__nom.tlef" \
    "asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap=klayout/tech/asap7.map"; do
  dst="${pair#*=}"
  if [[ -n "$OV" && -f "$OV/$dst" && ! -L "$OV/$dst" ]] && cmp -s "$FA/${pair%%=*}" "$OV/$dst"; then
    ok "the overlay's $dst is a regular file with the checkout's bytes"
  else
    no "the overlay's $dst is a regular file with the checkout's bytes"
  fi
done
if [[ -n "$OV" && -z "$(find "$OV" -type l | head -1)" ]]; then
  ok "the overlay holds no symlink (OpenROAD rejects a symlinked LEF, ORD-0001)"
else
  no "the overlay holds no symlink (OpenROAD rejects a symlinked LEF, ORD-0001)"
fi
ok_if "the overlay's manifest carries the SS Liberty entry beside the KLayout asset" \
  overlay_manifest_ok "$OV/klt-pdk.json"
TV="$FX/flow/core/records/2026-11-22/tool-versions.txt"
eq "tool-versions.txt hashes the staged tech LEF's source" \
  "tech_lef_source:  sha256:$(sha256sum "$FA/asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef" | cut -d' ' -f1)" \
  "$(grep '^tech_lef_source:' "$TV")"
eq "tool-versions.txt identifies and hashes the staged layer map's source" \
  "layer_map:    sha256:$(sha256sum "$FA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap" | cut -d' ' -f1)  (asap7_pdk_r1p7 cdslib/asap7_TechLib_10/asap7_fromAPR.layermap)" \
  "$(grep '^layer_map:' "$TV")"
eq "tool-versions.txt hashes the staged cell LEF's source" \
  "cell_lef:     sha256:$(sha256sum "$FA/asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef" | cut -d' ' -f1)" \
  "$(grep '^cell_lef:' "$TV")"
eq "tool-versions.txt hashes the staged cell GDS's source" \
  "cell_gds:     sha256:$(sha256sum "$FA/asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds" | cut -d' ' -f1)" \
  "$(grep '^cell_gds:' "$TV")"

expect_run "$W/dirtycheck.err" 1 "--check after record overwrite still exits 1 against HEAD:layout/cve2_top.gds" \
  STUB_GDS_CONTENT="router-gds-v2" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check

expect_run "$W/dirtyheadmatch.err" 0 "--check with dirty working tree exits 0 when router matches HEAD" \
  STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check
eq "--check leaves dirty working-tree layout untouched" "router-gds-v2" "$(cat "$FX/layout/cve2_top.gds")"

# 3b. The record date is the shared date gate's (flow/core/record_publish.sh,
# as drc.sh and lvs.sh use it): a second record run for the now-occupied
# fixture date refuses with exit 2 and the diagnostic alone -- no status
# appended, unlike DRC and LVS -- and --check, which writes no record, neither
# selects a date nor is refused for one: it passes against the matching
# committed GDS under the same occupied RECORD_DATE, and never calls `date`
# when RECORD_DATE is unset. The whole line is compared, so an appended status
# fails here.
expect_run "$W/occupied.err" 2 "a second record run for an occupied date refuses (exit 2)" \
  RECORD_DATE=2026-11-22 STUB_GDS_CONTENT="second-run-gds" "STUB_RESPONSE_JSON=$VALID_RESP" \
  run_par
ok_if "the occupied-date refusal is the whole diagnostic line, no status appended" \
  grep -Fx -- "par.sh: records already exist in flow/core/records/2026-11-22; set RECORD_DATE to a new label (records are append-only evidence)" \
  "$W/occupied.err"
eq "the refused second run leaves the layout it found" "router-gds-v2" "$(cat "$FX/layout/cve2_top.gds")"
eq "the refused second run leaves the date's records as they were" "par.json tool-versions.txt" \
  "$(dir_entries "$FX/flow/core/records/2026-11-22")"
expect_run "$W/occupiedcheck.err" 0 "--check under an occupied RECORD_DATE exits 0 when the GDS matches HEAD" \
  RECORD_DATE=2026-11-22 STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check
REAL_DATE="$(command -v date)"
cat >"$BIN/date" <<'STUB'
#!/usr/bin/env bash
: >"$STUB_DATE_CALLED"
exec "$REAL_DATE" "$@"
STUB
chmod +x "$BIN/date"
rc=0
REAL_DATE="$REAL_DATE" STUB_DATE_CALLED="$W/date-called" STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" \
  PATH="$BIN:$PATH" KLT_CMD="$BIN/stub-klt" env -u ASAP7_DIR -u RECORD_DATE bash "$FX/flow/core/par.sh" "$FA" --check >"$W/checknodate.err" 2>&1 || rc=$?
rm "$BIN/date"
eq "--check with no RECORD_DATE set exits 0" 0 "$rc"
ok_if "--check selects no record date (never calls date)" test ! -e "$W/date-called"

# Restore clean working-tree layout for the rejected-run suite.
git -C "$FX" checkout -q -- layout/cve2_top.gds

# 4-7. A rejected run fails in both modes and publishes nothing. Record mode
# (expect_rejected_record) exits 1, leaves layout/cve2_top.gds as it found it
# and creates no flow/core/records/<date>; <subject> names the last two
# assertions. The same stimulus must also fail --check against a GDS matching
# HEAD (expect_rejected_check). An optional <stderr-label> <stderr-pattern>
# adds a grep of the run's log between the exit and the layout assertions; it
# is told apart from the VAR=value environment by the missing `=`, as env does.
expect_rejected_record() {  # <date> <log> <subject> <exit-label> [<stderr-label> <stderr-pattern>] [VAR=value...]
  local rec_date="$1" log="$2" subject="$3" exit_label="$4" stderr_label="" stderr_pattern=""
  shift 4
  if [[ $# -gt 0 && "${1:-}" != *=* ]]; then stderr_label="$1"; stderr_pattern="$2"; shift 2; fi
  expect_refusal "$log" 1 "$exit_label" "$stderr_label" "$stderr_pattern" RECORD_DATE="$rec_date" "$@" run_par
  eq "$subject leaves layout/cve2_top.gds untouched" "committed-gds-v1" "$(cat "$FX/layout/cve2_top.gds")"
  ok_if "$subject creates no record directory" test ! -e "$FX/flow/core/records/$rec_date"
}
expect_rejected_check() {  # <log> <label> <response>: --check against a GDS matching HEAD exits 1
  expect_run "$1" 1 "$2" STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$3" run_par --check
}

# 4. Rejected runs: power.pdn=false fails in BOTH modes and publishes nothing.
BAD_PDN='{"status":"ok","stage_reached":"route","power":{"pdn":false,"tapcell_master":"TAPCELL_ASAP7_75t_R"}}'
expect_rejected_record 2026-11-23 "$W/badpdn_rec.err" "rejected power.pdn run" \
  "record mode exits 1 when power.pdn is false" STUB_GDS_CONTENT=bad-pdn-gds "STUB_RESPONSE_JSON=$BAD_PDN"
expect_rejected_check "$W/badpdn_chk.err" \
  "--check mode also exits 1 when power.pdn is false (even with matching GDS)" "$BAD_PDN"

# 5. Rejected runs: missing tapcell_master and incomplete stage_reached fail in both modes.
BAD_TAP='{"status":"ok","stage_reached":"route","power":{"pdn":true,"tapcell_master":null}}'
expect_rejected_record 2026-11-24 "$W/badtap_rec.err" "rejected tapcell run" \
  "record mode exits 1 when power.tapcell_master is null" STUB_GDS_CONTENT=bad-tap-gds "STUB_RESPONSE_JSON=$BAD_TAP"
expect_rejected_check "$W/badtap_chk.err" "--check mode also exits 1 when power.tapcell_master is null" "$BAD_TAP"
BAD_STAGE='{"status":"ok","stage_reached":"cts","power":{"pdn":true,"tapcell_master":"TAPCELL_ASAP7_75t_R"}}'
expect_rejected_check "$W/badstage_chk.err" "--check mode exits 1 when stage_reached is not route" "$BAD_STAGE"

# 6. Rejected runs: a host-path leak in the staged record/tool-versions fails
# before layout/cve2_top.gds is replaced or flow/core/records/<date> is created.
# The leak rides the klt row: the openroad row is the shared reader's (6a),
# which refuses a host path as not a version before a staged record exists.
expect_rejected_record 2026-11-25 "$W/leak_tv.err" "leaked tool-versions.txt" \
  "record mode exits 1 when staged tool-versions.txt leaks a host path" \
  "leaked tool-versions.txt dies in record_leak_guard" "leaks an absolute host path" \
  STUB_GDS_CONTENT=leaked-run-gds "STUB_RESPONSE_JSON=$VALID_RESP" \
  "STUB_KLT_VERSION=/Users/ops/bin/klt 0.10.18"

LEAK_RESP='{"status":"ok","stage_reached":"route","leaked":"/Users/ops/secret","power":{"pdn":true,"tapcell_master":"TAPCELL_ASAP7_75t_R"}}'
expect_rejected_record 2026-11-26 "$W/leak_json.err" "leaked par.json" \
  "record mode exits 1 when staged par.json leaks a host path" \
  STUB_GDS_CONTENT=leaked-json-gds "STUB_RESPONSE_JSON=$LEAK_RESP"

# 6a. The openroad row comes through the shared reader (openroad_version,
# flow/lib.sh), as the smoke driver's does. Only a version-shaped stdout
# reaches a record (case 3): the pull notice on stdout, a host path beside a
# version, and a failed `openroad -version` each stop record mode with the
# reader's diagnostic before anything is published.
expect_rejected_record 2026-12-04 "$W/openroad_noise.err" "pull notice on openroad's stdout" \
  "record mode exits 1 when openroad -version prints its pull notice instead of a version" \
  "a non-version stdout is refused by the shared reader" "openroad -version did not print a version" \
  STUB_GDS_CONTENT=openroad-noise-gds "STUB_RESPONSE_JSON=$VALID_RESP" \
  "STUB_OPENROAD_VERSION=Unable to find image locally"
expect_rejected_record 2026-12-05 "$W/openroad_leak.err" "host path on openroad's stdout" \
  "record mode exits 1 when openroad -version prints a host path beside the version" \
  "a host path instead of a version is refused by the shared reader" "openroad -version did not print a version" \
  STUB_GDS_CONTENT=openroad-leak-gds "STUB_RESPONSE_JSON=$VALID_RESP" \
  "STUB_OPENROAD_VERSION=/Users/ops/bin/openroad 26Q3"
expect_rejected_record 2026-12-06 "$W/openroad_rc.err" "failed openroad -version" \
  "record mode exits 1 when openroad -version fails" \
  "a failed version ask is refused by the shared reader" "openroad -version failed" \
  STUB_GDS_CONTENT=openroad-rc-gds "STUB_RESPONSE_JSON=$VALID_RESP" \
  STUB_OPENROAD_RC=1

# 7. Response must confirm success: each omitted key fails in BOTH modes.
for omit in status stage_reached; do
  RESP="$(python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); d.pop(sys.argv[2]); print(json.dumps(d))' "$VALID_RESP" "$omit")"
  expect_rejected_record 2026-11-27 "$W/omit_$omit.rec.err" "omitted $omit" \
    "record mode exits 1 when response omits $omit" \
    STUB_GDS_CONTENT="omit-$omit-gds" "STUB_RESPONSE_JSON=$RESP"
  expect_rejected_check "$W/omit_$omit.chk.err" "--check exits 1 when response omits $omit" "$RESP"
done

# 8. The routed input is the committed netlist: a newer untracked netlist and an
# edit made while the router runs change neither the input nor the records.
mkdir -p "$FX/flow/core/records/2026-11-30"
printf 'module untracked_newer;\nendmodule\n' >"$FX/flow/core/records/2026-11-30/netlist.v"
COMMITTED_NL_SHA="$(git -C "$FX" show HEAD:flow/core/records/2026-11-20/netlist.v | sha256sum | cut -d' ' -f1)"
expect_run "$W/input.err" 0 "record run with untracked newer netlist and mid-route edit exits 0" \
  RECORD_DATE=2026-11-28 STUB_GDS_CONTENT="router-gds-v3" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen.sha" STUB_EDIT_SRC="$FX/flow/core/records/2026-11-20/netlist.v" run_par
eq "router receives the committed netlist, not the untracked/edited one" "$COMMITTED_NL_SHA" "$(cat "$W/seen.sha" 2>/dev/null)"
if grep -q "$COMMITTED_NL_SHA" "$FX/flow/core/records/2026-11-28/par.json" \
   && grep -q "$COMMITTED_NL_SHA" "$FX/flow/core/records/2026-11-28/tool-versions.txt" \
   && grep -q 'flow/core/records/2026-11-20/netlist.v' "$FX/flow/core/records/2026-11-28/par.json"; then
  ok "par.json and tool-versions.txt record the hash and path of the routed input"
else
  no "par.json and tool-versions.txt record the hash and path of the routed input"
fi
git -C "$FX" checkout -q -- layout/cve2_top.gds flow/core/records/2026-11-20/netlist.v
rm -rf "$FX/flow/core/records/2026-11-30" "$FX/flow/core/records/2026-11-28"

# 9. Publication faults: flow/core/record_publish_contract.sh drives this
# driver's real entry point through a record copy that fails partway and a
# record pathname another writer holds (issue #286), each followed by a
# same-date retry. Here every failed run must also leave the layout it found
# byte-identical with no temporary layout beside it, and every retry must
# publish the new layout.
contract_run() {  # <date> <log>: the fixture par.sh, the stub router emitting a new layout for <date>
  cp "$FX/layout/cve2_top.gds" "$W/prev.gds"
  RECORD_DATE="$1" STUB_GDS_CONTENT="retry-$1-gds" STUB_RESPONSE_JSON="$VALID_RESP" \
    run_par >"$2" 2>&1
  local rc_run=$?
  [[ $rc_run -ne 0 ]] || eq "a retry publishes the new layout ($1)" "retry-$1-gds" "$(cat "$FX/layout/cve2_top.gds")"
  return "$rc_run"
}
layout_preserved() {  # <label>: the layout before the run is byte-identical, and no temporary layout remains
  if cmp -s "$W/prev.gds" "$FX/layout/cve2_top.gds"; then
    ok "$1: the previous layout is byte-identical"
  else
    no "$1: the previous layout is byte-identical"
  fi
  if compgen -G "$FX/layout/*.tmp.*" >/dev/null; then
    no "$1: no temporary layout remains"
  else
    ok "$1: no temporary layout remains"
  fi
}
# shellcheck source=flow/core/record_publish_contract.sh
source "$REPO/flow/core/record_publish_contract.sh"
record_publish_contract contract_run par.json "$FX/flow/core/records" layout_preserved

# 10. --check input pin (issue #266): the byte-compare validates the newest
# committed par.json's regeneration claim, so --check must first refuse unless
# the netlist selected at HEAD is the one that record pins in
# core_flow.input_netlist -- otherwise a newer committed netlist (a
# re-synthesis, #122) would be routed while the evidence pins the older one,
# and the compare would report an unexplained GDS difference instead of the
# moved input. Record mode is untouched: it is how a moved input is re-pinned.
# No par.json is committed yet (the 2026-11-22 one from case 3 is
# working-tree only, invisible to Git reads), so the first case is the
# first-run edge: no pin to compare against, the byte-compare decides,
# behaviour unchanged.
NL_SHA="$(git -C "$FX" show HEAD:flow/core/records/2026-11-20/netlist.v | sha256sum | cut -d' ' -f1)"
rm -f "$W/seen10a.sha"
expect_run "$W/pin_none.err" 0 "--check with no committed par.json keeps first-run behaviour (exit 0)" \
  STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen10a.sha" run_par --check
eq "no-par.json --check still routes the selected netlist" "$NL_SHA" "$(cat "$W/seen10a.sha" 2>/dev/null)"

# Two committed records: the older pins a stale input, the newest pins the
# netlist HEAD selects. --check must compare against the newest, not the
# older, and pass.
mkdir -p "$FX/flow/core/records/2026-11-21"
printf '{"core_flow":{"input_netlist":{"path":"flow/core/records/2026-11-03/netlist.v","sha256":"%064d"}}}\n' 0 \
  >"$FX/flow/core/records/2026-11-21/par.json"
printf '{"core_flow":{"input_netlist":{"path":"flow/core/records/2026-11-20/netlist.v","sha256":"%s"}}}\n' "$NL_SHA" \
  >"$FX/flow/core/records/2026-11-22/par.json"
fx_commit "commit two par records" flow/core/records/2026-11-21/par.json flow/core/records/2026-11-22/par.json
rm -f "$W/seen10b.sha"
expect_run "$W/pin_match.err" 0 "--check exits 0 when the newest par.json pins the selected netlist" \
  STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen10b.sha" run_par --check
eq "pin-match --check routes the selected netlist" "$NL_SHA" "$(cat "$W/seen10b.sha" 2>/dev/null)"

# A newer committed netlist moves the selection off the pinned input: --check
# refuses (exit 1) naming both path+hash pairs, before any routing.
mkdir -p "$FX/flow/core/records/2026-11-24"
printf 'module cve2_rv32imc_wrapper_resynth(input clk_i);\nendmodule\n' \
  >"$FX/flow/core/records/2026-11-24/netlist.v"
NEW_NL_SHA="$(sha256sum "$FX/flow/core/records/2026-11-24/netlist.v" | cut -d' ' -f1)"
fx_commit "commit newer netlist" flow/core/records/2026-11-24/netlist.v
rm -f "$W/seen10c.sha"
expect_run "$W/pin_mismatch.err" 1 "--check exits 1 when the selected netlist is not the pinned input" \
  STUB_GDS_CONTENT="committed-gds-v1" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen10c.sha" run_par --check
ok_if "pin mismatch refuses before routing" test ! -e "$W/seen10c.sha"
for want in "flow/core/records/2026-11-24/netlist.v" "$NEW_NL_SHA" \
            "flow/core/records/2026-11-22/par.json" \
            "flow/core/records/2026-11-20/netlist.v" "$NL_SHA"; do
  if grep -qF "$want" "$W/pin_mismatch.err"; then
    ok "mismatch message names $want"
  else
    no "mismatch message names $want"
  fi
done

# Record mode is how a moved input is re-pinned: it routes the newest netlist
# and writes the record pinning it; committing that record restores --check.
rm -f "$W/seen10d.sha"
expect_run "$W/pin_rec.err" 0 "record mode is not gated by the pin (exit 0)" \
  RECORD_DATE=2026-12-01 STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen10d.sha" run_par
eq "record mode routes the newest netlist" "$NEW_NL_SHA" "$(cat "$W/seen10d.sha" 2>/dev/null)"
if grep -q "$NEW_NL_SHA" "$FX/flow/core/records/2026-12-01/par.json" \
   && grep -q 'flow/core/records/2026-11-24/netlist.v' "$FX/flow/core/records/2026-12-01/par.json"; then
  ok "the refreshed par.json pins the new input"
else
  no "the refreshed par.json pins the new input"
fi
fx_commit "commit refreshed record and layout" flow/core/records/2026-12-01 layout/cve2_top.gds
expect_run "$W/pin_rematch.err" 0 "--check exits 0 again once the newest par.json re-pins the input" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check

# Replay decodes the Git blob as JSON bytes. With the same matching digest,
# a UTF-8 BOM is valid and a raw 0xff in the quoted path is a decode error.
PIN_RECORD=flow/core/records/2026-12-02/par.json
mkdir -p "$FX/${PIN_RECORD%/*}"
{ printf '\xef\xbb\xbf'; cat "$FX/flow/core/records/2026-12-01/par.json"; } >"$FX/$PIN_RECORD"
fx_commit "commit routing record with UTF-8 BOM" "$PIN_RECORD"
expect_run "$W/pin_bom.err" 0 "--check accepts a UTF-8 BOM on the routing record" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen-bom.sha" run_par --check
eq "BOM-prefixed record routes the selected netlist" "$NEW_NL_SHA" "$(cat "$W/seen-bom.sha" 2>/dev/null)"

printf '{"core_flow":{"input_netlist":{"path":"bad\xff/netlist.v","sha256":"%s"}}}\n' "$NEW_NL_SHA" >"$FX/$PIN_RECORD"
fx_commit "commit routing record with an invalid UTF-8 byte" "$PIN_RECORD"
expect_refusal -F "$W/pin_encoding.err" 1 "--check rejects invalid UTF-8 in the netlist path" \
  "the decoder reports the invalid byte" "cannot read core_flow.input_netlist from $PIN_RECORD: 'utf-8' codec can't decode byte 0xff" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen-invalid.sha" run_par --check
ok_if "invalid UTF-8 refuses before routing" test ! -e "$W/seen-invalid.sha"

# A committed par.json without core_flow.input_netlist is a broken record:
# --check fails closed instead of silently skipping the pin comparison.
printf '{"core_flow":{}}\n' >"$FX/$PIN_RECORD"
fx_commit "commit broken par record" "$PIN_RECORD"
expect_refusal "$W/pin_broken.err" 1 \
  "--check fails closed on a par.json without core_flow.input_netlist" \
  "the driver summarizes the broken record" "--check cannot read the input pin: $PIN_RECORD" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen10e.sha" run_par --check
ok_if "the decoder reports the missing key" grep -Fxq "cannot read core_flow.input_netlist from $PIN_RECORD: 'input_netlist'" "$W/pin_broken.err"
ok_if "the broken-record refusal comes before any routing" test ! -e "$W/seen10e.sha"

# 11. --export (issue #283): --check --export <dir> publishes the routed DEF,
# the matching routed Verilog and a provenance manifest as one directory, only
# on the byte-identical comparison path; every failure leaves the requested
# destination free for a retry. --check must first be passable again: the
# newest committed par.json is currently the broken 2026-12-02 record, so
# commit a good one pinning the netlist HEAD selects.
mkdir -p "$FX/flow/core/records/2026-12-03"
printf '{"core_flow":{"input_netlist":{"path":"flow/core/records/2026-11-24/netlist.v","sha256":"%s"}}}\n' "$NEW_NL_SHA" \
  >"$FX/flow/core/records/2026-12-03/par.json"
fx_commit "commit good pin record" flow/core/records/2026-12-03/par.json
FX_HEAD="$(git -C "$FX" rev-parse HEAD)"

bundle_consistent() {  # <dir>: every artifacts row matches the bytes on disk, and vice versa
  python3 -I - "$1" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]
m = json.load(open(os.path.join(d, "manifest.json"), encoding="utf-8"))
listed = set()
for a in m["artifacts"]:
    p = os.path.join(d, a["filename"])
    assert os.path.isfile(p), "manifest lists a missing file: " + a["filename"]
    assert hashlib.sha256(open(p, "rb").read()).hexdigest() == a["sha256"], "digest mismatch for " + a["filename"]
    listed.add(a["filename"])
on_disk = set(os.listdir(d)) - {"manifest.json"}
assert listed == on_disk, "manifest and directory disagree: %r vs %r" % (sorted(listed), sorted(on_disk))
PY
}

# Refusals: --export without --check, without a value, and onto an existing
# destination are all exit 2; the existing-destination one fires before routing.
expect_refusal "$W/exp_nocheck.err" 2 "--export without --check refuses (exit 2)" \
  "no-check export refusal names --check" "rerun with --check" \
  run_par --export "$W/exp-nocheck"
ok_if "no-check export refusal publishes nothing" test ! -e "$W/exp-nocheck"

expect_run "$W/exp_noval.err" 2 "--export without a directory argument refuses (exit 2)" \
  run_par --check --export

mkdir -p "$W/exp-taken"
rm -f "$W/seen11r.sha"
expect_refusal "$W/exp_taken.err" 2 "--export to an existing destination refuses (exit 2)" \
  "existing-destination refusal names the destination" "already exists" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" STUB_NETLIST_SEEN="$W/seen11r.sha" \
  run_par --check --export "$W/exp-taken"
ok_if "existing-destination refusal fires before routing" test ! -e "$W/seen11r.sha"

# Successful export after normal scratch cleanup: the run's TMPDIR is a
# dedicated directory asserted empty afterwards, so the bundle cannot be
# leftover scratch and must have been copied out before cleanup.
EXP="$W/exp-bundle"; ETMP="$W/exp-tmp"; mkdir -p "$ETMP"
rm -f "$W/seen11s.sha"
expect_run "$W/exp_ok.err" 0 "--check --export exits 0 when the GDS matches HEAD" \
  TMPDIR="$ETMP" STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_NETLIST_SEEN="$W/seen11s.sha" run_par --check --export "$EXP"
eq "export run routes the committed netlist" "$NEW_NL_SHA" "$(cat "$W/seen11s.sha" 2>/dev/null)"
if compgen -G "$ETMP/asap7-*" >/dev/null; then
  no "export run cleans its scratch directory"
else
  ok "export run cleans its scratch directory"
fi
ok_if "successful export announces the destination" grep -q "export ->" "$W/exp_ok.err"
printf 'VERSION 5.8 ;\nEND DESIGN\n' >"$W/exp.def.want"
printf 'module cve2_rv32imc_wrapper(input clk_i);\n  wire stub_routed_w;\nendmodule\n' >"$W/exp.v.want"
ok_if "exported DEF carries the router's DEF bytes" cmp -s "$EXP/cve2_rv32imc_wrapper.def" "$W/exp.def.want"
ok_if "exported Verilog carries the routed netlist bytes" cmp -s "$EXP/cve2_rv32imc_wrapper.v" "$W/exp.v.want"
if cmp -s "$EXP/cve2_rv32imc_wrapper.v" "$FX/flow/core/records/2026-11-24/netlist.v"; then
  no "exported Verilog is the routed netlist, not the synthesis input"
else
  ok "exported Verilog is the routed netlist, not the synthesis input"
fi
eq "export holds exactly the DEF, the routed Verilog and the manifest" \
   "cve2_rv32imc_wrapper.def cve2_rv32imc_wrapper.v manifest.json" \
   "$(dir_entries "$EXP")"
eq "manifest schema_version is 1" "1" "$(j 'd["schema_version"]' "$EXP/manifest.json")"
eq "manifest top_cell is the wrapper" "cve2_rv32imc_wrapper" "$(j 'd["top_cell"]' "$EXP/manifest.json")"
eq "manifest input_rev is the fixture's HEAD commit" "$FX_HEAD" "$(j 'd["input_rev"]' "$EXP/manifest.json")"
eq "manifest input_netlist path is the routed input" "flow/core/records/2026-11-24/netlist.v" "$(j 'd["input_netlist"]["path"]' "$EXP/manifest.json")"
eq "manifest input_netlist sha256 is the routed input" "$NEW_NL_SHA" "$(j 'd["input_netlist"]["sha256"]' "$EXP/manifest.json")"
eq "manifest gds path is the committed layout" "layout/cve2_top.gds" "$(j 'd["gds"]["path"]' "$EXP/manifest.json")"
eq "manifest gds sha256 is the byte-compared GDS" "$(printf '%s' 'router-gds-v4' | sha256sum | cut -d' ' -f1)" "$(j 'd["gds"]["sha256"]' "$EXP/manifest.json")"
ok_if "manifest artifact rows match the exported bytes, with nothing unlisted" bundle_consistent "$EXP"

# An ODB produced by the pinned run accompanies the DEF; without one, the
# bundle above is DEF + Verilog + manifest only.
EXP2="$W/exp-odb"; ETMP2="$W/exp-tmp2"; mkdir -p "$ETMP2"
expect_run "$W/exp_odb.err" 0 "--check --export with an ODB in the run tree exits 0" \
  TMPDIR="$ETMP2" STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  STUB_ODB_CONTENT="stub-odb-v1" run_par --check --export "$EXP2"
eq "the ODB accompanies the exported DEF" "stub-odb-v1" "$(cat "$EXP2/cve2_rv32imc_wrapper.odb" 2>/dev/null)"
eq "export with an ODB holds DEF, ODB, Verilog and manifest" \
   "cve2_rv32imc_wrapper.def cve2_rv32imc_wrapper.odb cve2_rv32imc_wrapper.v manifest.json" \
   "$(dir_entries "$EXP2")"
ok_if "the ODB's manifest row matches its exported bytes" bundle_consistent "$EXP2"

# A missing DEF or a missing Verilog fails the run before any export. Every
# failed --check --export (expect_export_fail) exits 1 and publishes nothing at
# the destination it was given, named by <subject>; an optional <stderr-label>
# <stderr-pattern> before the environment adds a grep of the log between the
# two, as in expect_rejected_record.
expect_export_fail() {  # <dest> <log> <subject> <exit-label> [<stderr-label> <stderr-pattern>] [VAR=value...]
  local dest="$1" log="$2" subject="$3" exit_label="$4" stderr_label="" stderr_pattern=""
  shift 4
  if [[ $# -gt 0 && "${1:-}" != *=* ]]; then stderr_label="$1"; stderr_pattern="$2"; shift 2; fi
  expect_refusal "$log" 1 "$exit_label" "$stderr_label" "$stderr_pattern" "$@" run_par --check --export "$dest"
  ok_if "$subject publishes no export" test ! -e "$dest"
}
EXP3="$W/exp-missing"
expect_export_fail "$EXP3" "$W/exp_nodef.err" "missing DEF" \
  "--check --export exits 1 when the router produced no DEF" \
  "missing-DEF failure names the DEF" "produced no cve2_rv32imc_wrapper.def" \
  STUB_GDS_CONTENT=router-gds-v4 "STUB_RESPONSE_JSON=$VALID_RESP" STUB_OMIT_DEF=1

expect_export_fail "$EXP3" "$W/exp_nov.err" "missing Verilog" \
  "--check --export exits 1 when the router produced no Verilog" \
  "missing-Verilog failure names the Verilog" "produced no cve2_rv32imc_wrapper.v" \
  STUB_GDS_CONTENT=router-gds-v4 "STUB_RESPONSE_JSON=$VALID_RESP" STUB_OMIT_V=1

# A rejected route response fails before the comparison, so no bundle.
expect_export_fail "$EXP3" "$W/exp_badresp.err" "rejected response" \
  "--check --export exits 1 on a rejected route response" \
  STUB_GDS_CONTENT=router-gds-v4 "STUB_RESPONSE_JSON=$BAD_PDN"

# A GDS mismatch, against a dirty working-tree layout that must not
# self-compare, fails the byte-compare: no bundle, no layout overwrite.
printf 'dirty-working-layout' >"$FX/layout/cve2_top.gds"
expect_export_fail "$EXP3" "$W/exp_mismatch.err" "GDS mismatch" \
  "--check --export exits 1 on a GDS mismatch against HEAD" \
  STUB_GDS_CONTENT=router-gds-v5 "STUB_RESPONSE_JSON=$VALID_RESP"
eq "GDS mismatch leaves the dirty working-tree layout untouched" "dirty-working-layout" "$(cat "$FX/layout/cve2_top.gds")"
git -C "$FX" checkout -q -- layout/cve2_top.gds

# A checksum failure after the byte comparison must leave no export. Only
# fail sha256sum for the routed GDS, so input pinning and comparison succeed.
REAL_SHA256SUM="$(command -v sha256sum)"
cat >"$BIN/sha256sum" <<'STUB'
#!/usr/bin/env bash
if [[ ${1:-} == */place-and-route/cve2_rv32imc_wrapper.gds ]]; then exit 1; fi
exec "$REAL_SHA256SUM" "$@"
STUB
chmod +x "$BIN/sha256sum"
EXP_SHA="$W/exp-checksum"
expect_run "$W/exp_checksum.err" 1 "an unreadable routed GDS checksum fails the export" \
  REAL_SHA256SUM="$REAL_SHA256SUM" STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check --export "$EXP_SHA"
ok_if "checksum failure publishes nothing" test ! -e "$EXP_SHA"
rm "$BIN/sha256sum"
expect_run "$W/exp_checksum_retry.err" 0 "the export can be retried after checksum failure" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check --export "$EXP_SHA"

# A destination that appears mid-run -- after the early refusal, before the
# rename -- fails the export, removes the staging directory and leaves the
# squatter untouched.
EXP4="$W/exp-raced"
expect_refusal "$W/exp_raced.err" 1 \
  "--check --export exits 1 when the destination appears mid-run" \
  "mid-run destination failure names the destination" "the destination exists" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" STUB_MKDIR_AT="$EXP4" \
  run_par --check --export "$EXP4"
if compgen -G "$EXP4.export.*" >/dev/null; then
  no "a failed export leaves no staging directory behind"
else
  ok "a failed export leaves no staging directory behind"
fi
if [[ -d "$EXP4" && -z "$(ls -A "$EXP4")" ]]; then
  ok "the mid-run squatter on the destination is left untouched"
else
  no "the mid-run squatter on the destination is left untouched"
fi

# Both runs reach the final publish command with a complete stage. Hold
# that command at a barrier so a check followed by a plain mv reliably races.
RACE="$W/race"; RACE_DEST="$W/exp-concurrent"; mkdir -p "$RACE/bin"
cat >"$RACE/barrier" <<'STUB'
#!/usr/bin/env bash
if [[ ${*: -1} == "$STUB_RACE_DEST" ]]; then
  touch "$STUB_RACE_DIR/ready-$PUBLISHER"
  # Let one rename first, after both processes have passed any pre-check.
  until [[ -f "$STUB_RACE_DIR/ready-one" && -f "$STUB_RACE_DIR/ready-two" ]] \
     && [[ $PUBLISHER == one || -d "$STUB_RACE_DEST" ]]; do
    (( SECONDS < 15 )) || exit 1
    sleep 0.05
  done
fi
exec "$0.real" "$@"
STUB
chmod +x "$RACE/barrier"
for tool in mv python3; do
  ln -s "$RACE/barrier" "$RACE/bin/$tool"
  ln -s "$(command -v "$tool")" "$RACE/bin/$tool.real"
done
pids=()
for publisher in one two; do
  PATH="$RACE/bin:$PATH" STUB_RACE_DIR="$RACE" STUB_RACE_DEST="$RACE_DEST" PUBLISHER="$publisher" \
    STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" STUB_ODB_CONTENT="$publisher" \
    run_par --check --export "$RACE_DEST" >"$RACE/$publisher.log" 2>&1 &
  pids+=("$!")
done
one=0; two=0
wait "${pids[0]}" || one=$?
wait "${pids[1]}" || two=$?
if [[ -f "$RACE/ready-one" && -f "$RACE/ready-two" ]]; then
  ok "both contenders reached publication"
else
  no "both contenders reached publication"
fi
case "$one $two" in
  "0 1") winner=one ;;
  "1 0") winner=two ;;
  *) winner=none ;;
esac
if [[ $winner != none ]] && [[ "$(cat "$RACE_DEST/cve2_rv32imc_wrapper.odb")" == "$winner" ]]; then
  ok "exactly one publisher succeeds and its ODB is at the destination root"
else
  no "expected one winning publisher, got exit statuses $one and $two"
fi
if cmp -s "$RACE_DEST/cve2_rv32imc_wrapper.def" "$W/exp.def.want" \
   && cmp -s "$RACE_DEST/cve2_rv32imc_wrapper.v" "$W/exp.v.want" && bundle_consistent "$RACE_DEST"; then
  ok "concurrent publication leaves one complete bundle with no nested stage"
else
  no "concurrent publication leaves one complete bundle with no nested stage"
fi

# Retry: the failed attempt left the destination free, so the retry at the
# same path publishes the bundle.
EXP5="$W/exp-retry"
expect_run "$W/exp_retryfail.err" 1 "a failed export attempt exits 1" \
  STUB_GDS_CONTENT="router-gds-mismatch" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check --export "$EXP5"
ok_if "the failed attempt leaves the destination free" test ! -e "$EXP5"
expect_run "$W/exp_retryok.err" 0 "retrying the export at the same destination exits 0" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check --export "$EXP5"
ok_if "the retried export carries the routed Verilog bytes" cmp -s "$EXP5/cve2_rv32imc_wrapper.v" "$W/exp.v.want"
ok_if "the retried export publishes a manifest-consistent bundle" bundle_consistent "$EXP5"

# Keep a sibling at the old PID-derived staging path. exec preserves the
# shell PID, so this also exercises a collision with the old staging scheme.
rc=0
STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  PATH="$BIN:$PATH" KLT_CMD="$BIN/stub-klt" env -u ASAP7_DIR bash -c '
    mkdir "$3.export.$$" && echo owner >"$3.export.$$/keep" || exit 1
    echo "$3.export.$$" >"$4"
    exec bash "$1" "$2" --check --export "$3/"
  ' _ "$FX/flow/core/par.sh" "$FA" "$W/exp-slash" "$W/foreign-stage" >"$W/exp_slash.err" 2>&1 || rc=$?
eq "--export normalises a trailing slash on the destination (exit 0)" 0 "$rc"
foreign_stage="$(cat "$W/foreign-stage")"
eq "an existing PID-named sibling keeps its contents" owner "$(cat "$foreign_stage/keep" 2>/dev/null)"
if [[ -d "$foreign_stage" ]]; then rm "$foreign_stage/keep" && rmdir "$foreign_stage"; fi
ok_if "the trailing-slash destination receives the bundle" test -f "$W/exp-slash/manifest.json"

# Two commits share the netlist and its pin but have different GDS bytes.
# Advance the checkout after the first revision or GDS blob read. This also
# catches a driver that captures input_rev early but still reads GDS at HEAD.
printf '%s' 'router-gds-v5' >"$FX/layout/cve2_top.gds"
git -C "$FX" -c user.email=t@t -c user.name=t commit -q -m "advance fixture layout" -- layout/cve2_top.gds
NEXT_REV="$(git -C "$FX" rev-parse HEAD)"
git -C "$FX" checkout -q --detach "$FX_HEAD"
cat >"$BIN/git" <<'STUB'
#!/usr/bin/env bash
set -eu
"$REAL_GIT" "$@"
if [[ ${2:-} == "$STUB_REPO" && ! -e "$0.moved" ]]; then
  case "${3:-}:${4:-}:${5:-}" in
    rev-parse:*|cat-file:blob:*:layout/cve2_top.gds)
      "$REAL_GIT" -C "$STUB_REPO" checkout -q --detach "$STUB_NEXT_REV"
      touch "$0.moved" ;;
  esac
fi
STUB
chmod +x "$BIN/git"
EXP_MOVED="$W/exp-head-moved"
rc=0
REAL_GIT="$(command -v git)" STUB_REPO="$FX" STUB_NEXT_REV="$NEXT_REV" \
  STUB_GDS_CONTENT="router-gds-v4" STUB_RESPONSE_JSON="$VALID_RESP" \
  run_par --check --export "$EXP_MOVED" >"$W/exp_head_moved.err" 2>&1 || rc=$?
eq "fixture HEAD advanced during export" "$NEXT_REV" "$(git -C "$FX" rev-parse HEAD)"
eq "export succeeds with the original reference after HEAD advances" 0 "$rc"
manifest_rev="$(j 'd["input_rev"]' "$EXP_MOVED/manifest.json")"
eq "export records the commit that supplied the reference GDS" "$FX_HEAD" "$manifest_rev"
eq "export GDS digest matches the blob at the manifest's input_rev" \
  "$(git -C "$FX" show "$manifest_rev:layout/cve2_top.gds" | sha256sum | cut -d' ' -f1)" \
  "$(j 'd["gds"]["sha256"]' "$EXP_MOVED/manifest.json")"
rm "$BIN/git"

# A record written from a Git path containing a tab or newline must replay
# the same input and preserve its path and digest in the export manifest.
for pin_label in tab newline; do
  case "$pin_label" in
    tab) netlist_label=$'2027-01-08\ttapeout'; record_date=2027-01-10 ;;
    newline) netlist_label=$'2027-01-09\ntapeout'; record_date=2027-01-11 ;;
  esac
  netlist_path="flow/core/records/$netlist_label/netlist.v"
  mkdir -p "$FX/${netlist_path%/*}"
  printf 'module whitespace_case; /* %s */ endmodule\n' "$pin_label" >"$FX/$netlist_path"
  fx_commit "commit netlist under a $pin_label label" "$netlist_path"
  netlist_sha="$(sha256sum <"$FX/$netlist_path" | cut -d' ' -f1)"
  expect_run "$W/record-$pin_label.err" 0 "P&R records an input path containing a $pin_label" \
    RECORD_DATE="$record_date" STUB_GDS_CONTENT="router-gds-v5" STUB_RESPONSE_JSON="$VALID_RESP" run_par
  fx_commit "commit P&R output for the $pin_label input" "flow/core/records/$record_date" layout/cve2_top.gds
  pin_export="$W/exp-$pin_label"
  expect_run "$W/replay-$pin_label.err" 0 "P&R replays an input path containing a $pin_label" \
    STUB_GDS_CONTENT="router-gds-v5" STUB_RESPONSE_JSON="$VALID_RESP" run_par --check --export "$pin_export"
  if [[ -f "$pin_export/manifest.json" ]]; then
    eq "the export preserves the $pin_label input path" \
      "$netlist_path" "$(j 'd["input_netlist"]["path"]' "$pin_export/manifest.json")"
    eq "the export pins the $pin_label input digest" \
      "$netlist_sha" "$(j 'd["input_netlist"]["sha256"]' "$pin_export/manifest.json")"
  else
    no "the $pin_label replay publishes an export manifest"
  fi
done

# No staging directory survives any export path in this section.
if compgen -G "$W/exp*.export.*" >/dev/null; then
  no "no export staging directories are left behind"
else
  ok "no export staging directories are left behind"
fi

# A temporary name has one owner, the helper, and never joins the rollback
# list: after a successful install CREATED holds only the final pathname, so a
# rollback cannot unlink a name another publisher has reused.
OWN="$W/own"; mkdir -p "$OWN/stage" "$OWN/rec"
printf 'x\n' >"$OWN/stage/a.json"
CREATED_LIST="$(bash -c 'source "$1"; CREATED=(); record_install "$2" "$3" || exit 1; printf "%s\n" "${CREATED[@]}"' _ \
  "$REPO/flow/core/record_publish.sh" "$OWN/stage/a.json" "$OWN/rec/a.json")"
eq "a successful install lists only the final pathname for rollback" "$OWN/rec/a.json" "$CREATED_LIST"
eq "a successful install leaves no private name behind" "a.json" "$(ls -A "$OWN/rec")"

# A newer route keeps the old Git GDS. Its committed manifest alone
# supplies the reference even with both files dirty and no store available.
declare_stored_layout "$netlist_path" "$netlist_sha"
unset KLT_ARTIFACT_BROKER
expect_export_fail "$W/exp-orphan" "$W/orphan.err" "stored layout without its route" \
  "a matching older route cannot rescue an orphan" "refusal names missing route" "$STORE_DIR/par.json" \
  STUB_GDS_CONTENT=router-gds-v5 "STUB_RESPONSE_JSON=$VALID_RESP"

fx_commit "complete stored route" "$STORE_DIR/par.json"
STORED_EXP="$W/exp-stored"
expect_run "$W/stored.err" 0 "offline stored digest match permits export" \
  STUB_GDS_CONTENT=stored-gds-v2 STUB_RESPONSE_JSON="$VALID_RESP" run_par --check --export "$STORED_EXP"
eq "stored export binds the new digest" "$GDS_SHA" "$(j 'd["gds"]["sha256"]' "$STORED_EXP/manifest.json")"
eq "stored export binds the captured revision" "$(git -C "$FX" rev-parse HEAD)" \
  "$(j 'd["input_rev"]' "$STORED_EXP/manifest.json")"
expect_export_fail "$EXP3" "$W/stored-diff.err" "one changed stored byte" \
  "stored digest mismatch refuses export" "mismatch names the stored reference" "DIFFERS from stored" \
  STUB_GDS_CONTENT=stored-gds-v3 "STUB_RESPONSE_JSON=$VALID_RESP"
expect_export_fail "$EXP3" "$W/stored-stale.err" "old Git layout" \
  "matching only the old blob fails" STUB_GDS_CONTENT=router-gds-v5 "STUB_RESPONSE_JSON=$VALID_RESP"
ok_if "stored --check makes no artifact calls" test ! -e "$BIN/artifact.calls"
printf changed >"$FX/$netlist_path"
fx_commit "move stored route input" "$netlist_path"
expect_export_fail "$EXP3" "$W/stored-moved.err" "moved stored netlist" \
  "stored route retains the netlist gate" "refusal names pin" "input pin mismatch" \
  STUB_GDS_CONTENT=stored-gds-v2 "STUB_RESPONSE_JSON=$VALID_RESP"

# A historical first replay with no par.json is only valid without a
# stored layout declaration. Leave the route files on disk but out of Git.
git -C "$FX" rm -q --cached -- 'flow/core/records/*/par.json'
git -C "$FX" restore --source=HEAD^ -- "$netlist_path"
fx_commit "original netlist with no committed routes" "$netlist_path"
expect_export_fail "$W/exp-no-route" "$W/no-route.err" "orphan with no committed routes" \
  "a matching Git blob cannot rescue an orphan" "refusal names absent route" "$STORE_DIR/par.json" \
  STUB_GDS_CONTENT=router-gds-v5 "STUB_RESPONSE_JSON=$VALID_RESP"

test_summary flow/core/par_test.sh
