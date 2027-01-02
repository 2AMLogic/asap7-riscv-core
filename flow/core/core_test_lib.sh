# shellcheck shell=bash
# Shared fixture-setup, execution, refusal, directory-listing, and JSON helpers
# for the core-driver self-tests (flow/core/drc_test.sh, flow/core/lvs_test.sh
# and flow/core/par_test.sh) and flow/core/committed_gds_test.sh. Sourced,
# never executed: it has no driver of its
# own, and its name deliberately does not end in _test.sh, so the CI step that
# runs every `git ls-files '*_test.sh'` skips it (the convention of
# flow/core/test_result.sh and flow/core/record_publish_contract.sh).
#
# Needs the caller's test_result.sh helpers (ok, no, eq) and, for the functions
# that use them, BIN, FA, FX, and JSON_DEFAULT.
#
# Provides:
#   write_tool_stubs [--extract-ss]
#       Creates executable $BIN/uvx and $BIN/yosys stubs (creating $BIN).
#       With --extract-ss, the uvx stub's default branch also emits stub SS
#       Liberty files into the extraction directory passed by par.sh.
#   init_asap7_fixture
#       Initializes empty pinned git repositories in $FA/asap7sc7p5t_28,
#       $FA/asap7_pdk_r1p7, and $FA, setting SHA_UP, SHA_CELLS, and SHA_PDK.
#   fx_commit <msg> [path...]
#       Stages [path...] (or `-A` when no paths are given) and commits in $FX.
#   expect_run <log> <exit> <label> [VAR=value...] <command...>
#       Runs <command...> to <log> with any leading VAR=value assignments
#       exported in a subshell and asserts exit status <exit>.
#   expect_refusal [-F] <log> <exit> <exit-label> <label> <pattern> [VAR=value...] <command...>
#       Calls expect_run and (when <label> is non-empty) checks that <log>
#       matches <pattern> (-F: fixed string).
#   dir_entries <dir>
#       Prints sorted, space-separated entry names in <dir> (hidden names
#       included), or empty output with status 0 when <dir> does not exist.
#   j <py-expr-over-d> [file]
#       Evaluates <py-expr-over-d> against JSON loaded into `d` from [file]
#       (defaulting to $JSON_DEFAULT).

write_tool_stubs() {  # [--extract-ss]: write executable $BIN/uvx and $BIN/yosys stubs
  local extract_ss=0
  if [[ "${1:-}" == --extract-ss ]]; then extract_ss=1; shift; fi
  mkdir -p "$BIN"
  cat >"$BIN/uvx" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  *--version*) echo "uvx 0.0-stub" ;;
  *py7zr.__version__*) echo "1.0-stub" ;;
STUB
  if [[ $extract_ss -eq 1 ]]; then
    cat >>"$BIN/uvx" <<'STUB'
  *)
    cat >/dev/null
    dest="${*: -2:1}"
    mkdir -p "$dest"
    for g in AO INVBUF OA SEQ SIMPLE; do
      printf 'library (stub_%s) {\n  cell (C_%s) {}\n}\n' "$g" "$g" \
        >"$dest/asap7sc7p5t_${g}_RVT_SS_nldm_stub.lib"
    done
    ;;
STUB
  else
    printf '  *) cat >/dev/null ;;\n' >>"$BIN/uvx"
  fi
  printf 'esac\n' >>"$BIN/uvx"
  cat >"$BIN/yosys" <<'STUB'
#!/usr/bin/env bash
echo "Yosys 0.67-stub"
STUB
  chmod +x "$BIN/uvx" "$BIN/yosys"
}

init_asap7_fixture() {  # initialize 3-repo git fixture under $FA and capture pin SHAs
  local sub
  for sub in "$FA/asap7sc7p5t_28" "$FA/asap7_pdk_r1p7" "$FA"; do
    git init -q "$sub"
    git -C "$sub" -c user.email=t@t -c user.name=t commit -q --allow-empty -m pin
  done
  # shellcheck disable=SC2034  # consumed by callers sourcing this library
  SHA_UP="$(git -C "$FA" rev-parse HEAD)"
  # shellcheck disable=SC2034
  SHA_CELLS="$(git -C "$FA/asap7sc7p5t_28" rev-parse HEAD)"
  # shellcheck disable=SC2034
  SHA_PDK="$(git -C "$FA/asap7_pdk_r1p7" rev-parse HEAD)"
}

fx_commit() {  # <msg> [path...]: stage path(s) (or -A when none) and commit in $FX
  local msg="$1"; shift
  if (( $# > 0 )); then
    git -C "$FX" add -- "$@"
  else
    git -C "$FX" add -A
  fi
  git -C "$FX" -c user.email=t@t -c user.name=t commit -q -m "$msg"
}

expect_run() {  # <log> <exit> <label> [VAR=value...] <command...>
  local log="$1" want="$2" label="$3"; shift 3
  local kv rc=0
  (
    while [[ $# -gt 1 && "$1" == *=* ]]; do kv="$1"; export "${kv?}"; shift; done
    "$@"
  ) >"$log" 2>&1 || rc=$?
  eq "$label" "$want" "$rc"
}

expect_refusal() {  # [-F] <log> <exit> <exit-label> <label> <pattern> [VAR=value...] <command...>
  local fixed=""
  [[ "${1:-}" != -F ]] || { fixed=-F; shift; }
  local log="$1" want="$2" exit_label="$3" label="$4" pattern="$5"; shift 5
  expect_run "$log" "$want" "$exit_label" "$@"
  if [[ -n "$label" ]]; then
    if grep -q ${fixed:+"$fixed"} -- "$pattern" "$log" 2>/dev/null; then
      ok "$label"
    else
      no "$label: '$pattern' not in $log"
    fi
  fi
}

dir_entries() {  # <dir>: sorted space-separated entry names (hidden included), empty if absent
  [[ -d "$1" ]] || return 0
  find "$1" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd' ' -
}

j() {  # jq-style extraction via python: j <py-expr over d> [file]
  python3 -I -c "import json,sys; d=json.load(open(sys.argv[1], encoding='utf-8')); print($1)" "${2:-$JSON_DEFAULT}"
}

# Leave par.json untracked so each driver can first try the incomplete
# revision with a matching old Git layout. The caller commits par.json
# separately to complete the stored route.
declare_stored_layout() {  # netlist path, digest
  STORE_DIR=flow/core/records/2027-02-01
  mkdir -p "$FX/$STORE_DIR"
  printf 'stored-gds-v2' >"$BIN/store.gds"
  GDS_SHA="$(sha256sum <"$BIN/store.gds" | cut -d' ' -f1)"
  python3 -I - "$FX" "$STORE_DIR" "$GDS_SHA" "$1" "$2" <<'PY'
import json, sys
from pathlib import Path

repo, directory, sha, nl, nl_sha = sys.argv[1:]
root = Path(repo) / directory
name = "layout/cve2_top.gds"
pin = {"name": name, "sha256": sha, "size": len(b"stored-gds-v2")}
producer = {"tool": "klt", "version": "0.10.18", "loom.repo": "test/core", "commit": "a"*40}
def write(path, obj):
    (root / path).write_text(json.dumps(obj) + "\n", encoding="utf-8")
write("par.json", {"core_flow": {"gds": {"path": name, "sha256": sha},
                                 "input_netlist": {"path": nl, "sha256": nl_sha}}})
write("artifacts.json", {"schema_version": 1, "entries": [
    dict(pin, producer=producer, kind="evidence", media_type="application/octet-stream",
         uri=f"artifact:evidence/test__core/{sha[:2]}/{sha}")]})
write("artifact-summary.json", {"revision": producer["commit"], "sha256": sha,
      "tools": {"klt": "0.10.18"}, "pdk": {"asap7": "b"*40},
      "command": "flow/core/par.sh", "checks": "fixture"})
write("artifact-verify.json", {"schema_version": 1, "manifest": directory + "/artifacts.json",
      "status": "ok", "entry_count": 1, "failed_count": 0, "entries": [dict(pin, status="ok")]})
PY
  fx_commit "stored layout without its route" "$STORE_DIR/artifacts.json" \
    "$STORE_DIR/artifact-summary.json" "$STORE_DIR/artifact-verify.json"
  printf dirty >"$FX/layout/cve2_top.gds"
  printf dirty >"$FX/$STORE_DIR/artifacts.json"
  cp "$FX/$STORE_DIR/artifact-verify.json" "$BIN/result.json"
  cat >"$BIN/stub-artifact" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
bin="$(dirname "$0")"
echo "$2" >>"$bin/artifact.calls"
case "$2" in
  verify)
    [[ "$4 $5" == "--format json" ]] && grep -q "layout/cve2_top.gds" "$3" || exit 2
    if [[ ${STUB_STORE:-} == bad-verify ]]; then
      sed 's/"status": "ok"/"status": "absent"/2' "$bin/result.json"
    else
      cat "$bin/result.json"
    fi ;;
  get)
    [[ "$4" == "-o" ]] || exit 2
    case ${STUB_STORE:-} in
      missing) exit 1 ;;
      corrupt) printf 'stored-gds-v3' >"$5" ;;
      *) cp "$bin/store.gds" "$5" ;;
    esac ;;
  *) exit 2 ;;
esac
STUB
  chmod +x "$BIN/stub-artifact"
}

stored_replay_refusals() {  # driver, run function (FXDATE free)
  local driver="$1" run="$2" fault
  for fault in missing corrupt bad-verify; do
    expect_run "$W/$driver-$fault.err" 1 "$driver refuses $fault stored input" \
      STUB_STORE="$fault" "$run"
    ok_if "$driver publishes no evidence after $fault" test ! -e "$FX/flow/core/records/$FXDATE"
  done
  # Restoring the dirty manifest leaves only a bad route pin to explain
  # failure. Both live store calls would succeed if the pin were ignored.
  git -C "$FX" checkout -q -- "$STORE_DIR/artifacts.json"
  sed -i "s/$GDS_SHA/$(printf '%064d' 0)/" "$FX/$STORE_DIR/par.json"
  fx_commit "wrong route pin" "$STORE_DIR/par.json"
  expect_refusal "$W/$driver-pin.err" 1 "$driver refuses mispinned stored input" \
    "$driver identifies the route mismatch" "input pin mismatch" "$run"
  ok_if "$driver publishes no mispinned evidence" test ! -e "$FX/flow/core/records/$FXDATE"
}
