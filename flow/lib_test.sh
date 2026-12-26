#!/usr/bin/env bash
# Self-test for the shared helpers in flow/lib.sh: the label-anchored,
# fail-closed pin reads, the synthesized-netlist locator, the shared
# provenance-row head of the flow tool-versions.txt records, the
# record-selection rule behind synth.sh --check, extract_rvt_liberty's
# counted fail-closed guard, and the physical-overlay staging both routing
# drivers share -- plus the record redaction plumbing: the
# leak guard, path substitution and tool-binary scrub behind flow/*/records/,
# and the smoke driver's record assembler, built by one Python process per record.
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
# lint-envelope` exits 3 on the bare path and flow/smoke/run.sh exits 1. klt drc has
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
eq "flow/smoke/run.sh writes every record through one record_write pipe" \
  "1" "$(grep -v '^[[:space:]]*#' "$SELF_REPO/flow/smoke/run.sh" | grep -c 'record_write ')"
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
echo "# 15. the smoke driver's record assembler: one Python process per record"
# flow/smoke/run.sh embeds its record assembler ($SCRATCH/mkrecord.py, a
# heredoc) and the wrappers that feed it: step (runs the pinned klt), not_run
# (a step that did not run) and mkrecord (the one pipe through record_write).
# Pull the real pieces out of the driver -- the heredoc body and the four
# function bodies -- and run them with a stub klt, a logging python3 first on
# PATH and the real record_write, so every case below is the driver's own code
# writing the record: the shell runs the step and owns control flow; the
# assembler owns exit_code, the failed attempt and klt_build.
SM="$(mktemp -d "$SCRATCH/smoke.XXXXXX")"
# shfn <name>: the driver's definition of one function, on stdout -- its
# `name() {` line through the line that is just `}`, or that line alone when
# the definition is one line.
shfn() {
  awk -v n="$1" '
    index($0, n "() {") == 1 { f = 1; print; if ($0 ~ /\}[[:space:]]*$/) exit; next }
    f { print }
    f && /^}/ { exit }
  ' "$SELF_REPO/flow/smoke/run.sh"
}
{ shfn usable; shfn mkrecord; shfn step; shfn not_run; } >"$SM/fns.sh"
sed -n "/mkrecord.py\" <<'PY'/,/^PY\$/p" "$SELF_REPO/flow/smoke/run.sh" | sed '1d;$d' >"$SM/mkrecord.py"
eq "the wrappers come out of the driver" "mkrecord not_run step usable" \
  "$(grep -oE '^[a-z_]+\(\) \{' "$SM/fns.sh" | sed 's/() {//' | sort | tr '\n' ' ' | sed 's/ $//')"
ok_if "and so does the embedded assembler" grep -q '^import json, os, sys$' "$SM/mkrecord.py"

# Exercise the driver between its two overlay calls. Dangling source symlinks
# supply real basenames but make any attempt to reopen their contents fail.
LIB_FIXTURE="$SM/liberty"
mkdir -p "$LIB_FIXTURE/pdk/lib/7z"
for corner in SS TT; do
  printf 'merged %s\n' "$corner" >"$LIB_FIXTURE/pdk/lib/fixture_$corner.lib"
  for group in SEQ OR INV BUF AND; do
    ln -s missing "$LIB_FIXTURE/pdk/lib/7z/${group}_RVT_${corner}_nldm_1.lib"
  done
done
sed -n '/^build_liberty_overlay /,/^stage_physical_overlay /p' "$SELF_REPO/flow/smoke/run.sh" | sed '1d;$d' >"$LIB_FIXTURE/summary.sh"
ROOT="$LIB_FIXTURE/pdk" CELL_LIB=fixture SCRATCH="$LIB_FIXTURE" LIBDIR="$LIB_FIXTURE/archives" \
  bash -eu -c 'source "$1"; printf "%s\n" "$LIB_SUMMARY"' _ "$LIB_FIXTURE/summary.sh" >"$LIB_FIXTURE/summary.json"
ok_if "smoke Liberty summary lists sorted basenames and hashes only the two merged libraries" \
  python3 -I - "$LIB_FIXTURE/summary.json" <<'PY'
import hashlib
import json
import sys

with open(sys.argv[1]) as f:
    summary = json.load(f)
expected = {}
for corner in ("SS", "TT"):
    expected[corner] = {
        "source_files": [f"{group}_RVT_{corner}_nldm_1.lib" for group in ("AND", "BUF", "INV", "OR", "SEQ")],
        "merged_sha256": "sha256:" + hashlib.sha256(f"merged {corner}\n".encode()).hexdigest(),
    }
assert summary == expected, summary
PY
ok_if "smoke Liberty summary leaves no intermediate liberty.json" test ! -e "$LIB_FIXTURE/liberty.json"

mkdir -p "$SM/bin" "$SM/work"
cat >"$SM/klt-stub" <<'K'
#!/usr/bin/env bash
# Stands in for the pinned klt: emits the stdout / stderr the case prepared
# and exits with its status.
[[ -n "${STUB_OUT:-}" ]] && cat "$STUB_OUT"
[[ -n "${STUB_ERR:-}" ]] && cat "$STUB_ERR" >&2
exit "${STUB_RC:-0}"
K
# The real python3 behind a log: one line per interpreter the wrappers launch.
REAL_PYTHON="$(command -v python3)"
cat >"$SM/bin/python3" <<PY
#!/usr/bin/env bash
echo "\$*" >>"\$PYLOG"
exec "$REAL_PYTHON" "\$@"
PY
cat >"$SM/harness.sh" <<'H'
#!/usr/bin/env bash
# The wrappers as run.sh runs them: errexit and pipefail on, the shared lib
# sourced for record_write, a stub klt, and the two pins the assembler derives
# klt_build from in the environment.
set -euo pipefail
REPO="$1"; SCRATCH="$2"; OUT="$3"; ASAP7="$4"; shift 4
source "$REPO/flow/lib.sh"
W="$SCRATCH/work"
KLT=("$SCRATCH/klt-stub")
V_PIN="klt 0.9.0"
export V_PIN PIN_KLT="klayout-tools==0.9.0"
source "$SCRATCH/fns.sh"
"$@"
echo "${STEP_OK:-unset}" >"$OUT/step_ok"
H
chmod +x "$SM/klt-stub" "$SM/bin/python3" "$SM/harness.sh"

# smoke_case <rc> <stdout> <stderr> <wrapper args...>: one run of the harness
# in a fresh record directory, the stub klt exiting <rc> with the two captured
# streams. STEP_EXTRA / RAN_ISSUES go in front of the call, as the driver sets
# them. Prints the wrappers' stderr; the record is then $SM/out/<step>.json,
# $SM/out/step_ok the control-flow result and $SM/out/python3.log the launches.
smoke_case() {  # rc stdout stderr step|not_run args...
  local rc="$1" so="$2" se="$3"; shift 3
  rm -rf "$SM/out"; mkdir -p "$SM/out"
  STUB_RC="$rc" STUB_OUT="$so" STUB_ERR="$se" PYLOG="$SM/out/python3.log" \
    PATH="$SM/bin:$PATH" bash "$SM/harness.sh" "$SELF_REPO" "$SM" "$SM/out" /fixture/asap7 "$@" \
    >/dev/null 2>"$SM/out/stderr"
  cat "$SM/out/stderr"
}
launches() { grep -c '' "$SM/out/python3.log"; }
# Compare the bytes written by record_write, including its final newline.
record_eq() {  # label, step, expected JSON
  local got rc=0
  got="$(python3 -I -c '
import json, sys
from pathlib import Path
got = Path(sys.argv[1]).read_bytes()
expected = json.dumps(json.loads(sys.argv[2]), indent=2, sort_keys=True) + "\n"
if got == expected.encode("utf-8"):
    sys.exit(0)
print("got " + repr(got))
sys.exit(1)' "$SM/out/$2.json" "$3" 2>&1)" || rc=$?
  if [[ $rc -eq 0 ]]; then ok "$1"; else no "$1: ${got:0:200}"; fi
}
drc_error_eq() {  # label, expected diagnostic as a JSON string
  record_eq "$1" drc \
    '{"status":"not_run","smoke":{"step":"drc","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
      "input":"counter routed layout","note":"Step failed on the pinned build.","klayout_tools_issues":[],
      "failed_attempts":[{"build":"pinned","version":"klt 0.9.0","error":'"$2"'}]}}'
}

# What the stub klt prints. A path under $SM is a host path record_write must
# redact.
printf '{"verdict":"not_checked"}\n' >"$SM/report.json"
printf '{"schema_version":1,"error":{"command":"drc","message":"cannot read %s/in.gds"}}\n' "$SM" >"$SM/error.json"
printf '[1, 2]\n' >"$SM/array.json"
printf 'not json at all\n' >"$SM/malformed.out"
printf 'klt: boom: no such deck\n' >"$SM/deck.err"
printf 'stderr is not read beside a JSON document\n' >"$SM/ignored.err"
python3 -I -c 'print("x" * 2000)' >"$SM/long.err"
: >"$SM/empty"

# A ran step whose klt exits non-zero (erc: not_checked is still a report).
SERR="$(RAN_ISSUES=4090 STEP_EXTRA='{"antenna":"no ASAP7 antenna-ratio table"}' \
  smoke_case 4 "$SM/report.json" "$SM/empty" \
    step erc "counter routed layout" "Pinned klt, --deck asap7." "4090" erc --deck asap7 in.gds spec.json)"
eq "a usable report with a nonzero exit code: the wrapper prints nothing on stderr" "" "$SERR"
eq "a usable report with a nonzero exit code: the step counts as run" "1" "$(cat "$SM/out/step_ok")"
record_eq "a usable report with a nonzero exit code: the whole report, the raw exit code, the issue IDs and the pinned build" erc \
  '{"verdict":"not_checked","smoke":{"step":"erc","run_state":"ran","klt_build":{"role":"pinned","version":"klt 0.9.0","ref":"klayout-tools==0.9.0"},
    "input":"counter routed layout","note":"Pinned klt, --deck asap7.","klayout_tools_issues":["4090"],
    "antenna":"no ASAP7 antenna-ratio table","exit_code":4}}'
eq "a usable report with a nonzero exit code: three interpreter launches (probe, assembler, writer)" "3" "$(launches)"

# A failed attempt whose stdout is klt's structured error: the one attempt
# carries the error message, its host path redacted, tagged with the pinned
# build; no issue is recorded for the gap, so the warning pair is printed.
SERR="$(smoke_case 2 "$SM/error.json" "$SM/empty" \
  step drc "counter routed layout" "Pinned klt, --engine klayout." "" drc --format json in.gds)"
eq "a structured error: the no-issue warning and the not_run line on stderr" \
  $'run.sh: WARNING: drc is not_run with no klayout-tools issue recorded: file one for this gap\nrun.sh: drc not_run: Step failed on the pinned build.' "$SERR"
eq "a structured error: the step did not run" "0" "$(cat "$SM/out/step_ok")"
drc_error_eq "a structured error: the attempt's error message with its path redacted, under the pinned version" \
  '"cannot read <scratch>/in.gds"'
eq "a structured error: the same three interpreter launches" "3" "$(launches)"

# Exercise the old print-and-capture conversion through the real writer.
diagnostic_case() {  # label, stdout text, stderr file, expected JSON string
  printf '%s\n' "$2" >"$SM/diagnostic.out"
  smoke_case 2 "$SM/diagnostic.out" "$3" step drc "counter routed layout" "" "" drc >/dev/null
  drc_error_eq "$1" "$4"
}
diagnostic_case "internal newlines survive and all trailing newlines are removed" \
  '{"error":{"message":"one\ntwo\n\n"}}' "$SM/empty" '"one\ntwo"'
diagnostic_case "a JSON null message is stored as the text None" \
  '{"error":{"message":null}}' "$SM/empty" '"None"'
diagnostic_case "NUL bytes are dropped before trailing newlines are removed" \
  '{"error":{"message":"bad\u0000input\n\u0000"}}' "$SM/empty" '"badinput"'
diagnostic_case "an unprintable JSON surrogate falls back to stderr" \
  '{"error":{"message":"\ud800"}}' "$SM/deck.err" '"klt: boom: no such deck"'
prefix="$(printf 'x%.0s' {1..1499})"
printf '%s\nnext\n' "$prefix" >"$SM/truncated.err"
diagnostic_case "a newline at stderr character 1,500 disappears after truncation" \
  'malformed' "$SM/truncated.err" "\"$prefix\""

# Malformed stdout: stderr is the attempt's error, stripped; the step's gap
# issues are kept and suppress the no-issue warning.
SERR="$(smoke_case 1 "$SM/malformed.out" "$SM/deck.err" \
  step par "counter synthesized netlist" "" "4086,4087,4088" place-and-route par.req.json)"
eq "malformed stdout: stderr is the error, and the step's issues suppress the warning" \
  "run.sh: par not_run: Step failed on the pinned build." "$SERR"
record_eq "malformed stdout: the issue IDs beside the stderr fallback" par \
  '{"status":"not_run","smoke":{"step":"par","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
    "input":"counter synthesized netlist","note":"Step failed on the pinned build.","klayout_tools_issues":["4086","4087","4088"],
    "failed_attempts":[{"build":"pinned","version":"klt 0.9.0","error":"klt: boom: no such deck"}]}}'

# A JSON document that is no error report: the exit status is the error and
# stderr is not read.
smoke_case 2 "$SM/array.json" "$SM/ignored.err" \
  step lvs "counter routed layout" "" "" lvs lvs.req.json >/dev/null
record_eq "a JSON document without an error field names the exit status; stderr is not read" lvs \
  '{"status":"not_run","smoke":{"step":"lvs","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
    "input":"counter routed layout","note":"Step failed on the pinned build.","klayout_tools_issues":[],
    "failed_attempts":[{"build":"pinned","version":"klt 0.9.0","error":"no error field (exit 2)"}]}}'

# A long stderr is cut at 1,500 characters.
smoke_case 2 "$SM/malformed.out" "$SM/long.err" \
  step lvs "counter routed layout" "" "" lvs lvs.req.json >/dev/null
record_eq "a 2,000-character stderr is cut to 1,500" lvs \
  '{"status":"not_run","smoke":{"step":"lvs","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
    "input":"counter routed layout","note":"Step failed on the pinned build.","klayout_tools_issues":[],
    "failed_attempts":[{"build":"pinned","version":"klt 0.9.0","error":"'"$(printf 'x%.0s' {1..1500})"'"}]}}'

# A silent failure names the exit status.
smoke_case 127 "$SM/empty" "$SM/empty" \
  step sta "counter synthesized netlist" "" "" sta sta.req.json >/dev/null
record_eq "a silent failure names the exit status" sta \
  '{"status":"not_run","smoke":{"step":"sta","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
    "input":"counter synthesized netlist","note":"Step failed on the pinned build.","klayout_tools_issues":[],
    "failed_attempts":[{"build":"pinned","version":"klt 0.9.0","error":"no output (exit 127)"}]}}'

# A skipped step: no klt ran, so no attempt reaches the assembler.
SERR="$(STEP_EXTRA='{}' smoke_case 0 "$SM/empty" "$SM/empty" \
  not_run par "counter synthesized netlist" "" "no synthesized netlist: the synth step did not produce one")"
eq "a skipped step: the no-issue warning and the not_run line on stderr" \
  $'run.sh: WARNING: par is not_run with no klayout-tools issue recorded: file one for this gap\nrun.sh: par not_run: no synthesized netlist: the synth step did not produce one' \
  "$SERR"
eq "a skipped step: the step did not run" "0" "$(cat "$SM/out/step_ok")"
record_eq "a skipped step: an empty failed_attempts array and no klt build" par \
  '{"status":"not_run","smoke":{"step":"par","run_state":"not_run","klt_build":{"role":"none","version":"","ref":""},
    "input":"counter synthesized netlist","note":"no synthesized netlist: the synth step did not produce one",
    "klayout_tools_issues":[],"failed_attempts":[]}}'
eq "a skipped step: two interpreter launches (assembler, writer)" "2" "$(launches)"

echo
echo "# 16. stage_physical_overlay: one physical staging serves both drivers"
# flow/smoke/run.sh (the counter) and flow/core/par.sh (the core wrapper) route
# on the same physical overlay: the cell LEF, cell GDS and tech LEF copied
# unmodified into the scratch PDK root, with the pinned PDK's DEF->GDS layer
# map registered there as the KLayout asset. Each driver staged it with its own
# copy of the same commands, so a source filename or a destination had two edit
# sites (#301); one stager gives them one. The Liberty half stays each driver's
# own build_liberty_overlay call -- SS for the core, SS and TT for the smoke
# flow -- and the stager runs after it, adding to the manifest it wrote, which
# must leave the Liberty entries exactly as they were.
PA="$(mktemp -d "$SCRATCH/asap7.XXXXXX")"
mkdir -p "$PA/asap7sc7p5t_28/LEF" "$PA/asap7sc7p5t_28/GDS" "$PA/asap7sc7p5t_28/techlef_misc" \
         "$PA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10"
printf 'fixture cell LEF\n' >"$PA/asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef"
printf 'fixture cell GDS\377\001' >"$PA/asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds"
printf 'fixture tech LEF\n' >"$PA/asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef"
printf 'fixture layer map\n' >"$PA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap"
# The agreed mapping: <source under the checkout>=<destination under the overlay root>.
PHYSICAL_INPUTS=(
  "asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef=libs/asap7sc7p5t_28_R/lef/asap7sc7p5t_28_R.lef"
  "asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds=libs/asap7sc7p5t_28_R/gds/asap7sc7p5t_28_R.gds"
  "asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef=libs/asap7sc7p5t_28_R/techlef/asap7sc7p5t_28_R__nom.tlef"
  "asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap=klayout/tech/asap7.map"
)
# build_liberty_overlay's manifest before the stager adds to it: the smoke
# flow's two corners, then the core's one. The overlay manifests are the same
# text with the layer map registered as the KLayout asset.
LIBERTY_SSTT='{"schema_version":1,"variant":"asap7","assets":{"libs_ref":"libs"},
 "liberty":{"asap7sc7p5t_28_R":{"SS":"lib/asap7sc7p5t_28_R_SS.lib","TT":"lib/asap7sc7p5t_28_R_TT.lib"}}}
'
LIBERTY_SS='{"schema_version":1,"variant":"asap7","assets":{"libs_ref":"libs"},
 "liberty":{"asap7sc7p5t_28_R":{"SS":"lib/asap7sc7p5t_28_R_SS.lib"}}}
'
OVERLAY_SSTT='{
 "schema_version": 1,
 "variant": "asap7",
 "assets": {
  "libs_ref": "libs",
  "klayout": "klayout"
 },
 "liberty": {
  "asap7sc7p5t_28_R": {
   "SS": "lib/asap7sc7p5t_28_R_SS.lib",
   "TT": "lib/asap7sc7p5t_28_R_TT.lib"
  }
 }
}
'
OVERLAY_SS='{
 "schema_version": 1,
 "variant": "asap7",
 "assets": {
  "libs_ref": "libs",
  "klayout": "klayout"
 },
 "liberty": {
  "asap7sc7p5t_28_R": {
   "SS": "lib/asap7sc7p5t_28_R_SS.lib"
  }
 }
}
'

# stage_overlay <checkout> <root> <starting-manifest>: the shared stager over
# a root holding the manifest build_liberty_overlay wrote, called the way both
# flow drivers call it -- a plain command in a set -euo pipefail shell, which
# is what stops it when a copy fails. The status is the stager's.
stage_overlay() {  # checkout root manifest
  mkdir -p "$2"
  printf '%s' "$3" >"$2/klt-pdk.json"
  bash -c 'set -euo pipefail; REPO="$1"; source "$REPO_LIB"; stage_physical_overlay "$2" "$3" asap7sc7p5t_28_R' \
    _ "$SELF_REPO" "$1" "$2" >/dev/null
}

# check_overlay <label> <root> <overlay-manifest>: every staged input is a
# regular file holding its source's bytes, the root holds the five files both
# drivers always staged and not one symlink, and the manifest is the starting
# one plus the KLayout asset, byte for byte.
check_overlay() {  # label root want-manifest
  local label="$1" root="$2" pair dst
  for pair in "${PHYSICAL_INPUTS[@]}"; do
    dst="${pair#*=}"
    if [[ -f "$root/$dst" && ! -L "$root/$dst" ]] && cmp -s "$PA/${pair%%=*}" "$root/$dst"; then
      ok "$label: $dst is a regular file with the source bytes"
    else
      no "$label: $dst is a regular file with the source bytes"
    fi
  done
  eq "$label: the root holds exactly the five files both drivers always staged" \
    "$(printf '%s\n' klt-pdk.json "${PHYSICAL_INPUTS[@]#*=}" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')" \
    "$(cd "$root" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
  if [[ -z "$(find "$root" -type l | head -1)" ]]; then
    ok "$label: the overlay holds no symlink (OpenROAD rejects a symlinked LEF, ORD-0001)"
  else
    no "$label: the overlay holds no symlink (OpenROAD rejects a symlinked LEF, ORD-0001)"
  fi
  printf '%s' "$3" >"$root.want"
  if cmp -s "$root/klt-pdk.json" "$root.want"; then
    ok "$label: the manifest gains the KLayout asset and keeps its Liberty entries, byte for byte"
  else
    no "$label: the manifest gains the KLayout asset and keeps its Liberty entries, byte for byte"
  fi
}

OSTT="$(mktemp -d "$SCRATCH/overlay.XXXXXX")"
stage_overlay "$PA" "$OSTT" "$LIBERTY_SSTT"
eq "the smoke flow's overlay (SS and TT Liberty) stages cleanly" 0 "$?"
check_overlay "SS and TT" "$OSTT" "$OVERLAY_SSTT"
OSS="$(mktemp -d "$SCRATCH/overlay.XXXXXX")"
stage_overlay "$PA" "$OSS" "$LIBERTY_SS"
eq "the core's overlay (SS Liberty) stages cleanly" 0 "$?"
check_overlay "SS" "$OSS" "$OVERLAY_SS"

# Both drivers' tool-versions.txt hash the tech LEF and the layer map through
# TECH_SRC and LAYERMAP_SRC, the names their staging blocks set inline.
eq "the stager names the four sources for the calling driver's provenance rows" \
  "$(printf '%s\n' "${PHYSICAL_INPUTS[@]%%=*}" | sed "s|^|$PA/|")" \
  "$(bash -c 'set -euo pipefail; REPO="$1"; source "$REPO_LIB"
      stage_physical_overlay "$2" "$3" asap7sc7p5t_28_R
      printf "%s\n" "$CELL_LEF_SRC" "$CELL_GDS_SRC" "$TECH_SRC" "$LAYERMAP_SRC"' _ "$SELF_REPO" "$PA" "$OSS")"

# Fails closed: a source the checkout does not have stops the driver before
# the stager touches the manifest, so a half-staged overlay is never
# registered as a PDK.
PM="$(mktemp -d "$SCRATCH/asap7.XXXXXX")"
mkdir -p "$PM/asap7sc7p5t_28/LEF" "$PM/asap7sc7p5t_28/techlef_misc" "$PM/asap7_pdk_r1p7/cdslib/asap7_TechLib_10"
cp "$PA/asap7sc7p5t_28/LEF/asap7sc7p5t_28_R_1x_220121a.lef" "$PM/asap7sc7p5t_28/LEF/"
cp "$PA/asap7sc7p5t_28/techlef_misc/asap7_tech_1x_201209.lef" "$PM/asap7sc7p5t_28/techlef_misc/"
cp "$PA/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap" "$PM/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/"
OM="$(mktemp -d "$SCRATCH/overlay.XXXXXX")"
printf '%s' "$LIBERTY_SS" >"$OM.want"
rc=0
stage_overlay "$PM" "$OM" "$LIBERTY_SS" 2>"$SCRATCH/missing.err" || rc=$?
if [[ $rc -ne 0 ]] && grep -q 'asap7sc7p5t_28_R_220121a.gds' "$SCRATCH/missing.err"; then
  ok "a checkout without the cell GDS refuses to stage, naming the missing source"
else
  no "a checkout without the cell GDS refuses to stage, naming the missing source: rc=$rc"
fi
if cmp -s "$OM/klt-pdk.json" "$OM.want"; then
  ok "a refused staging leaves the manifest as build_liberty_overlay wrote it"
else
  no "a refused staging leaves the manifest as build_liberty_overlay wrote it"
fi

# One edit site: the destination layout and the manifest registration are
# spelled in flow/lib.sh alone, and each driver keeps its own Liberty corners
# and stages the physical half through the shared stager, after the Liberty
# builder whose manifest the stager adds to.
eq "the physical staging is spelled in flow/lib.sh alone" "flow/lib.sh" \
  "$(grep -l --exclude='*_test.sh' -e '__nom\.tlef' -e 'klayout/tech' -e 'assets.\["klayout"\]' \
      "$SELF_REPO"/flow/*.sh "$SELF_REPO"/flow/*/*.sh | sed "s|^$SELF_REPO/||" | sort | tr '\n' ' ' | sed 's/ $//')"
for driver in "flow/core/par.sh|SS" "flow/smoke/run.sh|SS TT"; do
  drv="${driver%%|*}"; corners="${driver#*|}"
  eq "$drv still builds its Liberty overlay for $corners" \
    "build_liberty_overlay \"\$ASAP7\" \"\$ROOT\" \"\$CELL_LIB\" $corners" \
    "$(grep -F "build_liberty_overlay \"\$ASAP7\" \"\$ROOT\" \"\$CELL_LIB\" $corners" "$SELF_REPO/$drv" | sed 's/^ *//')"
  eq "$drv stages the physical overlay through the shared stager" \
    'stage_physical_overlay "$ASAP7" "$ROOT" "$CELL_LIB"' \
    "$(grep -F 'stage_physical_overlay "$ASAP7" "$ROOT" "$CELL_LIB"' "$SELF_REPO/$drv" | sed 's/^ *//')"
  first="$(grep -n -e 'build_liberty_overlay "\$ASAP7"' -e 'stage_physical_overlay "\$ASAP7"' "$SELF_REPO/$drv" | head -1)"
  if [[ "$first" == *'build_liberty_overlay '* ]]; then
    ok "$drv builds the Liberty overlay before staging the physical half"
  else
    no "$drv builds the Liberty overlay before staging the physical half"
  fi
done
echo
echo "# 17. merge_lib.py unions header template groups across inputs"
# Liberty table groups reference their template by name, and each group file
# defines its templates in its own header -- first-header-wins dropped every
# later input's templates together with the tables referencing them (OpenSTA
# logs STA-1253 and leaves the arc with no delay model; the ASAP7 SEQ 220123
# group names its delay template delay_template_7x7 while the 211120/220122
# groups name theirs delay_template_7x7_x1). The union-by-name rule and the
# same-name/different-content refusal are klt merge_liberty's, ported here
# (klayout-tools#4242).
MRG="$(mktemp -d "$SCRATCH/mrg.XXXXXX")"
mrc_merge() {  # rc-capturing run of the merger; rc in mrc, combined out in mout
  mrc=0
  mout="$(python3 -I "$SELF_REPO/flow/merge_lib.py" "$@" 2>&1)" || mrc=$?
}
mheader() {  # merged.lib -> its header: everything before the first cell (
  sed -n '1,/^[[:space:]]*cell[[:space:]]*(/p' "$1" | sed '$d'
}
cat >"$MRG/a.lib" <<'LIB'
library (group_a) {
  time_unit : "1ps";
  lu_table_template (delay_template_7x7_x1) {
    variable_1 : input_net_transition;
    index_1 ("0.1, 0.2");
  }
  cell (CELL_A) {
    area : 1;
    pin (Z) {
      direction : output;
      timing () {
        related_pin : "A";
        cell_rise (delay_template_7x7_x1) { values ("1"); }
      }
    }
  }
}
LIB
cat >"$MRG/b.lib" <<'LIB'
library (group_b) {
  time_unit : "1ps";
  lu_table_template (delay_template_7x7) {
    variable_1 : input_net_transition;
    index_1 ("0.1, 0.2");
  }
  cell (CELL_B) {
    area : 1;
    pin (Z) {
      direction : output;
      timing () {
        related_pin : "A";
        cell_rise (delay_template_7x7) { values ("2"); }
      }
    }
  }
}
LIB
cat >"$MRG/b2.lib" <<'LIB'
library (group_b2) {
  time_unit : "1ps";
    lu_table_template(delay_template_7x7_x1) {
variable_1 : input_net_transition;
      index_1 ("0.1, 0.2");
    }
  cell (CELL_B2) {
    area : 1;
    pin (Z) { direction : output; }
  }
}
LIB
cat >"$MRG/c.lib" <<'LIB'
library (group_c) {
  time_unit : "1ps";
  lu_table_template (delay_template_7x7_x1) {
    variable_1 : input_net_transition;
    index_1 ("0.3, 0.4");
  }
  cell (CELL_C) {
    area : 1;
    pin (Z) { direction : output; }
  }
}
LIB
cat >"$MRG/d.lib" <<'LIB'
library (group_d) {
  time_unit : "1ps";
  cell (CELL_D) {
    area : 1;
    pin (Z) { direction : output; }
  }
}
LIB

# Differing template names: both definitions end up in the merged header.
mrc_merge "$MRG/ab.lib" merged "$MRG/a.lib" "$MRG/b.lib"
eq "union: differing template names merge cleanly" "0" "$mrc"
eq "union: the first input's template stays in the header" "1" \
  "$(mheader "$MRG/ab.lib" | grep -c 'lu_table_template (delay_template_7x7_x1)')"
eq "union: the later input's template is added to the header" "1" \
  "$(mheader "$MRG/ab.lib" | grep -c 'lu_table_template (delay_template_7x7)')"
eq "union: every input's cells follow" "2" "$(grep -c '^  cell (CELL_' "$MRG/ab.lib")"
eq "union: the library is renamed" "1" "$(grep -c '^library (merged) {' "$MRG/ab.lib")"

# Identical duplicate: same name, same content modulo whitespace -- accepted,
# and defined once, not twice.
mrc_merge "$MRG/ab2.lib" merged2 "$MRG/a.lib" "$MRG/b2.lib"
eq "duplicate: an identical whitespace-differing template is accepted" "0" "$mrc"
eq "duplicate: the template is defined exactly once" "1" \
  "$(grep -c 'lu_table_template *(delay_template_7x7_x1)' "$MRG/ab2.lib")"

# Same name, different content: refused, naming the template and both files.
mrc_merge "$MRG/ac.lib" merged3 "$MRG/a.lib" "$MRG/c.lib"
if [[ $mrc -ne 0 ]] && grep -qF 'delay_template_7x7_x1' <<<"$mout" \
   && grep -qF "$MRG/a.lib" <<<"$mout" && grep -qF "$MRG/c.lib" <<<"$mout"; then
  ok "conflict: same name with different content dies naming the template and both files"
else
  no "conflict: rc=$mrc out='$mout'"
fi
if [[ -e "$MRG/ac.lib" ]]; then
  no "conflict: a refused merge still wrote its output file"
else
  ok "conflict: no output file is written"
fi

# An input whose header defines no templates at all merges as before.
mrc_merge "$MRG/ad.lib" merged4 "$MRG/a.lib" "$MRG/d.lib"
eq "no-template input: merges cleanly" "0" "$mrc"
eq "no-template input: the first header's template survives" "1" \
  "$(grep -c 'lu_table_template *(delay_template_7x7_x1)' "$MRG/ad.lib")"

# Unquoted values are content too: breakpoints that differ outside any string
# literal are refused, while layout (line continuations included) and quoting of
# the template name are not.
mtpl() {  # <file> <cell> <template-name> <index-line>
  printf 'library (g) {\n  lu_table_template (%s) {\n    variable_1 : input_net_transition;\n    %b\n  }\n  cell (%s) {\n    area : 1;\n  }\n}\n' \
    "$3" "$4" "$2" >"$1"
}
mtpl "$MRG/u1.lib" CELL_U1 t1 'index_1 (0.1, 0.2);'
mtpl "$MRG/u2.lib" CELL_U2 t1 'index_1 (9.9, 8.8);'
mtpl "$MRG/u3.lib" CELL_U3 '"t1"' 'index_1 (0.1,\\\n      0.2);'
mrc_merge "$MRG/u12.lib" merged5 "$MRG/u1.lib" "$MRG/u2.lib"
if [[ $mrc -ne 0 && ! -e "$MRG/u12.lib" ]] && grep -qF "'t1'" <<<"$mout"; then
  ok "conflict: differing unquoted index values are refused"
else
  no "conflict: unquoted values: rc=$mrc out='$mout'"
fi
mrc_merge "$MRG/u13.lib" merged6 "$MRG/u1.lib" "$MRG/u3.lib"
eq "duplicate: reflowed, quoted-name template is accepted" "0" "$mrc"
eq "duplicate: the quoted-name template is not emitted twice" "1" \
  "$(grep -c 'lu_table_template' "$MRG/u13.lib")"

# openroad_version: only a version-shaped stdout reaches a record. A cold
# container cache reports its image pull on stderr ahead of the version.
ver="$(openroad() { echo "Unable to find image locally" >&2; echo "26Q3-1-gabc "; }; openroad_version)"
eq "openroad_version: pull noise on stderr is not captured" "26Q3-1-gabc" "$ver"
if (openroad() { echo "Unable to find image locally"; }; openroad_version) >/dev/null 2>&1; then
  no "openroad_version: a non-version line was accepted"
else
  ok "openroad_version: a non-version line is refused"
fi

echo
test_summary flow/lib_test.sh
