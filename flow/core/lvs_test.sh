#!/usr/bin/env bash
# Self-test for flow/core/lvs.sh, the core LVS driver (T1 item 4).
#
# Needs no PDK, no klt, no network and no GDS: it checks the driver's
# refusal contract (usage, a missing bundle, a checkout or cell CDL that is
# not at the pin, no committed GDS, no committed par record, a moved GDS the
# par pin does not name, a bundle that was not exported against the committed
# GDS, routed from the pinned netlist, or does not hash to its own manifest,
# records already existing for the date), the klt invocation's invariants
# (engine klayout, deck asap7, the committed GDS blob as the layout, the
# bundle's routed netlist as a gate-level-verilog reference, the pinned CDL
# as pin-order source, decision 0005's bulk policy and flatten_layout), the
# report validation (deck pin, layout and reference hashes, reference form,
# echoed bulk policy and its disclosure, a verdict), and the staging +
# publication invariants in a scratch fixture repository with a stubbed klt
# (record published with the input pins written, the bundle revision carried
# through its single handoff with an embedded newline intact, redaction of
# host paths before anything is published, nothing published by a failed or
# refused run, the append-only refusal on a second run, and nothing of a
# failed publication left behind when a record copy fails partway or another
# writer holds a record pathname).
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and
# this script makes no claim about any design.
#
# usage: flow/core/lvs_test.sh
# Exit status: 0 every case passed; 1 a case failed.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$REPO/flow/core/test_result.sh"
# shellcheck source=flow/core/core_test_lib.sh
source "$REPO/flow/core/core_test_lib.sh"

TOP=cve2_rv32imc_wrapper
W="$(mktemp -d "${TMPDIR:-/tmp}/asap7-lvstest.XXXXXX")" || exit 1
cleanup() { rm -rf "$W"; }
trap cleanup EXIT

# ---- fixture tools ------------------------------------------------------------
BIN="$W/bin"
write_tool_stubs
# The stub answers `version`, and for `lvs <request> --format json` it
# copies the request to $STUB_REQ_COPY, writes a report whose layout,
# reference, pin-order and option fields echo the request and whose hashes
# are the hashes of the files the request names, and exits $STUB_KLT_RC.
# The STUB_* knobs below bend one field each, to exercise the validation.
cat >"$BIN/stub-klt" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == artifact ]]; then exec "$(dirname "$0")/stub-artifact" "$@"; fi
if [[ "${1:-}" == "version" ]]; then
  echo "klt 0.10.18"
  exit 0
fi
if [[ "${1:-}" == "lvs" ]]; then
  if [[ -n "${STUB_REQ_COPY:-}" ]]; then cp -- "$2" "$STUB_REQ_COPY"; fi
  if [[ -n "${STUB_SQUAT_FILE:-}" ]]; then
    mkdir -p -- "$(dirname -- "$STUB_SQUAT_FILE")"
    printf '%s' "${STUB_SQUAT_CONTENT:-}" >"$STUB_SQUAT_FILE"
  fi
  python3 -I - "$@" <<'PY'
import hashlib, json, os, sys

assert sys.argv[3:] == ["--format", "json"], sys.argv
req = json.load(open(sys.argv[2]))
env = os.environ


def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


if env.get("STUB_ERROR"):
    print(json.dumps({"schema_version": 1,
                      "error": {"command": "lvs", "message": "stub failure"}}))
    sys.exit(0)

report = {
    "status": env.get("STUB_STATUS", "match"),
    "error_count": 0,
    "mismatch_count": 2,
    "counts": {"devices": {"layout": 4, "reference": 4, "matched": 4},
               "nets": {"layout": 5, "reference": 5, "matched": 5},
               "pins": {"layout": 4, "reference": 4, "matched": 4}},
    "mismatches": [{"category": "device.finfet_bulk_tied", "severity": "warning"}],
    "category_counts": {"device.finfet_bulk_tied": 2},
    "options": {
        "finfet_bulk": json.loads(env.get("STUB_POLICY", '{"nmos":"VSS","pmos":"VDD"}')),
        "flatten_layout": req["options"].get("flatten_layout"),
        "flatten_reference": True,
    },
    "reference_conversion": {
        "form": env.get("STUB_FORM", "gate-level-verilog"),
        "pin_order_files": req["reference"].get("pin_order_files", []),
    },
    "environment": {
        "engine": "klayout",
        "engine_version": "0.30.12",
        "layout_sha256": env.get("STUB_LAYOUT_SHA", sha(req["layout"]["file"])),
        "reference_sha256": env.get("STUB_REF_SHA", sha(req["reference"]["netlist"])),
    },
    "power_connectivity": {"status": "unchecked", "finding_count": 0,
                           "findings": [], "reason": "stub"},
    "provenance": {
        "deck": {"content_hash": env.get("STUB_DECK", "sha256:" + env["STUB_DECK_SHA"]),
                 "name": "asap7", "released": True},
        "input": {"content_hash": "sha256:" + sha(req["layout"]["file"]), "role": "layout"},
        "klt_version": "0.10.18",
        "pin_order_sources": [{"path": p, "cells": 208}
                              for p in req["reference"].get("pin_order_files", [])],
    },
    "layout": req["layout"]["file"],
    "reference": req["reference"]["netlist"],
    "top": req["layout"]["top"],
    "reference_top": req["reference"]["top"].upper(),
    "schema_version": 2,
}
if env.get("STUB_NO_BULK"):
    report["category_counts"] = {}
    report["mismatches"] = []
if env.get("STUB_LEAK"):
    report["file"] = "/home/leak/x.gds"
print(json.dumps(report))
PY
  exit "${STUB_KLT_RC:-0}"
fi
exit 2
STUB
chmod +x "$BIN/stub-klt"

# ---- fixture checkout at the pins ---------------------------------------------
FA="$W/asap7"
mkdir -p "$FA/asap7sc7p5t_28/CDL/LVS" "$FA/asap7_pdk_r1p7"
printf '.SUBCKT stub cell CDL\n' >"$FA/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl"
CDL_SHA="$(sha256sum "$FA/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl" | cut -d' ' -f1)"
init_asap7_fixture

# ---- fixture repository ----------------------------------------------------------
FX="$W/repo"
mkdir -p "$FX/flow/core/records" "$FX/spec" "$FX/layout" "$FX/flow/core"
cp "$REPO/flow/lib.sh" "$REPO/flow/record_lib.py" "$FX/flow/"
cp "$REPO/flow/core/lvs.sh" "$REPO/flow/core/record_publish.sh" "$REPO/flow/core/committed_gds.sh" "$REPO/flow/core/artifacts.py" "$FX/flow/core/"
chmod +x "$FX/flow/core/lvs.sh"
cat >"$FX/spec/pdk-bringup.md" <<EOF
| Item | Pin |
| Upstream repo | fake $SHA_UP |
| Cell library | fake $SHA_CELLS |
| PDK (DRM | fake $SHA_PDK |

| File | sha256 |
|---|---|
| \`asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl\` | \`$CDL_SHA\` |
EOF
# The LVS deck is the pinned build's own \`asap7\` deck: the spec pins it by
# hash alone, and the report is validated against that hash.
DECK_SHA="$(printf 'fixture asap7 extraction deck\n' | sha256sum | cut -d' ' -f1)"
cat >"$FX/spec/core.md" <<EOF
- \`klt\`: release \`klayout-tools==0.10.18\` is the pinned release for DRC, LVS and the smoke flow.
- **"LVS clean" means:** \`klt lvs\` status \`match\`, with the layout hash,
  reference hash and deck hash recorded, the report's \`provenance.deck.content_hash\`
  equal to the pinned LVS deck hash:
  \`sha256:$DECK_SHA\`
EOF

git init -q "$FX"
fx_commit "empty fixture"

# ---- fixture routed export bundle -----------------------------------------------
# What flow/core/par.sh --check --export publishes: the routed netlist beside a
# manifest that names the committed GDS and the input netlist of the route.
EXPORT="$W/export"; mkdir -p "$EXPORT"
printf 'module %s; endmodule\n' "$TOP" >"$EXPORT/$TOP.v"
REF_SHA="$(sha256sum "$EXPORT/$TOP.v" | cut -d' ' -f1)"
printf 'stub def\n' >"$EXPORT/$TOP.def"
# The revision reaches the record through one handoff from the manifest
# validator, so the fixture pins it lossless: an embedded newline, a colon
# and a tab all survive into the published lvs.json.
BUNDLE_REV=$'first\nsecond:\tend'
NL_PATH=flow/core/records/2026-11-20/netlist.v
NL_SHA="$(printf 'stub synthesized netlist\n' | sha256sum | cut -d' ' -f1)"
cat >"$W/manifest.py" <<'PY'
import hashlib, json, os, sys

export, top, gds_sha, nl_path, nl_sha, rev = sys.argv[1:7]
args = sys.argv[7:]
def sha(name):
    return hashlib.sha256(open(os.path.join(export, name), "rb").read()).hexdigest()
m = {
    "schema_version": 1,
    "top_cell": top,
    "input_rev": rev,
    "input_netlist": {"path": nl_path, "sha256": nl_sha},
    "gds": {"path": "layout/cve2_top.gds", "sha256": gds_sha},
    "artifacts": [{"filename": n, "sha256": sha(n)} for n in sorted(os.listdir(export))],
}
for a in args:
    key, value = a.split("=", 1)
    if key == "top_cell":
        m["top_cell"] = value
    elif key == "gds_sha":
        m["gds"]["sha256"] = value
    elif key == "nl_path":
        m["input_netlist"]["path"] = value
    elif key == "nl_sha":
        m["input_netlist"]["sha256"] = value
    elif key == "drop_netlist":
        m["artifacts"] = [x for x in m["artifacts"] if x["filename"] != top + ".v"]
    else:
        sys.exit("unknown manifest knob " + key)
with open(os.path.join(export, "manifest.json"), "w", encoding="utf-8") as f:
    json.dump(m, f, indent=2, sort_keys=True)
    f.write("\n")
PY
manifest() {  # write the bundle's manifest.json for the current GDS pin; knobs key=value
  python3 -I "$W/manifest.py" "$EXPORT" "$TOP" "${GDS_SHA:-}" "$NL_PATH" "$NL_SHA" "$BUNDLE_REV" "$@"
}

FXDATE=2026-11-28
run_lvs() {  # the fixture driver with the stub klt, the bundle and the pinned knobs
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" STUB_DECK_SHA="$DECK_SHA" \
    PATH="$BIN:$PATH" bash "$FX/flow/core/lvs.sh" "$FA" "$EXPORT"
}
REC="$FX/flow/core/records/$FXDATE"

# ---- refusals (nothing written) --------------------------------------------------
expect_refusal "$W/usage.err" 2 "a missing export directory refuses (exit 2)" \
  "the usage refusal names the two arguments" "usage: flow/core/lvs.sh <asap7-checkout> <routed-export-dir>" \
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" PATH="$BIN:$PATH" bash "$FX/flow/core/lvs.sh" "$FA"

git init -q "$W/othercommit"
git -C "$W/othercommit" -c user.email=t@t -c user.name=t commit -q --allow-empty -m other
expect_refusal "$W/notapin.err" 2 "a checkout that is not at the pin refuses (exit 2)" \
  "the not-at-pin refusal names the pin" "spec/pdk-bringup.md pins $SHA_UP" \
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" PATH="$BIN:$PATH" \
  bash "$FX/flow/core/lvs.sh" "$W/othercommit" "$EXPORT"

cp -r "$FA" "$W/badcdl"
printf '.SUBCKT another cell CDL\n' >"$W/badcdl/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl"
expect_refusal "$W/badcdl.err" 2 "a cell CDL that is not at the pin refuses (exit 2)" \
  "the CDL refusal names the pin" "not the pin $CDL_SHA" \
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" PATH="$BIN:$PATH" bash "$FX/flow/core/lvs.sh" "$W/badcdl" "$EXPORT"
rm -rf "$W/badcdl"

expect_refusal "$W/nogds.err" 2 "no committed GDS refuses (exit 2)" \
  "no-GDS refusal names the missing blob" "no committed HEAD:layout/cve2_top.gds" run_lvs

printf 'fixture-gds-v1' >"$FX/layout/cve2_top.gds"
fx_commit "GDS but no par record"
GDS_SHA="$(sha256sum "$FX/layout/cve2_top.gds" | cut -d' ' -f1)"
expect_refusal "$W/nopar.err" 2 "no committed par record refuses (exit 2)" \
  "no-par refusal names the missing pin" "nothing pins the GDS" run_lvs

mkdir -p "$FX/flow/core/records/2026-11-22"
cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"not-the-blob-sha"},
  "input_netlist":{"path":"$NL_PATH","sha256":"$NL_SHA"}}}
EOF
fx_commit "par record pinning a different GDS"
expect_refusal "$W/pinmove.err" 1 "a GDS the par pin does not name refuses (exit 1)" \
  "moved-input refusal names the pin mismatch" "input pin mismatch" run_lvs

# A par record that pins the GDS but no input netlist is a broken record for
# this driver, which reads both pins from the one record.
cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"$GDS_SHA"}}}
EOF
fx_commit "par record without the input netlist pins"
FX_REV="$(git -C "$FX" rev-parse HEAD)"
expect_refusal "$W/nopinnl.err" 1 "a par record without core_flow.input_netlist refuses (exit 1)" \
  "the broken-record refusal names both pins and the record" \
  "cannot read core_flow.gds.sha256 and core_flow.input_netlist from flow/core/records/2026-11-22/par.json at ${FX_REV:0:12} (a committed par.json without them is a broken record)" \
  STUB_REQ_COPY="$W/nopinnl.req" run_lvs
ok_if "the broken-record refusal comes before klt lvs runs" test ! -e "$W/nopinnl.req"

cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"$GDS_SHA"},
  "input_netlist":{"path":"$NL_PATH","sha256":"$NL_SHA"}}}
EOF
fx_commit "par record pinning the fixture GDS and netlist"

bundle_refuses() {  # <label> <expected-pattern> <manifest knobs...>: a bundle that does not describe the route
  local label="$1" pattern="$2"; shift 2
  manifest "$@"
  expect_refusal "$W/bundle.$NBAD.$NPASS.err" 2 "$label refuse (exit 2)" \
    "$label refusal names the cause" "$pattern" run_lvs
}
rm -f "$EXPORT/manifest.json"
expect_refusal "$W/nomanifest.err" 2 "a bundle without a manifest refuses (exit 2)" \
  "no-manifest refusal names the manifest" "cannot read the export bundle's manifest" run_lvs
bundle_refuses "a bundle exported against another GDS" "exported against GDS" gds_sha=0000000000000000000000000000000000000000000000000000000000000000
bundle_refuses "a bundle routed from another netlist" "routed from" nl_sha=0000000000000000000000000000000000000000000000000000000000000000
bundle_refuses "a bundle routed from another netlist path" "routed from" nl_path=flow/core/records/1999-01-01/netlist.v
bundle_refuses "a bundle with another top cell" "top_cell" top_cell=some_other_top
bundle_refuses "a bundle that lists no routed netlist" "lists no cve2_rv32imc_wrapper.v artifact" drop_netlist=1
manifest
cp "$EXPORT/$TOP.v" "$W/keep.v"
printf 'module tampered; endmodule\n' >"$EXPORT/$TOP.v"
expect_refusal "$W/tampered.err" 2 "a routed netlist that is not the manifest's bytes refuses (exit 2)" \
  "the tampered-netlist refusal names the manifest digest" "not the manifest's sha256:$REF_SHA" run_lvs
cp "$W/keep.v" "$EXPORT/$TOP.v"

mkdir -p "$REC"
printf '{"squat.json": true}\n' >"$REC/squat.json"
# The refusal is flow/core/record_publish.sh's shared date gate, and the whole
# line is this driver's contract: the diagnostic with the status 2 appended,
# exactly as the driver's call forwards it (flow/lib.sh's die prints that
# argument). Compared whole, so a dropped or altered status fails here.
OCCUPIED="lvs.sh: records already exist in flow/core/records/$FXDATE; set RECORD_DATE to a new label (records are append-only evidence) 2"
expect_run "$W/exists.err" 2 "records already existing for the date refuse (exit 2)" run_lvs
ok_if "the occupied-date refusal is the whole diagnostic line ending in the status 2" \
  grep -Fx -- "$OCCUPIED" "$W/exists.err"
rm "$REC/squat.json"
fx_commit "date directory free again" >/dev/null 2>&1 || true

# ---- happy path with the stub klt ---------------------------------------------
REQ="$W/lvs-request.json"
JSON_DEFAULT="$REC/lvs.json"
QUOTED_FA="$W/chip\"rev"
cp -a "$FA" "$QUOTED_FA"
out="$W/ok.out"
expect_run "$out" 0 "a usable report records cleanly with a quote in the checkout path (exit 0)" \
  FA="$QUOTED_FA" STUB_REQ_COPY="$REQ" run_lvs
if [[ -s "$REQ" ]]; then
  eq "the request names the LVS schema" klt.lvs.request/1 "$(j 'd["schema"]' "$REQ")"
  eq "the request names the KLayout engine" klayout "$(j 'd["engine"]' "$REQ")"
  eq "the layout deck is the pinned asap7 extraction deck" asap7 "$(j 'd["layout"]["deck"]' "$REQ")"
  eq "the layout top is the wrapper" "$TOP" "$(j 'd["layout"]["top"]' "$REQ")"
  eq "the layout file is the wrapper GDS copied into the driver's scratch" "$TOP.gds" \
    "$(j 'd["layout"]["file"].rsplit("/", 1)[1]' "$REQ")"
  eq "the reference is a gate-level Verilog netlist" gate-level-verilog "$(j 'd["reference"]["form"]' "$REQ")"
  eq "the reference top is the wrapper" "$TOP" "$(j 'd["reference"]["top"]' "$REQ")"
  eq "the reference file is the wrapper's routed netlist copied into the driver's scratch" "$TOP.v" \
    "$(j 'd["reference"]["netlist"].rsplit("/", 1)[1]' "$REQ")"
  ok_if "the sole pin-order file is the complete quoted CDL pathname" python3 -I -c '
import json, sys
with open(sys.argv[1]) as f:
    assert json.load(f)["reference"]["pin_order_files"] == [sys.argv[2]]
' "$REQ" "$QUOTED_FA/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl"
  eq "options.finfet_bulk is decision 0005's recorded policy" "{'nmos': 'VSS', 'pmos': 'VDD'}" "$(j 'd["options"]["finfet_bulk"]' "$REQ")"
  eq "options.flatten_layout is boolean true" True "$(j 'd["options"]["flatten_layout"] is True' "$REQ")"
  eq "the request sets no other option" "['finfet_bulk', 'flatten_layout']" "$(j 'sorted(d["options"])' "$REQ")"
else
  no "the stub captured the request"
fi

if [[ -s "$REC/lvs.json" && -s "$REC/tool-versions.txt" ]]; then
  ok "the dated record and tool-versions are published"
else
  no "the dated record and tool-versions are published"
fi
eq "the record pins the checked GDS blob by sha256" "$GDS_SHA" "$(j 'd["core_flow"]["input_gds"]["sha256"]')"
eq "the report's layout hash is the committed GDS blob (the stub hashes the file the request names)" \
  "$GDS_SHA" "$(j 'd["environment"]["layout_sha256"]')"
eq "the report's reference hash is the bundle's routed netlist" "$REF_SHA" "$(j 'd["environment"]["reference_sha256"]')"
eq "the record names the par record that pins the GDS" "flow/core/records/2026-11-22/par.json" \
  "$(j 'd["core_flow"]["input_pin"]["record"]')"
eq "the record pins the routed netlist by sha256" "$REF_SHA" "$(j 'd["core_flow"]["reference"]["sha256"]')"
eq "the record carries the bundle revision exactly: an embedded newline, colon and tab survive the handoff" \
  "$BUNDLE_REV" "$(j 'd["core_flow"]["reference"]["routed_export"]["input_rev"]')"
eq "the record pins the CDL by sha256" "$CDL_SHA" "$(j 'd["core_flow"]["pin_order_source"]["sha256"]')"
eq "the report's status is carried through unfiltered" match "$(j 'd["status"]')"
eq "the report's layout path is redacted to the scratch tag" "<scratch>/work/$TOP.gds" "$(j 'd["layout"]')"
eq "the report's pin-order path is redacted to the checkout tag" \
  "<asap7-checkout>/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl" "$(j 'd["provenance"]["pin_order_sources"][0]["path"]')"
if grep -qF -- "$W" "$REC/lvs.json" || grep -qF -- "/tmp/" "$REC/lvs.json"; then
  no "the record names no host path"
else
  ok "the record names no host path"
fi
if grep -q "klt:" "$REC/tool-versions.txt" && grep -q "pinned_lvs_deck:" "$REC/tool-versions.txt" \
  && grep -q "reference:    $TOP.v  sha256:$REF_SHA" "$REC/tool-versions.txt"; then
  ok "tool-versions carries the shared klt row, the deck pin row and the reference row"
else
  no "tool-versions carries the shared klt row, the deck pin row and the reference row"
fi
if grep -q -- "power_connectivity.status=unchecked" "$out" 2>/dev/null; then
  ok "the summary names the status and the power-connectivity status"
else
  no "the summary names the status and the power-connectivity status: 'power_connectivity.status=unchecked' not in $out"
fi

# ---- append-only: a second run for the same date refuses ----------------------
expect_run "$W/again.err" 2 "a second run for the same date refuses (exit 2)" run_lvs
ok_if "the second-run refusal is the same whole diagnostic line ending in the status 2" \
  grep -Fx -- "$OCCUPIED" "$W/again.err"
rm -rf "$REC"

# ---- a report that is not the acceptance check publishes nothing -----------------
# Each knob bends one validated field; every one must exit 1, name the field,
# and leave no record behind.
bad_report() {  # <label> <pattern> <STUB_VAR=value>...
  local label="$1" pattern="$2"; shift 2
  expect_refusal "$W/bad.$NBAD.$NPASS.err" 1 "$label: refuses (exit 1)" \
    "$label: the refusal names the cause" "$pattern" "$@" run_lvs
  ok_if "$label: no record is published" test ! -e "$REC/lvs.json"
}
bad_report "a report naming another deck" "expected the pin" STUB_DECK=sha256:0000000000000000000000000000000000000000000000000000000000000000
bad_report "an inconclusive compare (no verdict)" "no verdict was reached" STUB_STATUS=inconclusive
bad_report "a report about another layout" "the checked GDS blob" STUB_LAYOUT_SHA=0000000000000000000000000000000000000000000000000000000000000000
bad_report "a report about another reference" "the routed netlist" STUB_REF_SHA=0000000000000000000000000000000000000000000000000000000000000000
bad_report "a report whose reference is not gate-level" "expected 'gate-level-verilog'" STUB_FORM=plain-element
bad_report "a report that does not echo the bulk policy" "the recorded policy" STUB_POLICY='{"nmos":"VDD","pmos":"VSS"}'
bad_report "a report that does not disclose the bulk tie" "not disclosed" STUB_NO_BULK=1
expect_run "$W/leak.err" 1 "a report leaking a host path refuses (exit 1)" STUB_LEAK=1 run_lvs
ok_if "the leaking run published no record" test ! -e "$REC/lvs.json"

# A mismatch is a usable verdict (the expected first core outcome): it publishes
# with its status carried through, not refused as inconclusive.
expect_run "$W/mismatch.out" 0 "a mismatch report is recorded (exit 0)" STUB_STATUS=mismatch run_lvs
if [[ -s "$REC/lvs.json" ]]; then
  eq "the mismatch status is carried through" mismatch "$(j 'd["status"]')"
else
  no "the mismatch report is published"
fi
rm -rf "$REC"

expect_refusal "$W/kltfail.err" 1 "a klt lvs application error refuses (exit 1)" \
  "the klt failure is reported with its message" "klt lvs failed" STUB_ERROR=1 run_lvs
ok_if "the failed klt run published no record" test ! -e "$REC/lvs.json"

# ---- a usable report after the refused ones still records ----------------------
expect_run "$W/retry.out" 0 "the same date records cleanly once the report is valid (exit 0)" run_lvs
eq "the date holds exactly the two records" "lvs.json tool-versions.txt" \
  "$(dir_entries "$REC")"

# ---- publication faults: the shared contract ----------------------------------
# A record copy that fails partway, or a record pathname another writer holds
# (issue #286), through this driver's real entry point and its stub's
# STUB_SQUAT_FILE hook: flow/core/record_publish_contract.sh.
contract_run() {  # <date> <log>: the fixture driver with a matching report, for <date>
  ( FXDATE="$1" run_lvs ) >"$2" 2>&1
}
# shellcheck source=flow/core/record_publish_contract.sh
source "$REPO/flow/core/record_publish_contract.sh"
record_publish_contract contract_run lvs.json "$FX/flow/core/records"

# Compare a committed pin and a bundle that carry the same input path and
# digest, including path characters that are also whitespace separators.
for pin_label in tab newline; do
  case "$pin_label" in
    tab) netlist_label=$'2026-12-10\ttapeout' ;;
    newline) netlist_label=$'2026-12-11\ntapeout' ;;
  esac
  NL_PATH="flow/core/records/$netlist_label/netlist.v"
  par_record=flow/core/records/2026-11-22/par.json
  python3 -I - "$GDS_SHA" "$NL_PATH" "$NL_SHA" >"$FX/$par_record" <<'PY'
import json, sys

gds_sha, nl_path, nl_sha = sys.argv[1:]
print(json.dumps({"core_flow": {
    "gds": {"sha256": gds_sha},
    "input_netlist": {"path": nl_path, "sha256": nl_sha},
}}))
PY
  fx_commit "commit par record pinning a path containing a $pin_label" "$par_record"
  manifest
  expect_run "$W/lvs-$pin_label.err" 0 "LVS accepts matching pins with a $pin_label in the input path" \
    FXDATE="2026-12-20-$pin_label" run_lvs
done

declare_stored_layout "$NL_PATH" "$NL_SHA"
FXDATE=2027-02-01-orphan
expect_refusal "$W/orphan.err" 1 "LVS refuses a stored layout without its route even with a matching old bundle" \
  "LVS identifies the missing route" "$STORE_DIR/par.json" run_lvs
ok_if "LVS publishes no stale evidence" test ! -e "$FX/flow/core/records/$FXDATE"

fx_commit "complete stored route" "$STORE_DIR/par.json"
FXDATE=2027-02-02
expect_refusal "$W/stored-old.err" 2 "LVS refuses the previous route's bundle" \
  "LVS checks the stored layout against the export" "exported against GDS" run_lvs
manifest
expect_run "$W/stored.err" 0 "LVS checks the fetched layout with the matching bundle" run_lvs
eq "LVS ran on the new bytes" "$GDS_SHA" \
  "$(j 'd["environment"]["layout_sha256"]' "$FX/flow/core/records/$FXDATE/lvs.json")"
FXDATE=2027-02-03
stored_replay_refusals LVS run_lvs

test_summary flow/core/lvs_test.sh
