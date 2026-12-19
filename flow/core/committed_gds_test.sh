#!/usr/bin/env bash
# Self-test for committed_record_path, the committed-record lookup the core
# drivers share (flow/core/committed_gds.sh; issue #411). flow/core/par.sh
# asks it for the netlist it routes and for the par.json its --check reads
# the input pin from; capture_committed_gds -- as flow/core/drc.sh and
# flow/core/lvs.sh call it -- asks it for that par.json.
#
# Needs no PDK, no klt, no network and no GDS: a scratch Git repository is
# advanced through four commits, each adding one kind of record the lookup
# has to place correctly -- none yet, a real one beside unrelated ones,
# newer nested and look-alike ones, then a newer real one -- and after each
# commit the lookup is asked for both filenames, through the drivers' own
# call shape (sourced after flow/lib.sh under set -euo pipefail, a plain
# assignment) while the working tree carries newer untracked records. It
# also pins the lookup's spelling to the one helper: no other flow script
# carries the Git tree listing it replaced. What a driver decides about a
# missing record -- par.sh's first replay, drc.sh's and lvs.sh's refusal --
# stays with the driver and is checked by par_test.sh, drc_test.sh and
# lvs_test.sh.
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

test_summary flow/core/committed_gds_test.sh
