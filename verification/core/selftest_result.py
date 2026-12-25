"""The Python self-tests' result helpers, the counterpart of
flow/core/test_result.sh for the offline self-tests under verification/core
(test_lockstep_compare.py, test_lockstep_driver.py and test_spike_trace.py,
each run under python3 -I).

One definition of the pass/fail contract instead of three verbatim copies,
so a fix to one reaches all of them. Imported, never run: it has no driver
of its own, and its name deliberately does not start with test_, so no test
runner's test_*.py discovery glob picks it up. Each self-test puts its own
directory on sys.path, which is where this module sits.

Provides:
  PASS, FAIL         the counters, both 0 once imported.
  ok <msg>           counts a pass and prints `ok   - <msg>`.
  no <msg>           counts a failure and prints `FAIL - <msg>`.
  check <cond> <msg> ok when <cond> is true, else no; returns <cond>.
  summary <name>     prints `<name>: <PASS> passed, <FAIL> failed` and
                     returns 1 if any case failed, else 0.

Nothing here stops the calling script or writes anywhere but stdout.
"""

PASS = FAIL = 0


def ok(msg):
    global PASS
    PASS += 1
    print(f"ok   - {msg}")


def no(msg):
    global FAIL
    FAIL += 1
    print(f"FAIL - {msg}")


def check(cond, msg):
    (ok if cond else no)(msg)
    return cond


def summary(name):
    print(f"{name}: {PASS} passed, {FAIL} failed")
    return 1 if FAIL else 0
