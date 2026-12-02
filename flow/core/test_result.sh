# shellcheck shell=bash
# The self-tests' result helpers, shared by every *_test.sh under flow/ and
# verification/. Sourced, never executed: it has no driver of its own, and its
# name deliberately does not end in _test.sh, so the CI step that runs every
# `git ls-files '*_test.sh'` skips it (the convention of
# flow/core/record_publish_contract.sh).
#
# One definition of the pass/fail contract instead of ten copies that had
# drifted: PASS/FAIL in five scripts against NPASS/NBAD in the other five,
# `FAIL - x` against `not ok - x`, and an eq that differed in two (one
# compared its got value with every newline replaced by a space, the other
# flattened them in the failure line only). A fix to one copy never reached
# the others.
#
# Provides:
#   NPASS, NBAD        the counters, both 0 once sourced.
#   ok <label>         counts a pass and prints `ok   - <label>`.
#   no <label>         counts a failure and prints `not ok - <label>`.
#   eq <label> <want> <got>
#                      ok when <want> and <got> are the same string, else no,
#                      naming both. A value that reaches eq with newlines is
#                      compared with them: a caller that wants them gone
#                      flattens them where the value is made.
#   ok_if <label> <command...>
#                      ok when the command exits 0, else no. For a check that
#                      is one command (a grep, a cmp, a test), in place of the
#                      five-line if/else that repeats the label twice.
#   test_summary <name>
#                      prints `<name>: <NPASS> passed, <NBAD> failed` and
#                      returns 0 when NBAD is 0, else 1.
#
# Nothing here stops the calling script or writes anywhere but stdout.

NPASS=0
NBAD=0

ok() { NPASS=$((NPASS + 1)); echo "ok   - $1"; }
no() { NBAD=$((NBAD + 1)); echo "not ok - $1"; }

eq() {  # label want got
  if [[ "$2" == "$3" ]]; then ok "$1"; else no "$1: want '$2', got '$3'"; fi
}

ok_if() {  # label command... : ok when the command exits 0
  local label="$1"; shift
  if "$@"; then ok "$label"; else no "$label"; fi
}

test_summary() {  # name : print the totals and return non-zero if any failed
  echo "$1: $NPASS passed, $NBAD failed"
  [[ $NBAD -eq 0 ]]
}
