#!/usr/bin/env bash
# Self-test for the shared helpers in flow/lib.sh: the label-anchored,
# fail-closed pin reads, the synthesized-netlist locator, the shared
# provenance-row head of the flow tool-versions.txt records, the
# record-selection rule behind synth.sh --check, and extract_rvt_liberty's
# counted fail-closed guard -- plus the record redaction plumbing: the
# leak guard, the substitution order behind flow/*/records/, and the
# scrub of the tool-binary field klt records on every `--engine klayout` run.
#
# Needs no PDK checkout, no klt and no network: every case is either a read of
# this repo's own spec/ or flow/ scripts, a read of a crafted spec/ or
# records/ tree in a scratch directory, or a run of a helper over crafted
# scratch files with its tool asks stubbed.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and this
# script makes no claim about any design -- it only checks how a pin is read
# and how a record directory is selected.
#
# usage: flow/lib_test.sh
# Exit status: 0 every case passed; 1 a case failed.
#
# shellcheck disable=SC2016  # the single-quoted bodies below are literal on
# purpose: they are `bash -c` programs run in a fresh shell, and crafted spec
# prose that must keep its own backticks and $-free text unexpanded.
set -uo pipefail

SELF_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$SELF_REPO/flow/core/test_result.sh"

# Run one helper in a fresh bash with REPO pointed at $1, as the flow scripts
# call it: set -euo pipefail, plain assignment, `|| exit 1`. Prints the value on
# stdout; returns the exit status the flow script would take.
read_pin() {  # repo expr
  local repo="$1"; shift
  env -u KLT_CMD bash -c '
    set -euo pipefail
    REPO="$1"
    source "$REPO_LIB"
    V="$(eval "$2")" || exit 1
    printf "%s\n" "$V"
  ' _ "$repo" "$1"
}
export REPO_LIB="$SELF_REPO/flow/lib.sh"

# One scratch root, created here in the parent shell: every scratch directory
# the suite makes is mktemp -d'd inside it, and the trap removes just the
# root. A command substitution runs in a subshell, so a path registered there
# never reaches this shell's array -- the per-path registration array the
# helpers used to feed was dead code (#149): every subshell-created dir
# survived the run. A parent-owned root makes the subshell depth of a call
# site irrelevant. #199 finished the sweep: the record, four-root, netlist
# and stub fixtures that still allocated outside the root moved under it,
# and the dead FAKES appends went away.
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/asap7-libtest.XXXXXX")" || exit 1
cleanup() { rm -rf "$SCRATCH"; }
trap cleanup EXIT

# A scratch repo holding only the two spec files the helpers read.
fake_repo() {  # core-md-body
  local d; d="$(mktemp -d "$SCRATCH/repo.XXXXXX")"
  mkdir -p "$d/spec"
  printf '%s\n' "$1" >"$d/spec/core.md"
  cp "$SELF_REPO/spec/pdk-bringup.md" "$d/spec/pdk-bringup.md"
  printf '%s' "$d"
}

echo "# 1. the real spec reads the pins of record"
eq "spec_klt_pin is the flow pin"      "klayout-tools==0.10.0" "$(read_pin "$SELF_REPO" 'spec_klt_pin')"
eq "PIN_DECK is the pinned DRC deck" \
  "sha256:82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f" \
  "$(read_pin "$SELF_REPO" "spec_pin 'equal to the pinned hash' 'sha256:[0-9a-f]\{64\}' 1")"
eq "PIN_LVS_DECK is the pinned LVS deck" \
  "sha256:5c58a50e5f6a9099810b3fde37eaa8d93b0897653cb6597a831baac1f5ebee76" \
  "$(read_pin "$SELF_REPO" "spec_pin 'pinned LVS deck hash' 'sha256:[0-9a-f]\{64\}' 1")"
eq "spec_sha reads the upstream asap7 pin" \
  "d24f8b857ff74cf5b21ab18a7e1b11a3954c449b" "$(read_pin "$SELF_REPO" "spec_sha 'Upstream repo'")"

echo
echo "# 2. a label that does not match fails closed (never an empty pin)"
# A negative case must assert *why* the read refused, not just rc != 0 with
# empty stdout: bash's own "command not found" also produces that, so a
# renamed or missing helper used to read as a pass (#149). Capture the
# combined output and grep for the helper's die text -- the idiom
# expect_counted_die already uses for extract_rvt_liberty below.
expect_refusal() {  # label expr die-text [repo]
  local label="$1" expr="$2" want="$3" repo="${4:-$SELF_REPO}" got rc
  got="$(read_pin "$repo" "$expr" 2>&1)"; rc=$?
  if [[ $rc -ne 0 ]] && grep -qF -- "$want" <<<"$got"; then
    ok "$label"
  else
    no "$label: rc=$rc, output '$got'"
  fi
}
expect_refusal "no such label dies with the no-match refusal" \
  "spec_pin 'no such label in the spec' 'klayout-tools==[0-9][0-9.]*'" \
  'spec/core.md: no match for /klayout-tools==[0-9][0-9.]*/ on or within 0 line(s) below "no such label in the spec"'
expect_refusal "a match outside the label window dies with the same refusal" \
  "spec_pin 'equal to the pinned hash' 'sha256:[0-9a-f]\{64\}' 0" \
  'spec/core.md: no match for /sha256:[0-9a-f]\{64\}/ on or within 0 line(s) below "equal to the pinned hash"'
expect_refusal "an unmatched row label dies with the spec_sha refusal" \
  "spec_sha 'No Such Row'" \
  'spec/pdk-bringup.md: no 40-hex sha on a row starting "| No Such Row"'

echo
echo "# 3. the pin survives a reorder of the spec paragraph (the point of the change)"
# The hazard: spec/core.md states the flow pin (0.10.0) and the signoff pin
# (0.8.0) two lines apart in one paragraph. `head -1` picks whichever is written
# first, so swapping two prose sentences silently repins DRC, LVS and the smoke
# flow. The label is attached to the flow pin, so the anchored read does not care.
SWAPPED="$(fake_repo '## PDK and tools (pinned)

- `klt signoff` stays at `klayout-tools==0.8.0` (decision 0008).
- `klt`: release `klayout-tools==0.10.0` is the pinned release for DRC, LVS and the smoke flow
  (decision 0022).')"
eq "reordered pins: anchored read still gets 0.10.0" \
  "klayout-tools==0.10.0" "$(read_pin "$SWAPPED" 'spec_klt_pin')"
eq "reordered pins: the old head -1 read would have got 0.8.0 (contrast only)" \
  "klayout-tools==0.8.0" \
  "$(grep -o 'klayout-tools==[0-9][0-9.]*' "$SWAPPED/spec/core.md" | head -1)"

# Same hazard for PIN_DECK: a superseded deck hash written out in full above the
# pinned one. Today spec/core.md is safe only because the superseded 0005 and
# 0012 hashes are written truncated.
SUPERSEDED="$(fake_repo '## DRC / LVS acceptance

- Decision 0005 pinned
  `sha256:08dba3ee00000000000000000000000000000000000000000000000000000000`
  (263 categories), superseded.
- Decision 0012 pinned
  `sha256:14f146f02cd731de3e0b59452eadfdab9c2c947724a219a1002a31b5e0f12d13`
  (267 categories), superseded.
- The report`s `provenance.deck.content_hash` equal to the pinned hash:
  `sha256:82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f`
  (272 categories; decision 0022).')"
eq "superseded hash above the pin: anchored read still gets the pin" \
  "sha256:82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f" \
  "$(read_pin "$SUPERSEDED" "spec_pin 'equal to the pinned hash' 'sha256:[0-9a-f]\{64\}' 1")"
eq "superseded hash above the pin: the old head -1 read would have gated on it (contrast only)" \
  "sha256:08dba3ee00000000000000000000000000000000000000000000000000000000" \
  "$(grep -o 'sha256:[0-9a-f]\{64\}' "$SUPERSEDED/spec/core.md" | head -1)"

echo
echo "# 4. klt_cmd builds one KLT array, KLT_CMD overrides it"
eq "default is the pinned release through uvx --quiet" \
  "uvx|--quiet|--from|klayout-tools==0.10.0|klt" \
  "$(env -u KLT_CMD bash -c 'set -euo pipefail; source "$REPO_LIB"
                             klt_cmd klayout-tools==0.10.0
                             IFS="|"; printf "%s\n" "${KLT[*]}"')"
eq "KLT_CMD overrides the whole command" \
  "my-klt|--flag" \
  "$(KLT_CMD='my-klt --flag' bash -c 'set -euo pipefail; source "$REPO_LIB"
                                      klt_cmd klayout-tools==0.10.0
                                      IFS="|"; printf "%s\n" "${KLT[*]}"')"

echo
echo "# 5. record_leak_guard: the post-write host-path check every core record must pass"

# A scratch record directory whose files are the given name=content pairs.
recdir() {  # [name=content]...
  local d kv
  d="$(mktemp -d "$SCRATCH/rec.XXXXXX")"
  for kv in "$@"; do printf '%s\n' "${kv#*=}" >"$d/${kv%%=*}"; done
  printf '%s\n' "$d"
}

# Run record_leak_guard on <dir> in a fresh shell, as the flow scripts call it,
# checking its exit status and any required (or, after --not, forbidden) output
# substrings.
guard_case() {  # label want-rc dir [must-match... [--not forbid-match...]]
  local label="$1" want="$2" dir="$3" rc=0 out forbid=0 arg
  shift 3
  out="$(bash -c 'set -euo pipefail; REPO="$1"; source "$REPO_LIB"; record_leak_guard "$2"' \
    _ "$SELF_REPO" "$dir" 2>&1)" || rc=$?
  if [[ "$rc" -ne "$want" ]]; then
    no "$label: want rc=$want, got rc=$rc out='${out:0:80}'"
    return
  fi
  for arg in "$@"; do
    if [[ "$arg" == --not ]]; then
      forbid=1
      continue
    fi
    if [[ $forbid -eq 0 ]]; then
      if ! grep -qF -- "$arg" <<<"$out"; then
        no "$label: missing '$arg' in rc=$rc out='${out:0:80}'"
        return
      fi
    else
      if grep -qF -- "$arg" <<<"$out"; then
        no "$label: unexpected '$arg' in rc=$rc out='${out:0:80}'"
        return
      fi
    fi
  done
  ok "$label"
}

CLEAN='{"step":"synth","predicted":true}'

guard_case "clean *.json, no tool-versions.txt (ff_simple_check.sh's real shape): passes" \
  0 "$(recdir "synth.json=$CLEAN")"

for root in /home/ /tmp/ /Users/ /root/; do
  guard_case "planted $root dies naming the file" \
    1 "$(recdir "synth.json={\"tool\":\"$root bin/tool\"}")" \
    'synth.json' 'leaks an absolute host path'
done

guard_case "clean *.json + clean tool-versions.txt: passes" \
  0 "$(recdir "synth.json=$CLEAN" "tool-versions.txt=klt: klayout-tools==0.10.0")"

guard_case "leaking tool-versions.txt beside a clean record dies, naming it" \
  1 "$(recdir "synth.json=$CLEAN" "tool-versions.txt=iverilog: /home/ubuntu/bin/iverilog")" \
  'tool-versions.txt' 'leaks an absolute host path'

# The guard reads bytes, not JSON structure: a path inside a nested array dies.
guard_case "host path only inside a nested array dies" \
  1 "$(recdir 'synth.json={"a":["clean",{"b":["/Users/ops/x"]},["/root/y"]]}')"

# Fails closed: no *.json at all -- including when a tool-versions.txt exists.
guard_case "a record dir holding only tool-versions.txt dies with its own reason" \
  1 "$(recdir "tool-versions.txt=klt: klayout-tools==0.10.0")" \
  'no *.json record' --not 'leaks an absolute host path'

guard_case "an empty record dir dies too" 1 "$(recdir)"

# Fails closed: a candidate grep cannot read dies rather than passing (grep
# exits 2; note this case assumes a non-root runner, as chmod 000 is a no-op
# for root).
d="$(recdir "synth.json=$CLEAN")"
chmod 000 "$d/synth.json"
guard_case "an unreadable record dies with its own reason (grep exit 2)" \
  1 "$d" 'grep failed' --not 'leaks an absolute host path'

echo
echo "# 6. record_write: direct-argument redaction across 3-, 4- and 5-root drivers"

FH="$(mktemp -d "$SCRATCH/home.XXXXXX")"
FS="$(mktemp -d "$SCRATCH/scratch.XXXXXX")"
FR="$(mktemp -d "$SCRATCH/repo.XXXXXX")"
FOUT="$(mktemp -d "$SCRATCH/out.XXXXXX")"
FA="$FH/asap7"  # the checkout normally lives under the operator's home
FE="$FR/export"  # an LVS routed export may live under the repository root

# Build valid JSON input with Python's encoder so quotes and special characters
# in paths reach record_write intact, then run the production write helper.
write_fixture() {  # dest json-payload [record_write root args...]
  local dest="$1" payload="$2"; shift 2
  bash -c 'set -euo pipefail
    REPO="$1"; DEST="$2"; PAYLOAD="$3"; shift 3
    source "$REPO_LIB"
    printf "%s\n" "$PAYLOAD" | record_write "$DEST" "$@"
  ' _ "$SELF_REPO" "$dest" "$payload" "$@"
}

json_obj() {  # key value [key value]... -> JSON object on stdout
  python3 -I - "$@" <<'PY'
import json, sys
it = iter(sys.argv[1:])
print(json.dumps(dict(zip(it, it))))
PY
}

# Four-root ordinary fixture (smoke, synth, ff_simple_check, par): byte-identical
# JSON output (indent=2, sorted keys, trailing newline), checkout under home
# tagged <asap7-checkout>, never <home>/asap7.
ORD_IN="$(json_obj liberty "$FA/LIB/x.lib" scratch "$FS/w" repo "$FR/flow" home "$FH/.cache")"
write_fixture "$FOUT/synth.json" "$ORD_IN" --scratch "$FS" --asap7 "$FA" --repo "$FR" --home "$FH" \
  || no "ordinary 4-root record_write exited non-zero"
cat >"$FS/expected-ordinary.json" <<'JSON'
{
  "home": "<home>/.cache",
  "liberty": "<asap7-checkout>/LIB/x.lib",
  "repo": "<repo>/flow",
  "scratch": "<scratch>/w"
}
JSON
ok_if "ordinary 4-root fixture produces byte-identical JSON (including trailing newline)" \
  cmp -s "$FS/expected-ordinary.json" "$FOUT/synth.json"
eq "checkout under home: tagged <asap7-checkout>" "1" "$(grep -c '<asap7-checkout>' "$FOUT/synth.json")"
eq "checkout path not mis-tagged <home>/asap7" "0" "$(grep -c '<home>/asap7' "$FOUT/synth.json" || true)"
eq "no host root anywhere in the redacted record" "0" "$(grep -cE '/home/|/tmp/|/Users/|/root/' "$FOUT/synth.json")"

# Canonical order lives in flow/record_lib.py: even if flags arrive with --home
# before --asap7, <asap7-checkout> still wins over <home>.
write_fixture "$FOUT/reordered.json" "$ORD_IN" --home "$FH" --repo "$FR" --asap7 "$FA" --scratch "$FS" \
  || no "reordered-flag record_write exited non-zero"
ok_if "canonical replacement order holds regardless of flag order" \
  cmp -s "$FS/expected-ordinary.json" "$FOUT/reordered.json"

# Unusual checkout names that broke the old subs.json file: '=' split at the
# first equals sign; '"' broke shell-interpolated JSON decoding.
A_EQ="/fixture/chip=rev"
EQ_IN="$(json_obj lef "$A_EQ/cell.lef")"
if write_fixture "$FOUT/eq.json" "$EQ_IN" --scratch "$FS" --asap7 "$A_EQ" --repo "$FR" --home "$FH"; then
  eq "checkout containing '=' redacts to <asap7-checkout>/cell.lef" \
    "<asap7-checkout>/cell.lef" \
    "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["lef"])' "$FOUT/eq.json")"
else
  no "checkout containing '=' failed record_write"
fi

A_QUOTE='/fixture/chip"rev'
QUOTE_IN="$(json_obj lef "$A_QUOTE/cell.lef")"
if write_fixture "$FOUT/quote.json" "$QUOTE_IN" --scratch "$FS" --asap7 "$A_QUOTE" --repo "$FR" --home "$FH"; then
  eq 'checkout containing double quote redacts to <asap7-checkout>/cell.lef' \
    "<asap7-checkout>/cell.lef" \
    "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["lef"])' "$FOUT/quote.json")"
else
  no 'checkout containing double quote failed record_write'
fi

# Three-root fixture (DRC: scratch, repo, home): omits --asap7 and --routed-export,
# redacts all three roots and preserves unrelated text.
DRC_IN="$(json_obj scratch "$FS/drc.out" repo "$FR/layout/cve2_top.gds" home "$FH/.klt" note "unrelated clean text")"
if write_fixture "$FOUT/drc.json" "$DRC_IN" --scratch "$FS" --repo "$FR" --home "$FH"; then
  eq "DRC 3-root fixture redacts scratch, repo and home and preserves unrelated text" \
    "<scratch>/drc.out|<repo>/layout/cve2_top.gds|<home>/.klt|unrelated clean text" \
    "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("|".join([d["scratch"],d["repo"],d["home"],d["note"]]))' "$FOUT/drc.json")"
  eq "DRC 3-root record leaks no host root" "0" "$(grep -cE '/home/|/tmp/|/Users/|/root/' "$FOUT/drc.json")"
else
  no "DRC 3-root fixture failed record_write"
fi

# Empty optional roots must be omitted from the replacement loop so "" never
# inserts tags throughout unrelated text.
if write_fixture "$FOUT/drc-empty-opt.json" "$DRC_IN" --scratch "$FS" --asap7 "" --routed-export "" --repo "$FR" --home "$FH"; then
  ok_if "empty optional roots produce the same output as omitted optional roots" \
    cmp -s "$FOUT/drc.json" "$FOUT/drc-empty-opt.json"
else
  no "record_write with empty optional roots failed"
fi

# The tool-binary field. Every `--engine klayout` report records
# environment.klayout_binary as an absolute host path at the pinned klt
# (klayout-tools #5844: 0.9.2 recorded it only for an explicit override, 0.10.0
# records the PATH-resolved path on every run), and `klt env-provenance
# lint-envelope` fails flow/smoke/run.sh on the bare path (exit 3). klt drc has
# no portable_paths at that pin, and its documentation names scrubbing the
# field as the remedy: the directory is the host-specific part and becomes the
# tag; the basename and the digest beside it carry through unchanged.
toolbin_record() {  # klayout_binary-value -> a record carrying it, as JSON
  python3 -I -c 'import json,sys; print(json.dumps({"environment": {"klayout_binary": sys.argv[1], "klayout_binary_sha256": "0" * 64}, "deck": sys.argv[1], "listing": [{"klayout_binary": sys.argv[1]}]}))' "$1"
}
toolbin_field() {  # py-expr-over-d file -> its value, or the read error
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[2])); print(eval(sys.argv[1]))' "$1" "$2" 2>&1
}
if write_fixture "$FOUT/toolbin.json" "$(toolbin_record /usr/bin/klayout)" \
     --scratch "$FS" --repo "$FR" --home "$FH"; then
  eq "a PATH-resolved tool binary has its directory replaced by the tag" \
    "<klayout-bin-dir>/klayout" "$(toolbin_field 'd["environment"]["klayout_binary"]' "$FOUT/toolbin.json")"
  eq "the digest beside the tool binary carries through unchanged" \
    "0000000000000000000000000000000000000000000000000000000000000000" \
    "$(toolbin_field 'd["environment"]["klayout_binary_sha256"]' "$FOUT/toolbin.json")"
  eq "the rule follows the field name into nested lists" \
    "<klayout-bin-dir>/klayout" "$(toolbin_field 'd["listing"][0]["klayout_binary"]' "$FOUT/toolbin.json")"
  eq "the same path under another field is not rewritten (no global /usr/bin allowance)" \
    "/usr/bin/klayout" "$(toolbin_field 'd["deck"]' "$FOUT/toolbin.json")"
else
  no "record_write of a report carrying environment.klayout_binary failed"
fi
if write_fixture "$FOUT/toolbin-home.json" "$(toolbin_record "$FH/.local/bin/klayout")" \
     --scratch "$FS" --repo "$FR" --home "$FH"; then
  eq "a tool binary under a tagged root takes the tool tag, not <home>" \
    "<klayout-bin-dir>/klayout" \
    "$(toolbin_field 'd["environment"]["klayout_binary"]' "$FOUT/toolbin-home.json")"
else
  no "record_write of a report carrying a tool binary under <home> failed"
fi
if write_fixture "$FOUT/toolbin-bare.json" "$(toolbin_record klayout)" \
     --scratch "$FS" --repo "$FR" --home "$FH"; then
  eq "a bare tool name (nothing on PATH resolved) is left alone" \
    "klayout" "$(toolbin_field 'd["environment"]["klayout_binary"]' "$FOUT/toolbin-bare.json")"
else
  no "record_write of a report carrying a bare tool name failed"
fi

# Five-root fixture (LVS: scratch, asap7, routed-export nested under repo, repo, home):
# both nested paths receive their more specific tag.
LVS_IN="$(json_obj scratch "$FS/lvs.out" cdl "$FA/asap7.cdl" netlist "$FE/cve2_top.v" repo "$FR/layout/cve2_top.gds" home "$FH/.klt")"
if write_fixture "$FOUT/lvs.json" "$LVS_IN" --scratch "$FS" --asap7 "$FA" --routed-export "$FE" --repo "$FR" --home "$FH"; then
  eq "LVS 5-root fixture gives nested checkout and nested export their specific tags" \
    "<scratch>/lvs.out|<asap7-checkout>/asap7.cdl|<routed-export>/cve2_top.v|<repo>/layout/cve2_top.gds|<home>/.klt" \
    "$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print("|".join([d["scratch"],d["cdl"],d["netlist"],d["repo"],d["home"]]))' "$FOUT/lvs.json")"
  eq "LVS 5-root record leaks no host root" "0" "$(grep -cE '/home/|/tmp/|/Users/|/root/' "$FOUT/lvs.json")"
else
  no "LVS 5-root fixture failed record_write"
fi

# Refusal: missing a required root exits 2 and writes no file.
MISS_RC=0
write_fixture "$FS/should-not-exist.json" "$DRC_IN" --scratch "$FS" --repo "$FR" >/dev/null 2>&1 || MISS_RC=$?
eq "record_write without required --home exits 2" "2" "$MISS_RC"
ok_if "refused record_write leaves no destination file" test ! -e "$FS/should-not-exist.json"

# ff_simple_check.sh's record-assembly pipeline: sources the shared production
# helper beside the driver, so a synthetic check.json carrying a path under
# every root comes out redacted with the analysis and provenance fields intact.
ff_pipeline() {  # scratch asap7 repo home src pin upstream dest
  bash -c 'set -euo pipefail
    REPO="$1"; S="$2"; A="$3"; R="$4"; H="$5"; SRC="$6"; PIN="$7"; UPSTREAM="$8"; DEST="$9"
    source "$REPO_LIB"
    source "$REPO/flow/core/ff_simple_record.sh"
    ff_simple_write_record "$SRC" "$PIN" "$UPSTREAM" "$DEST" \
      --scratch "$S" --asap7 "$A" --repo "$R" --home "$H"
  ' _ "$SELF_REPO" "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8"
}

FF_PIN="0123456789abcdef0123456789abcdef01234567"
FF_UPSTREAM="remote head abc; commits after pin: none"
cat >"$FS/check.json" <<JSON
{"found": ["$FA/LIB/NLDM/x.lib", "$FS/work/y.lib", "$FR/flow/z", "$FH/.klt"], "min_width_nm": 54}
JSON
ff_pipeline "$FS" "$FA" "$FR" "$FH" "$FS/check.json" "$FF_PIN" "$FF_UPSTREAM" "$FOUT/ff-simple-check.json" \
  || no "ff record-assembly pipeline exited non-zero"
eq "ff pipeline output is grep-clean" "0" "$(grep -cE '/home/|/tmp/|/Users/|/root/' "$FOUT/ff-simple-check.json")"
eq "ff pipeline keeps the pinned-sha field" \
  "\"pinned_asap7sc7p5t_28\": \"$FF_PIN\"" \
  "$(grep -F 'pinned_asap7sc7p5t_28' "$FOUT/ff-simple-check.json" | sed 's/^ *//')"
eq "ff pipeline keeps the later-upstream field" \
  "\"later_upstream_check\": \"$FF_UPSTREAM\"," \
  "$(grep -F 'later_upstream_check' "$FOUT/ff-simple-check.json" | sed 's/^ *//')"
guard_case "and the written record passes record_leak_guard" 0 "$FOUT"
FF_ERR="$(ff_pipeline "$FS" "$FA" "$FR" "$FH" "$FS/no-such-check.json" "$FF_PIN" "$FF_UPSTREAM" "$FS/missing-ff.json" 2>&1)"
FF_RC=$?
if [[ $FF_RC -ne 0 ]] && grep -qF 'no-such-check.json' <<<"$FF_ERR"; then
  ok "ff pipeline fails when the analysis JSON is missing"
else
  no "ff pipeline fails when the analysis JSON is missing: rc=$FF_RC out='${FF_ERR:0:120}'"
fi
ok_if "failed ff pipeline leaves no destination record" test ! -e "$FS/missing-ff.json"
if grep -qF 'ff_simple_write_record "$SCRATCH/check.json" "$PIN_CELLS" "$UPSTREAM" "$OUT/ff-simple-check.json"' \
     "$SELF_REPO/flow/core/ff_simple_check.sh"; then
  ok "flow/core/ff_simple_check.sh writes through the shared helper"
else
  no "flow/core/ff_simple_check.sh does not write through ff_simple_write_record"
fi

echo
echo "# 7. all six flow drivers write through the direct-argument interface (no subs.json)"

OLD_SUBS="$(grep -l --exclude='*_test.sh' -E 'record_subs|subs\.json' \
  "$SELF_REPO"/flow/*.sh "$SELF_REPO"/flow/*/*.sh "$SELF_REPO"/flow/*.py 2>/dev/null || true)"
eq "no flow script or writer still uses record_subs or subs.json" "" "$OLD_SUBS"

for f in flow/smoke/run.sh flow/core/synth.sh flow/core/par.sh flow/core/drc.sh flow/core/lvs.sh; do
  if grep -q 'record_write ' "$SELF_REPO/$f"; then
    ok "$f invokes record_write"
  else
    no "$f does not invoke record_write"
  fi
done
eq "flow/smoke/run.sh routes both record writes through record_write" \
  "2" "$(grep -c 'record_write ' "$SELF_REPO/flow/smoke/run.sh")"
if grep -q 'record_write ' "$SELF_REPO/flow/core/ff_simple_record.sh"; then
  ok "flow/core/ff_simple_record.sh invokes record_write"
else
  no "flow/core/ff_simple_record.sh does not invoke record_write"
fi

for f in flow/core/synth.sh flow/core/ff_simple_check.sh; do
  ok_if "$f calls record_leak_guard on the record dir" grep -q 'record_leak_guard "\$OUT"' "$SELF_REPO/$f"
done
echo

echo "# 8. synth_netlist: the newest synthesized netlist, or nothing"
NW="$(mktemp -d "$SCRATCH/net.XXXXXX")"
mkdir -p "$NW/.klt/synthesize/old" "$NW/.klt/synthesize/new"
printf 'module old.\n' >"$NW/.klt/synthesize/old/counter_synth.v"
printf 'module new.\n' >"$NW/.klt/synthesize/new/counter_synth.v"
printf 'module other.\n' >"$NW/.klt/synthesize/new/other_synth.v"
touch -d '2026-01-01 00:00:01' "$NW/.klt/synthesize/old/counter_synth.v"
touch -d '2026-01-01 00:00:02' "$NW/.klt/synthesize/new/counter_synth.v" "$NW/.klt/synthesize/new/other_synth.v"
eq "synth_netlist picks the newest match" \
  "$NW/.klt/synthesize/new/counter_synth.v" \
  "$(read_pin "$SELF_REPO" "synth_netlist $NW counter")"
eq "synth_netlist is empty when nothing matches" \
  "" "$(read_pin "$SELF_REPO" "synth_netlist $NW nosuchtop")"

echo
echo "# 9. provenance_rows: one klt row, keyed klt:, carrying the klt version ask"
STUBS="$(mktemp -d "$SCRATCH/stubs.XXXXXX")"
for t in yosys python3 uvx; do
  printf '#!/usr/bin/env bash\necho "stub %s"\n' "$t" >"$STUBS/$t"
  chmod +x "$STUBS/$t"
done
rows() {
  PATH="$STUBS:$PATH" bash -c '
    set -euo pipefail
    source "$REPO_LIB"
    PIN_KLT=klayout-tools==0.10.0 PIN_UPSTREAM=upstream-sha PIN_CELLS=cells-sha
    provenance_rows flow/x.sh "klt 0.10.0"
  '
}
eq "header names the writing script" \
  "# Tool and input versions for flow/x.sh (predictive PDK; nothing here is fabricated)" \
  "$(rows | head -1)"
eq "the one klt row is keyed klt: with the klt version ask" \
  "klt:          klt 0.10.0  (klayout-tools==0.10.0)" \
  "$(rows | grep '^klt:')"
eq "shared rows carry exactly the shared vocabulary" \
  "asap7 asap7sc7p5t_28 klt py7zr python uv yosys" \
  "$(rows | grep -oE '^[a-z0-9_.]+:' | tr -d ':' | sort | tr '\n' ' ' | sed 's/ $//')"

echo "# 10. newest_record_with selects the newest record directory holding the file"
# The issue #105 shape: flow/core/records/ is written by two flows and only
# synth.sh's directories hold a netlist.v, so selection must follow the
# content, not the directory sort order.
R="$(mktemp -d "$SCRATCH/rec.XXXXXX")"
mkdir -p "$R/records/2026-11-03" "$R/records/2026-11-05"
printf 'old\n' >"$R/records/2026-11-03/netlist.v"
printf '{}\n' >"$R/records/2026-11-05/ff-simple-check.json"
eq "the #105 shape: the older synthesis record is selected past a netlist-less dir" \
  "$R/records/2026-11-03/" \
  "$(read_pin "$SELF_REPO" "newest_record_with '$R/records' netlist.v")"

mkdir -p "$R/records/2026-11-14"
printf 'new\n' >"$R/records/2026-11-14/netlist.v"
eq "the newest directory holding the file is selected" "$R/records/2026-11-14/" \
  "$(read_pin "$SELF_REPO" "newest_record_with '$R/records' netlist.v")"

mkdir -p "$R/records/2026-11-20"
printf '{}\n' >"$R/records/2026-11-20/ff-simple-check.json"
eq "a newer netlist-less directory still does not take over selection" \
  "$R/records/2026-11-14/" \
  "$(read_pin "$SELF_REPO" "newest_record_with '$R/records' netlist.v")"

# The refusal contract here is a bare `return 1` with no message, so the
# assertion is exit 1 with nothing on stdout *or* stderr: read_pin's
# `|| exit 1` gives a missing helper the same exit 1, and only bash's
# "command not found" noise on stderr distinguishes it (#149).
expect_silent_refusal() {  # label expr
  local label="$1" expr="$2" got rc
  got="$(read_pin "$SELF_REPO" "$expr" 2>&1)"; rc=$?
  if [[ $rc -eq 1 && -z "$got" ]]; then
    ok "$label"
  else
    no "$label: rc=$rc, output '$got'"
  fi
}
expect_silent_refusal "no directory holds the file: exits 1 with no value" \
  "newest_record_with '$R/no-file-anywhere' netlist.v"
expect_silent_refusal "records root absent entirely: exits 1 with no value" \
  "newest_record_with '$R/no-such-root' netlist.v"

S="$(mktemp -d "$SCRATCH/rec.XXXXXX")"
mkdir -p "$S/records/2026-11-03"
printf 'only\n' >"$S/records/2026-11-03/netlist.v"
eq "a single directory holding the file is selected" "$S/records/2026-11-03/" \
  "$(read_pin "$SELF_REPO" "newest_record_with '$S/records' netlist.v")"

E="$(mktemp -d "$SCRATCH/rec.XXXXXX")"
mkdir -p "$E/records/2026-11-03"
expect_silent_refusal \
  "an existing but empty record directory is skipped, not selected: exits 1" \
  "newest_record_with '$E/records' netlist.v"

D="$(mktemp -d "$SCRATCH/rec.XXXXXX")"
mkdir -p "$D/records/2026-11-03/netlist.v"
expect_silent_refusal \
  "a netlist.v that is a directory rather than a file does not qualify: exits 1" \
  "newest_record_with '$D/records' netlist.v"

echo
echo "# 11. the record-writing path still refuses an existing record set"
EX="$(fake_repo '# pins
not read here')"
mkdir -p "$EX/flow/core/records/2026-11-03"
printf '{}\n' >"$EX/flow/core/records/2026-11-03/synth.json"
expect_refusal "new_record_dir refuses an existing record set" \
  'RECORD_DATE=2026-11-03; new_record_dir core' \
  'records already exist in flow/core/records/2026-11-03' \
  "$EX"

FREE="$(fake_repo '# pins
not read here')"
eq "new_record_dir on a free date still sets OUT" \
  "$FREE/flow/core/records/2026-12-25" \
  "$(read_pin "$FREE" 'RECORD_DATE=2026-12-25; new_record_dir core; printf "%s" "$OUT"')"

echo
echo "# 12. extract_rvt_liberty fails closed on a wrong archive count"
# The counted guard is the point of the helper: a requested corner without
# exactly its five group archives must die before the py7zr env is built --
# the empty-glob fall-through that used to hand merge_lib.py a literal
# `*_RVT_<c>_nldm_*.lib` filename. The expectation is 5 per corner asked for,
# so a single-corner caller is not wrong by construction (contrast the
# literal 15 the all-corners copy asserted). These cases die before uvx runs,
# so they need no py7zr, no network and no PDK checkout.
fake_libdir() {  # corner n-groups -> a fake asap7 checkout whose NLDM holds
  # the first <n-groups> of the five group archives for <corner>
  local d; d="$(mktemp -d "$SCRATCH/lib.XXXXXX")"
  mkdir -p "$d/asap7sc7p5t_28/LIB/NLDM"
  local corner="$1" n="$2" g
  for g in AO INVBUF OA SEQ SIMPLE; do
    [[ "$n" -gt 0 ]] || break
    : >"$d/asap7sc7p5t_28/LIB/NLDM/asap7sc7p5t_${g}_RVT_${corner}_nldm_g0.lib.7z"
    n=$((n - 1))
  done
  printf '%s\n' "$d"
}
run_extract() {  # dir corner... -> the extractor's combined output
  local dir="$1"; shift
  bash -c 'set -euo pipefail
           REPO="$1" DEST="$2" ASAP7="$3"; shift 3
           source "$REPO/flow/lib.sh"
           extract_rvt_liberty "$ASAP7" "$DEST" "$@"' \
    _ "$SELF_REPO" "$dir/dest" "$dir" "$@" 2>&1
}
expect_counted_die() {  # label want-found want-corner dir corner...
  local label="$1" want_found="$2" want_corner="$3" dir="$4"; shift 4
  local got rc
  got="$(run_extract "$dir" "$@")"; rc=$?
  if [[ $rc -eq 0 ]]; then no "$label: exited 0, expected a counted die"; return; fi
  if grep -q "expected 5 RVT Liberty archives for corner $want_corner" <<<"$got" \
     && grep -q "found $want_found" <<<"$got"; then
    ok "$label"
  else
    no "$label: rc=$rc, output '$got'"
  fi
}
expect_counted_die "corner with no archive dies counted (found 0)" \
  0 FF "$(fake_libdir FF 0)" FF
expect_counted_die "partial corner dies counted (found 2)" \
  2 SS "$(fake_libdir SS 2)" SS
expect_counted_die "a good first corner does not excuse the next (TT found 0)" \
  0 TT "$(fake_libdir FF 5)" FF TT

echo
echo "# 13. par_request: one place-and-route request serves both drivers"
# The core driver inherits its grid from the verified smoke run, and one
# template is what keeps that true when a track or a strap changes (#289): the
# request schema is spelled in flow/lib.sh alone, and each driver renders its
# request through the shared writer with its own top cell and clock port.
TEMPLATE_FILES="$(grep -l --exclude='*_test.sh' 'klt\.place_and_route\.request/1' \
  "$SELF_REPO"/flow/*.sh "$SELF_REPO"/flow/*/*.sh | sed "s|^$SELF_REPO/||" | sort | tr '\n' ' ' | sed 's/ $//')"
eq "the request schema is spelled in flow/lib.sh alone" "flow/lib.sh" "$TEMPLATE_FILES"
eq "the core driver renders the wrapper's request through the shared writer" \
  'par_request "$TOP" clk_i "$CELL_LIB" >"$W/par.req.json"' \
  "$(grep -F 'par_request "$TOP" clk_i "$CELL_LIB" >"$W/par.req.json"' "$SELF_REPO/flow/core/par.sh" | sed 's/^ *//')"
eq "the smoke driver renders the counter's request through the shared writer" \
  'par_request "$DUT" clk "$CELL_LIB" >"$W/par.req.json"' \
  "$(grep -F 'par_request "$DUT" clk "$CELL_LIB" >"$W/par.req.json"' "$SELF_REPO/flow/smoke/run.sh" | sed 's/^ *//')"

echo
echo "# 14. routed and stand-in LVS requests preserve quoted paths"
# shellcheck source=flow/lib.sh
source "$REPO_LIB"
LVS_DIR="$SCRATCH/chip\"rev"
ROUTED_GDS="$LVS_DIR/layout/counter.gds"
ASBUILT="$LVS_DIR/layout/counter_asbuilt.v"
STANDIN_GDS="$LVS_DIR/standin.gds"
CDL="$LVS_DIR/asap7sc7p5t_28/CDL/LVS/asap7sc7p5t_28_R.cdl"
CELL=INVx1_ASAP7_75t_R
lvs_request "$ROUTED_GDS" counter "$ASBUILT" "$CDL" >"$SCRATCH/routed.json"
lvs_request "$STANDIN_GDS" "$CELL" "$CDL" >"$SCRATCH/standin.json"
ok_if "both smoke requests decode to the selected inputs and comparison options" \
  python3 -I - "$SCRATCH" "$ROUTED_GDS" "$ASBUILT" "$STANDIN_GDS" "$CELL" "$CDL" <<'PY'
import json
import sys
from pathlib import Path

scratch, routed, asbuilt, standin, cell, cdl = sys.argv[1:]
cases = [
    ("routed.json", routed, "counter", {"netlist": asbuilt, "top": "counter",
                                       "form": "gate-level-verilog", "pin_order_files": [cdl]}),
    ("standin.json", standin, cell, {"netlist": cdl, "top": cell}),
]
for filename, layout, top, reference in cases:
    with (Path(scratch) / filename).open() as f:
        req = json.load(f)
    assert req["schema"] == "klt.lvs.request/1"
    assert req["engine"] == "klayout"
    assert req["layout"] == {"file": layout, "deck": "asap7", "top": top}
    assert req["reference"] == reference, req["reference"]
    assert req["options"]["finfet_bulk"] == {"nmos": "VSS", "pmos": "VDD"}
    assert req["options"]["flatten_layout"] is True
PY

echo
test_summary flow/lib_test.sh
