#!/usr/bin/env bash
# Self-test for the committed-record lookup and the pin reader the core
# drivers share (flow/core/committed_gds.sh; issue #411, issue #425).
# flow/core/par.sh asks the lookup for the netlist it routes and for the
# par.json whose input pin it then reads through the reader; capture_committed_gds
# -- as flow/core/drc.sh and flow/core/lvs.sh call it -- asks for that par.json
# and reads its pins the same way.
#
# Needs no PDK, no klt, no network and no GDS: a scratch Git repository is
# advanced through four commits, each adding one kind of record the lookup
# has to place correctly -- none yet, a real one beside unrelated ones,
# newer nested and look-alike ones, then a newer real one -- and after each
# commit the lookup is asked for both filenames, through the drivers' own
# call shape (sourced after flow/lib.sh under set -euo pipefail, a plain
# assignment) while the working tree carries newer untracked records. The
# reader is then asked for pins of a record holding every kind of pin a
# driver needs and of records lacking one, the same call shape. It also
# pins the lookup's spelling, and the decoder's, to the one helper: no other
# flow script carries the Git tree listing or the pin decoding they replaced.
# What a driver decides about a missing record -- par.sh's first replay,
# drc.sh's and lvs.sh's refusal -- stays with the driver and is checked by
# par_test.sh, drc_test.sh and lvs_test.sh.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and
# this script makes no claim about any design.
#
# usage: flow/core/committed_gds_test.sh
# Exit status: 0 every case passed; 1 a case failed.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$REPO/flow/core/test_result.sh"
# shellcheck source=flow/core/core_test_lib.sh
source "$REPO/flow/core/core_test_lib.sh"

W="$(mktemp -d "${TMPDIR:-/tmp}/asap7-committedgdtest.XXXXXX")" || exit 1
cleanup() { rm -rf "$W"; }
trap cleanup EXIT

FX="$W/repo"
git init -q "$FX"
REC=flow/core/records

# The lookup as the drivers call it: flow/lib.sh, then the helper, sourced
# into a shell with the drivers' options, REPO pointed at the fixture and the
# result taken by a plain assignment. Prints `<status>:<path>`, so a commit
# with no such record reads `0:` -- a lookup that exited non-zero would take
# the driver's shell down under errexit, and prints nothing here.
lookup() {  # <rev> <filename>
  bash -c '
    set -euo pipefail
    source "$1/flow/lib.sh"
    source "$1/flow/core/committed_gds.sh"
    REPO="$2"
    path="$(committed_record_path "$3" "$4")"
    printf "%s:%s\n" "$?" "$path"
  ' _ "$REPO" "$FX" "$1" "$2"
}

selects() {  # <label> <rev> <filename> <path>: the lookup at <rev> prints <path> (empty: nothing)
  eq "$1" "0:$4" "$(lookup "$2" "$3")"
}

# 1. A netlist and no routing record: the par.json lookup prints nothing and
#    exits 0 -- what lets par.sh --check replay its first baseline, and what
#    drc.sh and lvs.sh refuse on for lack of a pin.
mkdir -p "$FX/$REC/2026-11-20"
printf 'module first;\nendmodule\n' >"$FX/$REC/2026-11-20/netlist.v"
fx_commit "netlist only"
REV1="$(git -C "$FX" rev-parse HEAD)"
selects "the netlist is selected from the only record directory" "$REV1" netlist.v "$REC/2026-11-20/netlist.v"
selects "no committed par.json prints nothing, exit 0" "$REV1" par.json ""

# 2. A routing record beside records of other kinds, in a later directory
#    than the netlist: each filename is selected by its own name.
mkdir -p "$FX/$REC/2026-11-21" "$FX/$REC/2026-11-22"
printf '{"status":"clean"}\n' >"$FX/$REC/2026-11-21/drc.json"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-22/par.json"
printf '# tool versions\n' >"$FX/$REC/2026-11-22/tool-versions.txt"
fx_commit "routing record beside unrelated records"
REV2="$(git -C "$FX" rev-parse HEAD)"
selects "the par.json is selected from among other record kinds" "$REV2" par.json "$REC/2026-11-22/par.json"
selects "the netlist stays the one directory holding a netlist.v" "$REV2" netlist.v "$REC/2026-11-20/netlist.v"

# 3. Newer records that are not the record, in directories sorting after the
#    real ones: two directories below the record root, none below it, a
#    look-alike name (the dot is literal) and other kinds. None is selected.
mkdir -p "$FX/$REC/2026-11-24/nested" "$FX/$REC/2026-11-25/a/b"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-24/nested/par.json"
printf '{"core_flow":{}}\n' >"$FX/$REC/par.json"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-24/parXjson"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-24/par.json.bak"
printf '{"status":"clean"}\n' >"$FX/$REC/2026-11-24/drc.json"
printf 'module nested;\nendmodule\n' >"$FX/$REC/2026-11-25/a/b/netlist.v"
printf 'module lookalike;\nendmodule\n' >"$FX/$REC/2026-11-24/netlistXv"
printf 'module backup;\nendmodule\n' >"$FX/$REC/2026-11-24/netlist.v.bak"
fx_commit "newer nested, shallow and look-alike records"
REV3="$(git -C "$FX" rev-parse HEAD)"
selects "a newer par.json that is nested, shallow or a look-alike is not selected" "$REV3" par.json "$REC/2026-11-22/par.json"
selects "a newer netlist.v that is nested or a look-alike is not selected" "$REV3" netlist.v "$REC/2026-11-20/netlist.v"

# 4. A newer routing record with its own netlist: both selections move. The
#    working tree then gains newer untracked records, which are never
#    selected: the lookup reads the commit it is given, not the checkout.
mkdir -p "$FX/$REC/2026-11-26"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-26/par.json"
printf 'module newer;\nendmodule\n' >"$FX/$REC/2026-11-26/netlist.v"
fx_commit "newer routing record"
REV4="$(git -C "$FX" rev-parse HEAD)"
mkdir -p "$FX/$REC/2026-11-28"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-11-28/par.json"
printf 'module untracked;\nendmodule\n' >"$FX/$REC/2026-11-28/netlist.v"
selects "the newer par.json is selected over an untracked newer one" "$REV4" par.json "$REC/2026-11-26/par.json"
selects "the newer netlist.v is selected over an untracked newer one" "$REV4" netlist.v "$REC/2026-11-26/netlist.v"

# 5. The commit is the caller's, not HEAD's: a driver that captured an
#    earlier commit keeps selecting from it after the checkout advanced.
selects "an earlier commit still holds no par.json after HEAD gains one" "$REV1" par.json ""
selects "an earlier commit still selects its own par.json after HEAD gains a newer one" \
  "$REV3" par.json "$REC/2026-11-22/par.json"

# A call without both arguments is refused (exit 2) rather than answering
# "no such record": an empty filename would read as a missing record, which
# par.sh --check takes as its first-run case.
rc=0
bash -c '
  set -euo pipefail
  source "$1/flow/lib.sh"
  source "$1/flow/core/committed_gds.sh"
  REPO="$2"
  committed_record_path "$3"
' _ "$REPO" "$FX" "$REV4" >"$W/usage.out" 2>"$W/usage.err" || rc=$?
eq "a lookup without a filename refuses (exit 2)" 2 "$rc"
ok_if "the usage refusal names the lookup" grep -q "usage: committed_record_path <rev> <filename>" "$W/usage.err"

# 6. Paths Git would quote. With default settings `git ls-tree --name-only`
#    double-quotes and octal-escapes a path holding non-ASCII bytes, so a lookup
#    that filters those lines drops a later directory (and a committed
#    non-ASCII filename) and reads a stale record. The directory label is the
#    drivers' RECORD_DATE, which is free text. Bytewise order puts the UTF-8
#    directory after the ASCII one.
mkdir -p "$FX/$REC/2026-12-02-é" "$FX/$REC/2026-12-01"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-12-01/par.json"
printf '{"core_flow":{}}\n' >"$FX/$REC/2026-12-02-é/par.json"
printf '{"status":"clean"}\n' >"$FX/$REC/2026-12-01/café.json"
fx_commit "non-ASCII record directory and filename"
REV6="$(git -C "$FX" rev-parse HEAD)"
selects "a later non-ASCII directory is selected, not dropped as a quoted path" \
  "$REV6" par.json "$REC/2026-12-02-é/par.json"
selects "a committed non-ASCII filename is found in its ASCII directory" \
  "$REV6" café.json "$REC/2026-12-01/café.json"
selects "the earlier selection is unchanged at the earlier commit" \
  "$REV4" par.json "$REC/2026-11-26/par.json"

# 7. The lookup is spelled once. The three selections it replaced were the
#    same pipeline, and nothing would notice a fourth copy: this does. Run
#    from the repository root with relative paths, so the checkout's own path
#    (brackets, spaces) never enters a pattern.
SITES="$(cd "$REPO" && grep -l --exclude='*_test.sh' -e 'ls-tree' flow/*.sh flow/*/*.sh 2>/dev/null \
  | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
eq "the committed-record lookup is spelled in flow/core/committed_gds.sh alone" \
  "flow/core/committed_gds.sh" "$SITES"

# 8. The pin reader (issue #425). Every driver's pin read goes through it:
#    par.sh --check asks for the netlist pins alone, drc.sh for the GDS digest
#    alone and lvs.sh for both, so only what a caller asks for is required and
#    one record can serve all three. Called as the drivers call it, and
#    prints `<status>` then ` <var>=<value>` per pin: the brackets hold a
#    value's own whitespace, and <unset> marks a variable a refused read must
#    not have touched, even one whose pin the record does hold.
PINS="$REC/2026-12-05"
mkdir -p "$FX/$PINS"
A64="$(printf 'a%.0s' {1..64})"; B64="$(printf 'b%.0s' {1..64})"; C64="$(printf 'c%.0s' {1..64})"
WS_PATH=$'flow/core/records/2026-12-06\ttape\nout/netlist.v'
python3 -I - "$FX/$PINS/full.json" "$A64" "$WS_PATH" "$B64" <<'PY'
import json, sys
out, gds_sha, nl_path, nl_sha = sys.argv[1:5]
with open(out, "w", encoding="utf-8") as f:
    f.write(json.dumps({"core_flow": {
        "gds": {"path": "layout/cve2_top.gds", "sha256": gds_sha},
        "input_netlist": {"path": nl_path, "sha256": nl_sha},
    }}) + "\n")
PY
cat >"$FX/$PINS/gds-only.json" <<EOF
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"$C64"}}}
EOF
cat >"$FX/$PINS/netlist-only.json" <<EOF
{"core_flow":{"input_netlist":{"path":"flow/core/records/2026-11-20/netlist.v","sha256":"$B64"}}}
EOF
cat >"$FX/$PINS/empty.json" <<'EOF'
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":""}}}
EOF
cat >"$FX/$PINS/nul.json" <<'EOF'
{"core_flow":{"gds":{"path":"layout/cve2_top.gds","sha256":"a\u0000b"}}}
EOF
cat >"$FX/$PINS/nocore.json" <<'EOF'
{"status":"clean"}
EOF
cat >"$FX/$PINS/truncated.json" <<'EOF'
{"core_flow":{"gds":
EOF
{ printf '\xef\xbb\xbf'; cat "$FX/$PINS/gds-only.json"; } >"$FX/$PINS/bom.json"
RAW_PATH=$'bad\xff'
printf '{"core_flow":{"gds":{"sha256":"%s"},"input_netlist":{"path":"%s","sha256":"%s"}}}\n' \
  "$A64" "$RAW_PATH" "$B64" >"$FX/$PINS/raw-byte.json"
fx_commit "records for the pin reader"
REV8="$(git -C "$FX" rev-parse HEAD)"

reader() {  # <rev> <record-path> <var>=<section.key>...: the reader's status, then each <var> and its value or <unset>
  bash -c '
    set -euo pipefail
    source "$1/flow/lib.sh"
    source "$1/flow/core/committed_gds.sh"
    REPO="$2"; SCRATCH="$3"; shift 3
    read_committed_pins "$1" "$2" "${@:3}" && status=0 || status=$?
    printf "%s" "$status"
    shift 2
    for spec in "$@"; do
      name="${spec%%=*}"
      if declare -p "$name" >/dev/null 2>&1; then printf " %s=[%s]" "$name" "${!name}"
      else printf " %s=<unset>" "$name"; fi
    done
    printf "\n"
  ' _ "$REPO" "$FX" "$W" "$@"
}

eq "every pin asked for is set, a tab and a newline in a path intact" \
  "0 PIN_GDS_SHA=[$A64] PIN_NL_PATH=[$WS_PATH] PIN_NL_SHA=[$B64]" \
  "$(reader "$REV8" "$PINS/full.json" PIN_GDS_SHA=gds.sha256 PIN_NL_PATH=input_netlist.path PIN_NL_SHA=input_netlist.sha256)"
eq "a GDS-only record serves a caller asking for the GDS digest alone (drc.sh's read)" \
  "0 PIN_GDS_SHA=[$C64]" "$(reader "$REV8" "$PINS/gds-only.json" PIN_GDS_SHA=gds.sha256)"
eq "post-route text decoding rejects a BOM" "1 PIN_GDS_SHA=<unset>" \
  "$(reader "$REV8" "$PINS/bom.json" PIN_GDS_SHA=gds.sha256 2>"$W/bom.err")"
ok_if "the post-route decoder leaves the refusal message to the driver" test ! -s "$W/bom.err"
eq "post-route text decoding preserves a raw path byte for LVS" \
  "0 PIN_GDS_SHA=[$A64] PIN_NL_PATH=[$RAW_PATH] PIN_NL_SHA=[$B64]" \
  "$(reader "$REV8" "$PINS/raw-byte.json" PIN_GDS_SHA=gds.sha256 PIN_NL_PATH=input_netlist.path PIN_NL_SHA=input_netlist.sha256)"
eq "a netlist-only record serves a caller asking for the netlist pins alone (par.sh --check's read)" \
  "0 PIN_NL_PATH=[flow/core/records/2026-11-20/netlist.v] PIN_NL_SHA=[$B64]" \
  "$(reader "$REV8" "$PINS/netlist-only.json" PIN_NL_PATH=input_netlist.path PIN_NL_SHA=input_netlist.sha256)"
eq "a caller needing both sets of pins is refused by a GDS-only record, nothing set" \
  "1 PIN_GDS_SHA=<unset> PIN_NL_PATH=<unset>" \
  "$(reader "$REV8" "$PINS/gds-only.json" PIN_GDS_SHA=gds.sha256 PIN_NL_PATH=input_netlist.path)"
eq "a pin holding a NUL is refused" "1 PIN_GDS_SHA=<unset>" \
  "$(reader "$REV8" "$PINS/nul.json" PIN_GDS_SHA=gds.sha256)"
eq "a record with no core_flow is refused" "1 PIN_GDS_SHA=<unset>" \
  "$(reader "$REV8" "$PINS/nocore.json" PIN_GDS_SHA=gds.sha256)"
eq "a record that is not JSON is refused" "1 PIN_GDS_SHA=<unset>" \
  "$(reader "$REV8" "$PINS/truncated.json" PIN_GDS_SHA=gds.sha256)"
eq "a record path the revision does not hold is refused" "1 PIN_GDS_SHA=<unset>" \
  "$(reader "$REV1" "$PINS/gds-only.json" PIN_GDS_SHA=gds.sha256)"
eq "an empty pin is read as empty and left to the caller" "0 PIN_GDS_SHA=[]" \
  "$(reader "$REV8" "$PINS/empty.json" PIN_GDS_SHA=gds.sha256)"

# A reader without a pin is refused (exit 2) rather than reading nothing
# successfully: a caller would take an unset pin for a record that lacks it.
rc=0
bash -c '
  set -euo pipefail
  source "$1/flow/lib.sh"
  source "$1/flow/core/committed_gds.sh"
  REPO="$2"; SCRATCH="$3"
  read_committed_pins "$4" "$5"
' _ "$REPO" "$FX" "$W" "$REV8" "$PINS/full.json" >"$W/usage.out" 2>"$W/usage.err" || rc=$?
eq "a reader without a pin refuses (exit 2)" 2 "$rc"
ok_if "the usage refusal names the reader" grep -qF "usage: read_committed_pins [--replay] <rev> <record-path> <var>=<section.key>" "$W/usage.err"

# 9. The decoder is spelled once, for the same reason as the lookup: par.sh
#    and this file each decoded the record before, and a fix to that handoff
#    (af5fef0, tabs and newlines in a Git path) had to be made twice. The
#    NUL-delimited read is the handoff's shell side, the step that fix was;
#    a second copy of it anywhere else in flow/ is a second decoder.
SITES="$(cd "$REPO" && grep -l --exclude='*_test.sh' -e "-d ''" flow/*.sh flow/*/*.sh 2>/dev/null \
  | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
eq "the pin decoder is spelled in flow/core/committed_gds.sh alone" \
  "flow/core/committed_gds.sh" "$SITES"

test_summary flow/core/committed_gds_test.sh
