# shellcheck shell=bash
# Publication fault-injection contract of the dated-record drivers, shared by
# flow/core/par_test.sh, flow/core/drc_test.sh and flow/core/lvs_test.sh.
# Sourced, never executed, once a self-test has built its fixture repository
# and stub tools: it has no driver of its own. Its name deliberately does not
# end in _test.sh, so the CI step that runs every `git ls-files '*_test.sh'`
# skips it.
#
# Every case runs the driver's real entry point with a fault a stubbed tool
# injects after preflight, and asserts one clause of the rollback contract in
# flow/core/record_publish.sh:
#
#   - a `cat` on PATH that, for one staged record, writes four bytes of the
#     copy, records the pathname it was writing and exits 1: the partial copy
#     never occupies a record pathname, and the private directory it was
#     written in goes with the dated directory the run created;
#   - the driver's own tool stub creating a pathname in the dated directory
#     while it runs: another writer's file or directory survives the run's
#     rollback byte for byte, and a leaking file there fails the
#     published-record leak check after both records were installed, rolling
#     both back.
#
# Each fault is then cleared and the same date retried, so a rollback is
# proven to leave the dated directory free, and a retried record has the mode
# of a plain redirect in the dated directory (same umask and default ACL).
#
# Needs the caller's W (its scratch directory), BIN (its stub directory, on
# the driver's PATH) and the assertion helpers ok, no and eq. Every dated
# directory it creates is removed on return, so the records root is as the
# caller left it.
#
# Provides:
#   record_publish_contract <run> <record-json> <records-root> [<preserved>]
#       <run> is called as `<run> <date> <log>` with STUB_CAT_FAIL,
#       STUB_CAT_SEEN, STUB_SQUAT_FILE or STUB_SQUAT_CONTENT in its
#       environment as the case needs; it runs the driver for <date> with its
#       stub tools, writes the run's output to <log> and exits with the
#       driver's status. <preserved>, when given, is called as
#       `<preserved> <label>` after every failed run, to assert whatever else
#       that driver had to leave untouched.

record_publish_contract() {  # <run> <record-json> <records-root> [<preserved>]
  local run="$1" record="$2" root="$3" preserved="${4:-}"
  local REAL_CAT d seen squat refm rc
  REAL_CAT="$(command -v cat)"
  cat >"$BIN/cat" <<STUB
#!/usr/bin/env bash
if [[ \$# -gt 0 && \${*: -1} == *"/\$STUB_CAT_FAIL" ]]; then
  exec 3>&1
  readlink /proc/self/fd/3 >"\$STUB_CAT_SEEN"
  head -c 4 -- "\${*: -1}"
  exit 1
fi
exec "$REAL_CAT" "\$@"
STUB
  chmod +x "$BIN/cat"

  dated() {  # <date>: every entry of the dated directory, hidden names included
    ls -A "$root/$1" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'
  }
  after_failure() {  # <date> <entries> <label>: what a failed run left in the dated directory, and elsewhere
    eq "$3: the dated directory holds exactly those entries, hidden names included" "$2" "$(dated "$1")"
    [[ -z "$preserved" ]] || "$preserved" "$3"
  }
  retry_date() {  # <label> <date>: once the fault is cleared, the same date publishes both records
    rc=0; "$run" "$2" "$W/retry_$2.err" || rc=$?
    eq "$1: the same date retries cleanly" 0 "$rc"
    eq "$1: the retried date holds exactly the two records" "$record tool-versions.txt" "$(dated "$2")"
  }

  # A record copy that fails partway.
  partial_copy() {  # <label> <date> <record>: run with that record's copy failing partway
    local seen="$W/catseen.$2"
    rc=0; STUB_CAT_FAIL="$3" STUB_CAT_SEEN="$seen" "$run" "$2" "$W/partial_$2.err" || rc=$?
    eq "$1: record mode exits 1" 1 "$rc"
    eq "$1: the partial copy was written in a private directory inside the dated directory" \
      "$root/$2" "$(dirname "$(dirname "$(cat "$seen")")")"
    [[ ! -e "$(cat "$seen")" ]] && ok "$1: the partial copy is removed" || no "$1: the partial copy is removed"
    [[ ! -e "$root/$2" ]] && ok "$1: the dated directory the run created is removed" || no "$1: the dated directory the run created is removed"
    after_failure "$2" "" "$1"
  }
  partial_copy "a $record copy that fails partway" 2026-12-10 "$record"
  partial_copy "a tool-versions.txt copy that fails partway" 2026-12-11 tool-versions.txt
  [[ ! -e "$root/2026-12-11/$record" ]] \
    && ok "a failed tool-versions.txt copy rolls back the completed $record with it" \
    || no "a failed tool-versions.txt copy rolls back the completed $record with it"
  rm "$BIN/cat"
  retry_date "a failed $record copy" 2026-12-10
  retry_date "a failed tool-versions.txt copy" 2026-12-11
  refm="$root/2026-12-11/.refmode"; : >"$refm"
  eq "a published $record has the mode of a plain redirect in the dated directory (same umask and default ACL)" \
    "$(stat -c %a "$refm")" "$(stat -c %a "$root/2026-12-11/$record")"
  eq "a published tool-versions.txt has the mode of a plain redirect in the dated directory" \
    "$(stat -c %a "$refm")" "$(stat -c %a "$root/2026-12-11/tool-versions.txt")"
  rm -f "$refm"

  # Another writer creates the second record's pathname after preflight (the
  # tool stub does, well past the gate): the run fails, its completed record
  # is rolled back and the other writer's file is untouched.
  squat="$root/2026-12-12/tool-versions.txt"
  printf '%s' 'competitor-tool-versions' >"$W/competitor.want"
  rc=0; STUB_SQUAT_FILE="$squat" STUB_SQUAT_CONTENT="competitor-tool-versions" "$run" 2026-12-12 "$W/competed.err" || rc=$?
  eq "a competing tool-versions.txt: record mode exits 1" 1 "$rc"
  if cmp -s "$W/competitor.want" "$squat"; then
    ok "a competing tool-versions.txt: the other writer's bytes survive"
  else
    no "a competing tool-versions.txt: the other writer's bytes survive"
  fi
  after_failure 2026-12-12 "tool-versions.txt" "a competing tool-versions.txt"
  rm "$squat"
  retry_date "a competing file" 2026-12-12

  # A directory at the second record's pathname fails the publication without
  # gaining a file, and keeps its own contents.
  squat="$root/2026-12-13/tool-versions.txt"
  mkdir -p "$squat"; printf 'keep-me\n' >"$squat/inner"
  rc=0; "$run" 2026-12-13 "$W/dirsquat.err" || rc=$?
  eq "a directory at tool-versions.txt: record mode exits 1" 1 "$rc"
  eq "a directory at tool-versions.txt: it gains no file" "inner" \
    "$(ls -A "$squat" | tr '\n' ' ' | sed 's/ $//')"
  eq "a directory at tool-versions.txt: its own file is untouched" "keep-me" "$(cat "$squat/inner")"
  after_failure 2026-12-13 "tool-versions.txt" "a directory at tool-versions.txt"
  rm "$squat/inner"; rmdir "$squat"
  retry_date "a directory at a record pathname" 2026-12-13

  # Both records installed, then the published-record leak check fails on a
  # JSON another writer left in the dated directory: the run's two records
  # are rolled back and the other writer's file is not.
  squat="$root/2026-12-14/competitor.json"
  printf '%s' '{"path":"/tmp/competitor"}' >"$W/leaker.want"
  rc=0; STUB_SQUAT_FILE="$squat" STUB_SQUAT_CONTENT='{"path":"/tmp/competitor"}' "$run" 2026-12-14 "$W/leaked_dir.err" || rc=$?
  eq "a leaking competing record: record mode exits 1" 1 "$rc"
  if grep -q "leaks an absolute host path" "$W/leaked_dir.err"; then
    ok "a leaking competing record: the published-record leak check fails the run"
  else
    no "a leaking competing record: the published-record leak check fails the run"
  fi
  if cmp -s "$W/leaker.want" "$squat"; then
    ok "a leaking competing record: the other writer's bytes survive"
  else
    no "a leaking competing record: the other writer's bytes survive"
  fi
  after_failure 2026-12-14 "competitor.json" "a leaking competing record"
  rm "$squat"
  retry_date "a leaking competing record" 2026-12-14

  for d in 2026-12-10 2026-12-11 2026-12-12 2026-12-13 2026-12-14; do rm -rf "${root:?}/$d"; done
}
