#!/usr/bin/env bash
# Exercise the STA driver through its CLI with tiny local inputs. The tool
# fixtures stand in for library extraction and EDA, including exit-zero
# responses with stale metadata. Publication and its failing copies are real.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$REPO/flow/core/test_result.sh"
source "$REPO/flow/core/core_test_lib.sh"

W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
FX="$W/repo"; BIN="$W/bin"; FA="$W/asap7"; EXPORT="$W/export"
TOP=cve2_rv32imc_wrapper
RECORD=flow/core/records/2026-12-29/route-export.json
RESULT="$FX/flow/core/records/fixture/sta"
mkdir -p "$FX/flow/core" "$FX/spec" "$EXPORT" "$W/tmp with spaces" "$FX/$(dirname "$RECORD")"
init_asap7_fixture
CELLS="$FA/asap7sc7p5t_28"; PDK="$FA/asap7_pdk_r1p7"
SEQ=LIB/NLDM/asap7sc7p5t_SEQ_RVT
TECH_LEF=techlef_misc/asap7_tech_1x_201209.lef
CELL_LEF=LEF/asap7sc7p5t_28_R_1x_220121a.lef
# No GDS, layer map or KLayout descriptor: the timing run must not need them.
mkdir -p "$CELLS"/{LIB/NLDM,LEF,techlef_misc} "$PDK"
for c in SS TT FF; do printf '%s deck\n' "$c" >"${CELLS}/${SEQ}_${c}_nldm_stub.lib.7z"; done
printf 'pinned cell LEF\n' >"$CELLS/$CELL_LEF"
printf 'pinned tech LEF\n' >"$CELLS/$TECH_LEF"
printf 'fixture PDK\n' >"$PDK/README.md"
for sub in "$CELLS" "$PDK"; do
  git -C "$sub" add -A
  git -C "$sub" -c user.name=test -c user.email=t@t commit -qm 'pin PDK inputs'
done
SHA_CELLS="$(git -C "$CELLS" rev-parse HEAD)"
SHA_PDK="$(git -C "$PDK" rev-parse HEAD)"
mkdir -p "$BIN"
printf '%s\n' '#!/bin/sh' 'echo "Yosys fixture"' >"$BIN/yosys"
cp "$REPO"/flow/{lib.sh,record_lib.py} "$FX/flow/"
cp "$REPO"/flow/core/{sta.sh,record_publish.sh,validate_sta.py} "$FX/flow/core/"
cp "$REPO/fetch_checked.sh" "$FX/"
cp "$REPO/spec/core.md" "$FX/spec/"
cat >"$FX/spec/pdk-bringup.md" <<EOF
| Upstream repo | $SHA_UP |
| Cell library | $SHA_CELLS |
| PDK (DRM | $SHA_PDK |
EOF
printf 'DESIGN %s ;\n' "$TOP" >"$EXPORT/$TOP.def"
printf 'module %s; endmodule\n' "$TOP" >"$EXPORT/$TOP.v"
route_record() {
  python3 -I - "$EXPORT" <<'PY'
import hashlib, json, sys
from pathlib import Path
files = [{"filename": f.name, "sha256": hashlib.sha256(f.read_bytes()).hexdigest()}
         for f in sorted(Path(sys.argv[1]).iterdir())]
print(json.dumps({"bundle": {"artifacts": files}}))
PY
}
route_record >"$FX/$RECORD"

# The fixture pins its own corrected archive and RC rules. No network needed.
FF=LIB/NLDM/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib.7z
mkdir -p "$FA/asap7sc7p5t_28/LIB/NLDM"
printf 'fixture archive\n' >"$FA/asap7sc7p5t_28/$FF"
git -C "$FA/asap7sc7p5t_28" add "$FF"
git -C "$FA/asap7sc7p5t_28" -c user.name=test -c user.email=t@t commit -qm fixture
FF_REV="$(git -C "$FA/asap7sc7p5t_28" rev-parse HEAD)"
git -C "$FA/asap7sc7p5t_28" checkout -q "$SHA_CELLS"
FF_SHA="$(printf 'fixture archive\n' | sha256sum | cut -d' ' -f1)"
RC_SHA="$(printf 'fixture rules\n' | sha256sum | cut -d' ' -f1)"
sed -i -e "s/^FF_FIX_REV=.*/FF_FIX_REV=$FF_REV/" -e "s/^FF_FIX_SHA=.*/FF_FIX_SHA=$FF_SHA/" \
  -e "s/^RCX_SHA=.*/RCX_SHA=$RC_SHA/" "$FX/flow/core/sta.sh"

cat >>"$FX/flow/lib.sh" <<'STUB'
build_liberty_overlay() {
  mkdir -p "$2/lib/7z"
  local corner
  for corner in SS TT FF; do
    cat "$1/asap7sc7p5t_28/LIB/NLDM/asap7sc7p5t_SEQ_RVT_${corner}_nldm_stub.lib.7z" >"$2/lib/${3}_$corner.lib"
  done
  touch "$2/lib/7z/asap7sc7p5t_SIMPLE_RVT_FF_nldm_old.lib"
  printf '{"assets":{"libs_ref":"libs"}}\n' >"$2/klt-pdk.json"
}
STUB
cat >"$BIN/uvx" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *SevenZipFile*) touch "${!#}/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib" ;;
  *) echo fixture ;;
esac
STUB
printf '%s\n' 'import pathlib, sys; pathlib.Path(sys.argv[-1]).write_text("{}\n")' >"$FX/flow/core/ff_simple_check.py"
touch "$FX/flow/merge_lib.py"
cat >"$BIN/curl" <<'STUB'
#!/usr/bin/env bash
while [[ $1 != -o ]]; do shift; done
printf 'fixture rules\n' >"$2"
STUB
cat >"$BIN/openroad" <<'STUB'
#!/usr/bin/env bash
if [[ $1 == -version ]]; then echo 1.0; exit 0; fi
# Tcl handles the exact same extraction script with single-path arguments.
exec tclsh <<'TCL'
proc require_file {p} {if {![file isfile $p]} {error "missing $p"}}
proc read_lef {p} {require_file $p}
proc read_def {p} {require_file $p}
proc define_process_corner {args} {}
proc extract_parasitics {flag p} {require_file $p}
proc write_spef {p} {set f [open $p w]; puts $f {*DATE "now"}; close $f}
if {[catch {source extract.tcl} err]} {puts stderr $err; exit 1}
TCL
STUB
cat >"$BIN/klt-stub" <<'PY'
#!/usr/bin/env python3
import hashlib, json, os, sys, time, uuid
from pathlib import Path

if sys.argv[1] == "version":
    print("klt fixture")
    sys.exit(0)
req = json.loads(Path(sys.argv[2]).read_text())
pdk = Path(sys.argv[sys.argv.index("--pdk-root") + 1])
lib = req["pdk"]["cell_library"]
assets = json.loads((pdk / "klt-pdk.json").read_text())["assets"]
libs = pdk / assets["libs_ref"]
lef_files = {f.relative_to(libs).as_posix() for f in libs.rglob("*") if f.is_file()}
assert lef_files == {
    f"{lib}/lef/{lib}.lef",
    f"{lib}/techlef/{lib}__nom.tlef",
}, lef_files
assert "klayout" not in assets and not (pdk / "klayout").exists()

def digest(path):
    return "sha256:" + hashlib.sha256(Path(path).read_bytes()).hexdigest()

clock = req["constraints"]
fault = os.getenv("FAULT")
report = {"status": "ok", "hdl_toplevel": req["hdl_toplevel"], "geometry_source": "routed",
          "clock_mode": "propagated", "clock_targets": {"clock_groups": [], "clocks": [
              {"port": clock["clock_port"], "period_ns": clock["clock_period_ns"]}]},
          "clock_uncertainty": {"applied": False}, "clock_transition": {"applied": False},
          "timing_derate": {"applied": False},
          "provenance": {"input": {"content_hash": digest(req["def"])}},
          "spef_content_hash": digest(req["spef"]),
          "corners": [{"corner": c, "worst_slack_ns": -1.0, "deck": {
              "name": f"{lib}__{c}", "content_hash": digest(pdk / "lib" / f"{lib}_{c}.lib")}}
              for c in req["pdk"]["corners"]]}
# Retain the same per-corner evidence as klt. Faults in just the last
# corner exercise rollback of both the split and multicorner sweeps.
engine = Path(".klt/sta")
for result in report["corners"]:
    corner = result["corner"]
    last = clock["clock_period_ns"] == 2 and corner == "FF"
    script = engine / f"sta_{Path(req['def']).stem}__{corner}.tcl"
    run_id = uuid.uuid4().hex
    logs = engine / "openroad-logs" / run_id
    logs.mkdir(parents=True)
    commands = ["set_cmd_units -time ns -capacitance pF",
                f"create_clock -name clk_i -period {clock['clock_period_ns']} [get_ports clk_i]",
                "set_propagated_clock [get_clocks clk_i]"]
    if last and fault == "output-delay":
        commands.append("set_output_delay 0.5 -clock clk_i [all_outputs]")
    if last and fault == "multicycle":
        commands.append("set_multicycle_path 2 -setup -from [get_pins */CLK] -to [get_pins */D]")
        result["worst_slack_ns"] = 0.8
    commands.append("set klt_spef_nets [list {net1}]")
    script.write_text("\n".join(commands) + "\n")
    log = {"invocation_id": run_id, "script_name": script.name,
           "script_sha256": hashlib.sha256(script.read_bytes()).hexdigest(),
           "outcome": "exited", "returncode": 0}
    (logs / "invocation.json").write_text(json.dumps(log))
    result["engine_log"] = log
    if last and fault == "changed-script":
        with script.open("a") as f:
            f.write("# different bytes\n")
    if last and fault == "wrong-log":
        log["script_sha256"] = "0" * 64
    if last and fault == "changed-request":
        req["constraints"]["output_delay_ns"] = 0.5
        Path(sys.argv[2]).write_text(json.dumps(req))
# A barrier inside klt ensures both real driver processes passed preflight.
peer = os.getenv("PEER")
if peer:
    barrier = Path(os.environ["BARRIER"])
    (barrier / peer).touch()
    for _ in range(300):
        if all((barrier / name).exists() for name in ("A", "B")):
            break
        time.sleep(0.1)
    else:
        sys.exit("peer did not reach STA")
    report["fixture_writer"] = peer
if fault == "single-error" and req["pdk"]["corners"] == ["TT"] and clock["clock_period_ns"] == 2:
    sys.exit("fixture tool failure at 2 ns TT")
if fault == "replay":
    report["clock_targets"]["clocks"][0]["period_ns"] = 1.0
elif fault == "clock":
    report["clock_targets"]["clocks"][0]["port"] = "wrong"
elif fault == "corners":
    report["corners"][1] = report["corners"][0]
elif fault == "def":
    report["provenance"]["input"]["content_hash"] = "wrong"
elif fault == "spef":
    report["spef_content_hash"] = "wrong"
elif fault == "deck":
    report["corners"][0]["deck"]["content_hash"] = report["corners"][1]["deck"]["content_hash"]
elif fault == "clock_uncertainty":
    report["clock_uncertainty"] = {"applied": True, "setup_ns": None, "hold_ns": 0.1}
elif fault == "clock_transition":
    report["clock_transition"] = {"applied": True, "ns": 0.05}
elif fault == "timing_derate":
    report["timing_derate"] = {"applied": True, "early": None, "late": 1.05}
elif fault == "wrong-request-digest":
    # klt echoes the entire request digest for a multicycle experiment.
    report["provenance"]["request_sha256"] = hashlib.sha256(b"other request").hexdigest()
elif fault in ("compete", "compete-empty"):
    dest = Path(os.environ["RESULT"])
    dest.mkdir(parents=True, exist_ok=True)
    if fault == "compete":
        (dest / "sta-2ns.json").write_text('{"winner":true}\n')
if os.getenv("REPLAY_FF") and req["pdk"]["corners"] == ["FF"] and clock["clock_period_ns"] == 2:
    print(Path(os.environ["REPLAY_FF"]).read_text())
else:
    print(json.dumps(report))
PY
chmod +x "$BIN"/{curl,openroad,klt-stub,uvx,yosys}
git init -q "$FX"; fx_commit fixture
export RESULT
run() {
  env "PATH=$BIN:$PATH" "TMPDIR=$W/tmp with spaces" KLT_CMD=klt-stub RECORD_DATE="${STA_TEST_DATE:-fixture}" \
    "$@" bash "$FX/flow/core/sta.sh" "$FA" "$EXPORT"
}

printf 'changed\n' >>"$EXPORT/$TOP.def"; route_record >"$FX/$RECORD"
expect_refusal "$W/log" 1 "altered DEF with matching dirty pin refused" "uses committed route" \
  "routed inputs do not match" run
sed -i '$d' "$EXPORT/$TOP.def"
git -C "$FX" restore "$RECORD"

# Corrupt the copied file, while leaving the source at the correct digest.
cat >"$BIN/cp" <<'STUB'
#!/usr/bin/env bash
/bin/cp "$@" || exit 1
if [[ ${!#} == *.v ]]; then echo damaged >>"${!#}"; fi
STUB
chmod +x "$BIN/cp"
expect_refusal "$W/log" 1 "damaged routed Verilog copy refused" "hashes staged input" \
  "routed inputs do not match" run
rm "$BIN/cp"

for fault in replay clock corners def spef deck; do
  expect_refusal "$W/log" 1 "$fault response refused" "$fault diagnosed" "invalid STA report" FAULT="$fault" run
  ok_if "$fault publishes nothing" test ! -e "$RESULT"
done
for field in clock_uncertainty clock_transition timing_derate; do
  expect_refusal "$W/log" 1 "$field response refused" "$field mismatch diagnosed" \
    "invalid STA report.*$field:" FAULT="$field" run
  ok_if "$field mismatch publishes nothing" test ! -e "$RESULT"
done
for pair in 'output-delay:engine constraints' 'multicycle:engine constraints' \
            'changed-script:engine script digest' 'wrong-log:engine log' \
            'wrong-request-digest:request digest' 'changed-request:STA request changed'; do
  fault="${pair%%:*}"
  expect_refusal "$W/log" 1 "$fault refused" "$fault diagnosed" "${pair#*:}" FAULT="$fault" run
  ok_if "$fault publishes nothing" test ! -e "$RESULT"
done

# HEAD is still pinned. Modified checkout files must have no effect on the
# actual TT deck, the extraction LEFs or the revision recorded for those inputs.
TT_ARCHIVE="${SEQ}_TT_nldm_stub.lib.7z"
printf 'changed delay tables\n' >"$CELLS/$TT_ARCHIVE"
printf 'changed technology LEF\n' >"$CELLS/$TECH_LEF"
printf 'changed cell LEF\n' >"$CELLS/$CELL_LEF"
sed -i "s/$SHA_CELLS/$FF_REV/" "$FX/spec/pdk-bringup.md"
expect_run "$W/log" 0 "STA runs from the Git pins with a dirty PDK checkout" STA_TEST_DATE=dirty-pdk run
dirty_record="$FX/flow/core/records/dirty-pdk/sta/tool-versions.txt"
for entry in "liberty_merged_TT:$TT_ARCHIVE" "tech_lef:$TECH_LEF" "cell_lef:$CELL_LEF"; do
  pin_hash="$(git -C "$CELLS" cat-file blob "$SHA_CELLS:${entry#*:}" | sha256sum | cut -d' ' -f1)"
  ok_if "${entry%%:*} records the pinned bytes" grep -Eq "^${entry%%:*}:[[:space:]]+sha256:$pin_hash$" "$dirty_record"
done
eq "PDK checkout keeps the local TT modification" 'changed delay tables' "$(cat "$CELLS/$TT_ARCHIVE")"
eq "PDK checkout keeps its HEAD" "$SHA_CELLS" "$(git -C "$CELLS" rev-parse HEAD)"
git -C "$FX" restore spec/pdk-bringup.md

# The competitor's multicorner filename is disjoint from all six split reports.
competing="$FX/flow/core/records/competing/sta"
expect_run "$W/log" 1 "competing directory after preflight refuses the split sweep" \
  STA_TEST_DATE=competing STA_SPLIT_CORNERS=1 FAULT=compete "RESULT=$competing" run
eq "only the competing report is visible" "sta-2ns.json" "$(dir_entries "$competing")"
eq "competing report survives byte-for-byte" '{"winner":true}' "$(cat "$competing/sta-2ns.json")"
# A plain rename would silently replace an empty competing directory.
empty="$FX/flow/core/records/empty/sta"
expect_run "$W/log" 1 "empty competing directory also refuses publication" \
  STA_TEST_DATE=empty FAULT=compete-empty "RESULT=$empty" run
eq "the competitor keeps its directory" "sta" "$(dir_entries "${empty%/*}")"
eq "the competing directory stays empty" "" "$(dir_entries "$empty")"

cat >"$BIN/cat" <<'STUB'
#!/usr/bin/env bash
if [[ ${!#} == */record/sta-2ns.json ]]; then head -c 4 "${!#}"; exit 1; fi
exec /bin/cat "$@"
STUB
chmod +x "$BIN/cat"
expect_run "$W/log" 1 "interrupted second report copy fails" run
ok_if "failed copy rolls back the record directory" test ! -e "$RESULT"
rm "$BIN/cat"
expect_run "$W/log" 0 "same date retries with both periods and negative slack" run
eq "all six complete files published" \
  "ff-simple-fix.json sta-1ns.json sta-1ns.request.json sta-2ns.json sta-2ns.request.json tool-versions.txt" \
  "$(dir_entries "$RESULT")"
ok_if "records the pinned revision" grep -qF "input_rev:    $(git -C "$FX" rev-parse HEAD)" "$RESULT/tool-versions.txt"
expect_run "$W/log" 2 "existing publication refused" run

# A and B see the same initially unused date. Their two STA reports must
# both belong to whichever process finished publishing successfully.
mkdir "$W/barrier"
BARRIER="$W/barrier" PEER=A STA_TEST_DATE=race run >"$W/race-A.log" 2>&1 & pid_a=$!
BARRIER="$W/barrier" PEER=B STA_TEST_DATE=race run >"$W/race-B.log" 2>&1 & pid_b=$!
rc_a=0; rc_b=0
wait "$pid_a" || rc_a=$?
wait "$pid_b" || rc_b=$?
case "$rc_a,$rc_b" in
  0,1) winner=A ;;
  1,0) winner=B ;;
  *) cat "$W"/race-*.log >&2; no "expected one racing publisher to win, got $rc_a,$rc_b"; exit 1 ;;
esac
for period in 1 2; do
  file="$FX/flow/core/records/race/sta/sta-${period}ns.json"
  eq "$period ns report belongs to the winning writer" "$winner" \
    "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["fixture_writer"])' "$file")"
done

expect_run "$W/log" 1 "a failed corner aborts the whole split record" \
  STA_TEST_DATE=split STA_SPLIT_CORNERS=1 FAULT=single-error run
split="$FX/flow/core/records/split/sta"
ok_if "no partial corner sweep is published" test ! -e "$split"
# Cancel the driver's own process group in the middle of a later copy. The
# marker captures what a reader could see before cancellation or cleanup.
cat >"$BIN/cat" <<'STUB'
#!/usr/bin/env bash
if [[ ${!#} == */record/sta-2ns-TT.json ]]; then
  head -c 4 "${!#}"
  if [[ -e "$RESULT" ]]; then echo visible; else echo absent; fi >"$OBSERVATION"
  kill -TERM 0
fi
exec /bin/cat "$@"
STUB
chmod +x "$BIN/cat"
expect_run "$W/log" 143 "SIGTERM interrupts publication of the split sweep" \
  STA_TEST_DATE=split STA_SPLIT_CORNERS=1 "RESULT=$split" "OBSERVATION=$W/reader" run setsid --wait
eq "the final path is absent during the copy" absent "$(cat "$W/reader")"
eq "cancellation cleans the private stage and leaves the date free" "" "$(dir_entries "${split%/*}")"
rm "$BIN/cat"
expect_run "$W/log" 0 "split sweep retries on the same date" STA_TEST_DATE=split STA_SPLIT_CORNERS=1 run
for period in 1 2; do
  for corner in SS TT FF; do
    stem="$split/sta-${period}ns-$corner"
    ok_if "$period ns $corner has its own native request and report" \
      python3 -I - "$stem" "$period" "$corner" <<'PYTHON'
import json, sys
stem, period, corner = sys.argv[1:]
with open(stem + ".request.json") as stream:
    req = json.load(stream)
with open(stem + ".json") as stream:
    report = json.load(stream)
assert req["constraints"]["clock_period_ns"] == float(period)
assert req["pdk"]["corners"] == [corner]
assert [r["corner"] for r in report["corners"]] == [corner]
PYTHON
  done
done

expect_refusal "$W/log" 1 "same-period and corner replay refused" "missing local invocation diagnosed" \
  "invocation.json" STA_TEST_DATE=replay STA_SPLIT_CORNERS=1 REPLAY_FF="$split/sta-2ns-FF.json" run
ok_if "one replay prevents publishing any of the six results" test ! -e "$FX/flow/core/records/replay/sta"

test_summary flow/core/sta_test.sh
