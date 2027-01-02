#!/usr/bin/env bash
# Self-test for flow/core/drc.sh, the core DRC driver (T1 item 3).
#
# Needs no PDK, no klt, no network and no GDS: it checks the driver's
# refusal contract (no committed GDS, no committed par record, a moved GDS
# the par pin does not name, a deck file that is not the pin, records
# already existing for the date), the klt invocation's invariants (engine
# klayout, the pinned deck by file, the decision 0026 category count, JSON
# output), and the staging + publication invariants in a scratch fixture
# repository with a stubbed klt (record published with the input pins
# written, redaction of host paths before anything is published, the
# append-only refusal on a second run, and nothing of a failed publication
# left behind when a record copy fails partway or another writer holds a
# record pathname), and that a checkout advancing after the input commit is
# resolved leaves the record bound to that commit's GDS.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and
# this script makes no claim about any design.
#
# usage: flow/core/drc_test.sh
# Exit status: 0 every case passed; 1 a case failed.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$REPO/flow/core/test_result.sh"
# shellcheck source=flow/core/core_test_lib.sh
source "$REPO/flow/core/core_test_lib.sh"

W="$(mktemp -d "${TMPDIR:-/tmp}/asap7-drctest.XXXXXX")" || exit 1
cleanup() { rm -rf "$W"; }
trap cleanup EXIT

# ---- fixture repository ------------------------------------------------------
BIN="$W/bin"
write_tool_stubs
cat >"$BIN/stub-klt" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == artifact ]]; then exec "$(dirname "$0")/stub-artifact" "$@"; fi
if [[ "${1:-}" == "version" ]]; then
  echo "klt 0.10.18"
  exit 0
fi
if [[ "${1:-}" == "drc" ]]; then
  if [[ -n "${STUB_LAYOUT_COPY:-}" ]]; then cp "${!#}" "$STUB_LAYOUT_COPY"; fi
  if [[ -n "${STUB_ARGS_DIR:-}" ]]; then
    shift
    while (( $# >= 2 )); do
      case "$1" in
        --engine|--expect-rule-categories|--format)
          value=$2 ;;
        --deck-file)
          # The driver removes its scratch tree on exit. Check the staged copy now.
          if [[ "$2" -ef ../deck/asap7.drc ]] && cmp -s -- "$2" "$KLT_DECK_FILE"; then
            value="staged fixture deck"
          else
            value="unexpected deck at $2"
          fi
          ;;
        *) shift; continue ;;
      esac
      printf '%s\n' "$value" >"$STUB_ARGS_DIR/${1#--}"
      shift 2
    done
  fi
  if [[ -n "${STUB_SQUAT_FILE:-}" ]]; then
    mkdir -p -- "$(dirname -- "$STUB_SQUAT_FILE")"
    printf '%s' "${STUB_SQUAT_CONTENT:-}" >"$STUB_SQUAT_FILE"
  fi
  printf '%s\n' "${STUB_REPORT_JSON:-}"
  exit "${STUB_KLT_RC:-0}"
fi
exit 2
STUB
chmod +x "$BIN/stub-klt"

SHA_UP=0123456789abcdef0123456789abcdef01234567
SHA_CELLS=fedcba9876543210fedcba9876543210fedcba98

FX="$W/repo"
mkdir -p "$FX/flow/core/records" "$FX/spec" "$FX/layout"
cp "$REPO/flow/lib.sh" "$REPO/flow/record_lib.py" "$FX/flow/"
cp "$REPO/flow/core/drc.sh" "$REPO/flow/core/record_publish.sh" "$REPO/flow/core/committed_gds.sh" "$REPO/flow/core/artifacts.py" "$FX/flow/core/"
chmod +x "$FX/flow/core/drc.sh"
cat >"$FX/spec/pdk-bringup.md" <<EOF
| Upstream repo | fake $SHA_UP |
| Cell library | fake $SHA_CELLS |
EOF

# The fixture deck file and the spec that pins it by hash.
mkdir -p "$FX/deckdir"
printf '# fixture asap7 deck\n' >"$FX/deckdir/asap7.drc"
DECK_SHA="$(sha256sum "$FX/deckdir/asap7.drc" | cut -d' ' -f1)"
cat >"$FX/spec/core.md" <<EOF
- \`klt\`: release \`klayout-tools==0.10.18\` is the pinned release for DRC, LVS and the smoke flow.
- the report's \`provenance.deck.content_hash\` equal to the pinned hash:
  \`sha256:$DECK_SHA\`
  (272 categories)
EOF

git init -q "$FX"
fx_commit "empty fixture"

run_drc() {  # run the fixture driver with the stub klt and fixture deck
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" KLT_DECK_FILE="$FX/deckdir/asap7.drc" \
    PATH="$BIN:$PATH" bash "$FX/flow/core/drc.sh"
}

# ---- refusals (nothing written) ----------------------------------------------
FXDATE=2026-11-24
expect_refusal "$W/nogds.err" 2 "no committed GDS refuses (exit 2)" \
  "no-GDS refusal names the missing blob" "no committed HEAD:layout/cve2_top.gds" run_drc

printf 'fixture-gds-v1' >"$FX/layout/cve2_top.gds"
fx_commit "GDS but no par record"
expect_refusal "$W/nopar.err" 2 "no committed par record refuses (exit 2)" \
  "no-par refusal names the missing pin" "nothing pins the GDS" run_drc

GDS_SHA="$(sha256sum "$FX/layout/cve2_top.gds" | cut -d' ' -f1)"
mkdir -p "$FX/flow/core/records/2026-11-22"
cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"not-the-blob-sha"}}}
EOF
fx_commit "par record pinning a different GDS"
expect_refusal "$W/pinmove.err" 1 "a GDS the par pin does not name refuses (exit 1)" \
  "moved-input refusal names the pin mismatch" "input pin mismatch" run_drc

# A par record that pins no GDS digest is a broken record, refused before
# anything runs; the refusal names the one pin this driver reads.
cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds"}}}
EOF
fx_commit "par record without the GDS digest"
FX_REV="$(git -C "$FX" rev-parse HEAD)"
mkdir -p "$W/nopinsha.args"
expect_refusal -F "$W/nopinsha.err" 1 "a par record without core_flow.gds.sha256 refuses (exit 1)" \
  "the broken-record refusal names the missing pin and the record" \
  "cannot read core_flow.gds.sha256 from flow/core/records/2026-11-22/par.json at ${FX_REV:0:12} (a committed par.json without it is a broken record)" \
  STUB_ARGS_DIR="$W/nopinsha.args" run_drc
eq "the broken-record refusal comes before klt drc runs" "" "$(ls -A "$W/nopinsha.args")"

cat >"$FX/flow/core/records/2026-11-22/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"$GDS_SHA"}}}
EOF
fx_commit "par record pinning the fixture GDS"

expect_refusal "$W/wrongdeck.err" 1 "a deck file that is not the pin refuses (exit 1)" \
  "wrong-deck refusal names the pin" "not the pin" \
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" KLT_DECK_FILE="$FX/spec/core.md" PATH="$BIN:$PATH" \
  bash "$FX/flow/core/drc.sh"

mkdir -p "$FX/flow/core/records/$FXDATE"
printf '{"squat.json": true}\n' >"$FX/flow/core/records/$FXDATE/squat.json"
fx_commit "records already exist for the date"
# The refusal is flow/core/record_publish.sh's shared date gate, and the whole
# line is this driver's contract: the diagnostic with the status 2 appended,
# exactly as the driver's call forwards it (flow/lib.sh's die prints that
# argument). Compared whole, so a dropped or altered status fails here.
OCCUPIED="drc.sh: records already exist in flow/core/records/$FXDATE; set RECORD_DATE to a new label (records are append-only evidence) 2"
expect_run "$W/exists.err" 2 "records already existing for the date refuse (exit 2)" run_drc
ok_if "the occupied-date refusal is the whole diagnostic line ending in the status 2" \
  grep -Fx -- "$OCCUPIED" "$W/exists.err"
rm "$FX/flow/core/records/$FXDATE/squat.json"
fx_commit "date directory free again"

# ---- happy path with the stub klt ---------------------------------------------
VALID_REPORT="$(python3 - "$DECK_SHA" "$GDS_SHA" <<'PY'
import json, sys
print(json.dumps({
    "status": "violations",
    "engine": "klayout",
    "violation_count": 1,
    "violations": [{"rule": "V4.M4.EN.1", "description": "stub marker",
                    "bbox": {"left": 1, "bottom": 2, "right": 3, "top": 4}}],
    "coverage_assertion": {"kind": "expected_rule_categories", "expected": 272,
                           "observed": 272, "satisfied": True},
    "coverage": {"known": True, "nothing_checked": False,
                 "rule_categories": ["R%d" % i for i in range(272)],
                 "layers_in_stream_without_rules": [], "rules_skipped": [],
                 "deck_scope": []},
    "provenance": {"deck": {"content_hash": "sha256:" + sys.argv[1]},
                   "input": {"content_hash": "sha256:" + sys.argv[2], "role": "layout"},
                   "klt_version": "0.10.18"},
}))
PY
)"
# A fresh run must use the current deck even when it finds violations.
expect_refusal "$W/report-deck.err" 1 "DRC refuses violations from another deck" \
  "DRC identifies the wrong report deck" "provenance.deck.content_hash" \
  STUB_REPORT_JSON="${VALID_REPORT/$DECK_SHA/$(printf '%064d' 0)}" run_drc
expect_refusal "$W/false-clean.err" 1 "DRC refuses a clean claim with a marker" \
  "DRC identifies the inconsistent result" "zero violations" \
  STUB_REPORT_JSON="${VALID_REPORT/violations/clean}" run_drc
ok_if "neither invalid report was published" test ! -e "$FX/flow/core/records/$FXDATE/drc.json"

args="$W/drc-args"; mkdir -p "$args"
expect_run "$W/ok.out" 0 "a usable report records cleanly (exit 0)" \
  STUB_ARGS_DIR="$args" STUB_REPORT_JSON="$VALID_REPORT" run_drc
eq "klt drc receives the KLayout engine" klayout "$(cat "$args/engine" 2>/dev/null)"
eq "klt drc expects decision 0026's category count" 272 "$(cat "$args/expect-rule-categories" 2>/dev/null)"
eq "klt drc receives the JSON format" json "$(cat "$args/format" 2>/dev/null)"
eq "klt drc receives the staged copy of the fixture deck" "staged fixture deck" "$(cat "$args/deck-file" 2>/dev/null)"

REC="$FX/flow/core/records/$FXDATE/drc.json"
if [[ -s "$REC" ]] && [[ -s "$FX/flow/core/records/$FXDATE/tool-versions.txt" ]]; then
  ok "the dated record and tool-versions are published"
else
  no "the dated record and tool-versions are published"
fi
JSON_DEFAULT="$REC"
eq "the record pins the checked GDS blob by sha256" "$GDS_SHA" \
  "$(j 'd["core_flow"]["input_gds"]["sha256"]')"
eq "the record names the par record that pins the GDS" \
  "flow/core/records/2026-11-22/par.json" "$(j 'd["core_flow"]["input_pin"]["record"]')"
eq "the report's status is carried through unfiltered" "violations" "$(j 'd["status"]')"
eq "the violation count is carried through unfiltered" "1" "$(j 'd["violation_count"]')"
eq "new violations await disposition against this report" "True" \
  "$(j '"pending review against this report" in d["core_flow"]["note"]')"
TV="$FX/flow/core/records/$FXDATE/tool-versions.txt"
if grep -q "klt:" "$TV" && grep -q "pinned_drc_deck:" "$TV"; then
  ok "tool-versions carries the shared klt row and the deck pin row"
else
  no "tool-versions carries the shared klt row and the deck pin row"
fi
eq "tool-versions records the spec upstream asap7 pin" "$SHA_UP" \
  "$(sed -n 's/^asap7:[[:space:]]\{1,\}//p' "$TV")"
eq "tool-versions records the spec asap7sc7p5t_28 pin" "$SHA_CELLS" \
  "$(sed -n 's/^asap7sc7p5t_28:[[:space:]]\{1,\}//p' "$TV")"

# ---- append-only: a second run for the same date refuses ----------------------
expect_run "$W/again.err" 2 "a second run for the same date refuses (exit 2)" run_drc
ok_if "the second-run refusal is the same whole diagnostic line ending in the status 2" \
  grep -Fx -- "$OCCUPIED" "$W/again.err"

# ---- a leaking report publishes nothing ----------------------------------------
LEAK_REPORT="${VALID_REPORT/\"status\": \"violations\"/\"status\": \"violations\", \"file\": \"/home/leak/x.gds\"}"
rm -rf "$FX/flow/core/records/$FXDATE"
fx_commit "date directory free for the leak probe" >/dev/null 2>&1 || true
expect_run "$W/leak.err" 1 "a report leaking a host path refuses (exit 1)" \
  STUB_REPORT_JSON="$LEAK_REPORT" run_drc
ok_if "the leaking run published no record" test ! -e "$FX/flow/core/records/$FXDATE/drc.json"

# ---- publication faults: the shared contract ----------------------------------
# A record copy that fails partway, or a record pathname another writer holds
# (issue #286), through this driver's real entry point:
# flow/core/record_publish_contract.sh.
contract_run() {  # <date> <log>: the fixture driver with the valid report, for <date>
  ( FXDATE="$1" STUB_REPORT_JSON="$VALID_REPORT" run_drc ) >"$2" 2>&1
}
# shellcheck source=flow/core/record_publish_contract.sh
source "$REPO/flow/core/record_publish_contract.sh"
record_publish_contract contract_run drc.json "$FX/flow/core/records"

# ---- a checkout that advances mid-run (issue #309) -----------------------------
# Two commits each hold a different GDS and a routing record pinning it. The
# checkout advances to the second right after the driver resolves its input
# commit -- a `git` on PATH that detaches the fixture once, after the driver's
# revision read, the technique of flow/core/par_test.sh -- so the driver must
# take the GDS from the commit it resolved: a driver reading HEAD again would
# check the later layout against the earlier routing record and refuse with
# a pin mismatch no input has. Every fixture git call is logged to assert
# both GDS reads name the captured commit.
rm -rf "$FX/flow/core/records/$FXDATE"
fx_commit "date directory free for the moving-checkout case" >/dev/null 2>&1 || true
FX_HEAD="$(git -C "$FX" rev-parse HEAD)"
printf '%s' 'fixture-gds-v2' >"$FX/layout/cve2_top.gds"
GDS2_SHA="$(sha256sum "$FX/layout/cve2_top.gds" | cut -d' ' -f1)"
mkdir -p "$FX/flow/core/records/2026-11-23"
cat >"$FX/flow/core/records/2026-11-23/par.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"$GDS2_SHA"}}}
EOF
fx_commit "re-routed layout with the par record pinning it"
NEXT_REV="$(git -C "$FX" rev-parse HEAD)"
git -C "$FX" checkout -q --detach "$FX_HEAD"
REAL_GIT="$(command -v git)"
cat >"$BIN/git" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ ${2:-} == "$STUB_REPO" ]]; then printf '%s\n' "$*" >>"$STUB_GIT_LOG"; fi
"$REAL_GIT" "$@"
if [[ ${2:-} == "$STUB_REPO" && ! -e "$0.moved" ]]; then
  case "${3:-}:${4:-}:${5:-}" in
    rev-parse:--verify:HEAD^{commit})
      "$REAL_GIT" -C "$STUB_REPO" checkout -q --detach "$STUB_NEXT_REV"
      touch "$0.moved" ;;
  esac
fi
STUB
chmod +x "$BIN/git"
GITARGS="$W/moved.gitargs"; : >"$GITARGS"
expect_run "$W/moved.out" 0 \
  "a checkout advancing after the input commit is resolved records cleanly (exit 0)" \
  REAL_GIT="$REAL_GIT" STUB_REPO="$FX" STUB_NEXT_REV="$NEXT_REV" STUB_GIT_LOG="$GITARGS" \
  STUB_REPORT_JSON="$VALID_REPORT" run_drc
eq "the fixture checkout advanced to the later commit during the run" "$NEXT_REV" "$(git -C "$FX" rev-parse HEAD)"
eq "both GDS reads name the captured commit" 2 \
  "$(grep -c -- " $FX_HEAD:layout/cve2_top.gds\$" "$GITARGS")"
JSON_DEFAULT="$FX/flow/core/records/$FXDATE/drc.json"
AT="$(j 'd["core_flow"]["input_pin"]["at_commit"]')"
GDS_REC="$(j 'd["core_flow"]["input_gds"]["sha256"]')"
eq "the record names the commit resolved before the checkout advanced" "${FX_HEAD:0:12}" "$AT"
eq "the record's GDS digest is the resolved commit's layout" "$GDS_SHA" "$GDS_REC"
eq "the record names the resolved commit's routing record" "flow/core/records/2026-11-22/par.json" \
  "$(j 'd["core_flow"]["input_pin"]["record"]')"
if [[ -n "$AT" ]] \
  && [[ "$(git -C "$FX" show "$AT:layout/cve2_top.gds" | sha256sum | cut -d' ' -f1)" == "$GDS_REC" ]]; then
  ok "the recorded digest matches the GDS blob at the recorded commit"
else
  no "the recorded digest matches the GDS blob at the recorded commit"
fi
rm -f "$BIN/git" "$BIN/git.moved"

TRACKED_SHA="$GDS_SHA"
declare_stored_layout flow/core/records/2026-11-20/netlist.v "$(printf '%064d' 1)"
FXDATE=2027-02-01-orphan
expect_refusal "$W/orphan.err" 1 "DRC refuses a stored layout without its route" \
  "DRC identifies the missing route" "$STORE_DIR/par.json" \
  STUB_REPORT_JSON="${VALID_REPORT/$TRACKED_SHA/$GDS2_SHA}" STUB_LAYOUT_COPY="$W/stale.gds" run_drc
ok_if "DRC never checks the old layout" test ! -e "$W/stale.gds"
ok_if "DRC publishes no stale evidence" test ! -e "$FX/flow/core/records/$FXDATE"

fx_commit "complete stored route" "$STORE_DIR/par.json"
FXDATE=2027-02-02
export STUB_REPORT_JSON="${VALID_REPORT/$TRACKED_SHA/$GDS_SHA}"
expect_run "$W/stored.err" 0 "DRC checks the stored route" STUB_LAYOUT_COPY="$W/checked.gds" run_drc
ok_if "DRC opened the new bytes" cmp -s "$W/checked.gds" "$BIN/store.gds"
eq "DRC records the new digest" "$GDS_SHA" \
  "$(j 'd["core_flow"]["input_gds"]["sha256"]' "$FX/flow/core/records/$FXDATE/drc.json")"
eq "DRC verified and fetched the entry" "verify get " "$(tr '\n' ' ' <"$BIN/artifact.calls")"
FXDATE=2027-02-03
expect_refusal "$W/old-report.err" 1 "DRC refuses a report for the previous layout" \
  "refusal identifies the report input" "provenance.input.content_hash" STUB_REPORT_JSON="$VALID_REPORT" run_drc
ok_if "DRC publishes no stale report" test ! -e "$FX/flow/core/records/$FXDATE"
stored_replay_refusals DRC run_drc

test_summary flow/core/drc_test.sh
