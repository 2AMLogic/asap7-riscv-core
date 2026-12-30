#!/usr/bin/env bash
# Offline self-test of flow/core/equiv_lib.py's decisions: module extraction,
# verdict and exit mapping, register counts, and the two refusals that run no
# proof (hash mismatch, no module boundary). Needs no PDK, klt, yosys or
# network; the live negative control is flow/core/equiv_planted.sh.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=flow/core/test_result.sh
source "$HERE/test_result.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

out="$(python3 -I - "$HERE/equiv_lib.py" <<'PY'
import runpy, sys
m = runpy.run_path(sys.argv[1])
text = ("module \\$paramod$ab\\dec (a, y);\n  INVx1 _0_ (.A(a), .Y(y));\nendmodule\n"
        "module \\$paramod\\alu\\P=1 (a);\nendmodule\nmodule top(a);\n  dec2 u(a);\nendmodule\n")
mods = m["netlist_modules"](text)
name, body = m["extract"](mods, "dec")
print("name", name)
print("header", body.splitlines()[0])
print("alu", m["extract"](mods, "alu")[0])
print("missing", m["extract"](mods, "lsu")[0])
v = m["verdict"]
print("verdicts", v(0, {"status": "equivalent"}), v(3, {"status": "counterexample"}),
      v(4, {"status": "inconclusive"}), v(1, {"error": "x"}), v(None, {}), v(1, {"status": "equivalent"}))
o = m["overall"]
print("exits", o(["equivalent"]), o(["equivalent", "inconclusive"]), o(["inconclusive", "not_equivalent"]), o([]))
r = m["register_count"]
print("regs", r({}), "|", r({"coverage": {"registers": {"gold": 0, "gate": 0, "compared": 0}}}))
PY
)"
got() { sed -n "s/^$1 //p" <<<"$out"; }
eq "parameterised module found by base name" '$paramod$ab\dec' "$(got name)"
eq "extracted header carries the base name" 'module dec (a, y);' "$(got header)"
eq "name-encoded parameters" '$paramod\alu\P=1' "$(got alu)"
eq "missing boundary" None "$(got missing)"
eq "only exit 0 + equivalent passes" \
  "equivalent not_equivalent inconclusive inconclusive inconclusive inconclusive" "$(got verdicts)"
eq "exit mapping" "0 3 1 3" "$(got exits)"
eq "register count never invented" "not reported | not applicable (no registers)" "$(got regs)"

printf 'module cve2_rv32imc_wrapper(a);\nendmodule\n' >"$TMP/flat.v"
: >"$TMP/gold.v"
run() {  # recorded-hash -> exit status
  echo "converted_verilog: sha256:$1" >"$TMP/tv.txt"
  local rc=0
  python3 -I "$HERE/equiv_lib.py" --netlist "$TMP/flat.v" --gold "$TMP/gold.v" --liberty /nonexistent \
    --tool-versions "$TMP/tv.txt" --klt false --work "$TMP/w" --out "$TMP/o" 2>"$TMP/err" || rc=$?
  echo "$rc"
}
eq "flattened netlist is not a pass" 3 "$(run "$(sha256sum "$TMP/gold.v" | cut -d' ' -f1)")"
ok_if "and says why" grep -q 'no requested module boundary' "$TMP/err"
eq "gold hash mismatch is not a pass" 3 "$(run "$(printf '0%.0s' {1..64})")"
ok_if "and says why" grep -q 'does not match' "$TMP/err"

test_summary equiv_test
