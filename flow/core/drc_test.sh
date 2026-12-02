#!/usr/bin/env bash
# Self-test for flow/core/drc.sh, the core DRC driver (T1 item 3).
#
# Needs no PDK, no klt, no network and no GDS: it checks the driver's
# refusal contract (no committed GDS, no committed par record, a moved GDS
# the par pin does not name, a deck file that is not the pin, records
# already existing for the date), the klt invocation's invariants (engine
# klayout, the pinned deck by file, the decision 0012 category count, JSON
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

W="$(mktemp -d "${TMPDIR:-/tmp}/asap7-drctest.XXXXXX")" || exit 1
cleanup() { rm -rf "$W"; }
trap cleanup EXIT

# ---- fixture repository ------------------------------------------------------
BIN="$W/bin"; mkdir -p "$BIN"
cat >"$BIN/uvx" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  *--version*) echo "uvx 0.0-stub" ;;
  *py7zr.__version__*) echo "1.0-stub" ;;
  *) cat >/dev/null ;;
esac
STUB
cat >"$BIN/yosys" <<'STUB'
#!/usr/bin/env bash
echo "Yosys 0.67-stub"
STUB
cat >"$BIN/stub-klt" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "version" ]]; then
  echo "klt 0.9.0"
  exit 0
fi
if [[ "${1:-}" == "drc" ]]; then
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
chmod +x "$BIN/uvx" "$BIN/yosys" "$BIN/stub-klt"

SHA_UP=0123456789abcdef0123456789abcdef01234567
SHA_CELLS=fedcba9876543210fedcba9876543210fedcba98

FX="$W/repo"
mkdir -p "$FX/flow/core/records" "$FX/spec" "$FX/layout"
cp "$REPO/flow/lib.sh" "$REPO/flow/record_lib.py" "$FX/flow/"
cp "$REPO/flow/core/drc.sh" "$REPO/flow/core/record_publish.sh" "$REPO/flow/core/committed_gds.sh" "$FX/flow/core/"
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
- \`klt\`: release \`klayout-tools==0.9.0\` is the pinned release for DRC, LVS and the smoke flow.
- the report's \`provenance.deck.content_hash\` equal to the pinned hash:
  \`sha256:$DECK_SHA\`
EOF

fx_commit() {  # commit the fixture working tree
  git -C "$FX" add -A
  git -C "$FX" -c user.email=t@t -c user.name=t commit -q -m "$1"
}
git init -q "$FX"
fx_commit "empty fixture"

run_drc() {  # run the fixture driver with the stub klt and fixture deck
  RECORD_DATE="$FXDATE" KLT_CMD="$BIN/stub-klt" KLT_DECK_FILE="$FX/deckdir/asap7.drc" \
    PATH="$BIN:$PATH" bash "$FX/flow/core/drc.sh"
}

# expect_refusal [-F] <log> <exit> <exit-label> <label> <pattern> [VAR=value...] <command...>:
# runs the driver to <log> with the VAR=value knobs exported, and asserts it
# exits <exit>; an empty <label> skips the check that the log names <pattern>
# (-F: as a fixed string, for a message with parentheses).
expect_refusal() {
  local fixed=""
  [[ "${1:-}" != -F ]] || { fixed=-F; shift; }
  local log="$1" want="$2" exit_label="$3" label="$4" pattern="$5"; shift 5
  local kv rc=0
  (
    while [[ $# -gt 1 && "$1" == *=* ]]; do kv="$1"; export "${kv?}"; shift; done
    "$@"
  ) >"$log" 2>&1 || rc=$?
  eq "$exit_label" "$want" "$rc"
  [[ -z "$label" ]] || ok_if "$label" grep -q ${fixed:+"$fixed"} -- "$pattern" "$log"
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
expect_refusal -F "$W/nopinsha.err" 1 "a par record without core_flow.gds.sha256 refuses (exit 1)" \
  "the broken-record refusal names the missing pin and the record" \
  "cannot read core_flow.gds.sha256 from flow/core/records/2026-11-22/par.json at ${FX_REV:0:12} (a committed par.json without it is a broken record)" \
  run_drc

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
expect_refusal "$W/exists.err" 2 "records already existing for the date refuse (exit 2)" "" "" run_drc
rm "$FX/flow/core/records/$FXDATE/squat.json"
fx_commit "date directory free again"

# ---- happy path with the stub klt ---------------------------------------------
VALID_REPORT="$(python3 - "$DECK_SHA" <<'PY'
import json, sys
print(json.dumps({
    "status": "violations",
    "violation_count": 1,
    "violations": [{"rule": "V4.M4.EN.1", "description": "stub marker",
                    "bbox": {"left": 1, "bottom": 2, "right": 3, "top": 4}}],
    "coverage": {"rule_categories": ["R%d" % i for i in range(267)],
                 "layers_in_stream_without_rules": [], "rules_skipped": [],
                 "deck_scope": []},
    "provenance": {"deck": {"content_hash": "sha256:" + sys.argv[1]},
                   "klt_version": "0.9.0"},
}))
PY
)"
out="$W/ok.out"; rc=0
args="$W/drc-args"; mkdir -p "$args"
( STUB_ARGS_DIR="$args" STUB_REPORT_JSON="$VALID_REPORT" run_drc ) >"$out" 2>&1 || rc=$?
eq "a usable report records cleanly (exit 0)" 0 "$rc"
eq "klt drc receives the KLayout engine" klayout "$(cat "$args/engine" 2>/dev/null)"
eq "klt drc expects decision 0012's category count" 267 "$(cat "$args/expect-rule-categories" 2>/dev/null)"
eq "klt drc receives the JSON format" json "$(cat "$args/format" 2>/dev/null)"
eq "klt drc receives the staged copy of the fixture deck" "staged fixture deck" "$(cat "$args/deck-file" 2>/dev/null)"

REC="$FX/flow/core/records/$FXDATE/drc.json"
if [[ -s "$REC" ]] && [[ -s "$FX/flow/core/records/$FXDATE/tool-versions.txt" ]]; then
  ok "the dated record and tool-versions are published"
else
  no "the dated record and tool-versions are published"
fi
j() {  # jq-style extraction via python: j <py-expr over d>
  python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print($1)" "$REC"
}
eq "the record pins the checked GDS blob by sha256" "$GDS_SHA" \
  "$(j 'd["core_flow"]["input_gds"]["sha256"]')"
eq "the record names the par record that pins the GDS" \
  "flow/core/records/2026-11-22/par.json" "$(j 'd["core_flow"]["input_pin"]["record"]')"
eq "the report's status is carried through unfiltered" "violations" "$(j 'd["status"]')"
eq "the violation count is carried through unfiltered" "1" "$(j 'd["violation_count"]')"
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
expect_refusal "$W/again.err" 2 "a second run for the same date refuses (exit 2)" "" "" run_drc

# ---- a leaking report publishes nothing ----------------------------------------
LEAK_REPORT="${VALID_REPORT/\"status\": \"violations\"/\"status\": \"violations\", \"file\": \"/home/leak/x.gds\"}"
rm -rf "$FX/flow/core/records/$FXDATE"
fx_commit "date directory free for the leak probe" >/dev/null 2>&1 || true
expect_refusal "$W/leak.err" 1 "a report leaking a host path refuses (exit 1)" "" "" \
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
out="$W/moved.out"; rc=0
( REAL_GIT="$REAL_GIT" STUB_REPO="$FX" STUB_NEXT_REV="$NEXT_REV" STUB_GIT_LOG="$GITARGS" \
    STUB_REPORT_JSON="$VALID_REPORT" run_drc ) >"$out" 2>&1 || rc=$?
eq "a checkout advancing after the input commit is resolved records cleanly (exit 0)" 0 "$rc"
eq "the fixture checkout advanced to the later commit during the run" "$NEXT_REV" "$(git -C "$FX" rev-parse HEAD)"
eq "both GDS reads name the captured commit" 2 \
  "$(grep -c -- " $FX_HEAD:layout/cve2_top.gds\$" "$GITARGS")"
REC="$FX/flow/core/records/$FXDATE/drc.json"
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

echo "1..$((NPASS + NBAD)) pass=$NPASS fail=$NBAD"
[[ $NBAD -eq 0 ]]
