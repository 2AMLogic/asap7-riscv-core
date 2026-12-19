# shellcheck shell=bash
# Record assembly and redacted write for the SIMPLE RVT FF Liberty check,
# shared by the production driver (flow/core/ff_simple_check.sh) and its
# offline fixture (flow/lib_test.sh). Sourced, not executed. Its name
# deliberately does not end in _test.sh, so the CI step that runs every
# `git ls-files '*_test.sh'` skips it.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured.
#
# Needs the caller's REPO pointing to the repository root and flow/lib.sh
# sourced so this helper can invoke record_write.
#
# Provides:
#   ff_simple_write_record <analysis-json> <cell-pin> <upstream-text> <dest-json> <root-args...>
#       load <analysis-json>, attach pinned_asap7sc7p5t_28 and
#       later_upstream_check, and pipe the assembled JSON through
#       record_write <dest-json> <root-args...> under pipefail so a
#       failure on either side of the pipeline propagates non-zero.

ff_simple_write_record() {  # analysis-json cell-pin upstream-text dest-json root-args...
  [[ $# -ge 4 ]] || {
    echo "usage: ff_simple_write_record <analysis-json> <cell-pin> <upstream-text> <dest-json> --scratch <dir> [--asap7 <dir>] [--routed-export <dir>] --repo <dir> --home <dir>" >&2
    return 2
  }
  local src="$1" pin="$2" upstream="$3" dest="$4"
  shift 4
  (
    set -euo pipefail
    python3 -I - "$src" "$pin" "$upstream" <<'PY' | record_write "$dest" "$@"
import json, sys
src, pin, upstream = sys.argv[1:]
with open(src, encoding="utf-8") as f:
    rec = json.load(f)
rec["pinned_asap7sc7p5t_28"] = pin
rec["later_upstream_check"] = upstream
print(json.dumps(rec))
PY
  )
}
