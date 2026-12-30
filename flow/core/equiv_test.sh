#!/usr/bin/env bash
# Offline self-test of flow/core/equiv_lib.py's decisions: module extraction,
# verdict and exit mapping, register counts, the two refusals that run no
# proof (hash mismatch, no module boundary), and the --raw-liberty and default
# proof paths against stand-in tools. Needs no PDK, klt, yosys or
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

# The proof path, with stand-ins for yosys, iverilog, vvp and a klt that always
# proves equivalence. FAKE_BAD=1 makes the cell-model check fail.
mkdir "$TMP/bin"
cat >"$TMP/bin/yosys" <<'SH'
#!/usr/bin/env bash
out="${3%\"}"; out="${out##*\"}"
case "$out" in
  *.json) echo '{"modules": {"cve2_decoder": {}, "cve2_alu": {}}}' >"$out" ;;
  *) printf 'module %s (a);\nendmodule\n' DFFASRHQNx1_ASAP7_75t_R DLLx1_ASAP7_75t_R >"$out" ;;
esac
SH
printf '#!/bin/sh\n' >"$TMP/bin/iverilog"
printf '#!/bin/sh\necho "BAD=${FAKE_BAD:-0}"\n' >"$TMP/bin/vvp"
printf '#!/bin/sh\necho "{\\"status\\": \\"equivalent\\"}"\n' >"$TMP/bin/klt"
chmod +x "$TMP"/bin/*
printf 'module cve2_decoder(a);\nendmodule\nmodule cve2_alu(a);\nendmodule\n' >"$TMP/hier.v"
printf '  clear_preset_var1 : L;\nkept;\n' >"$TMP/raw.lib"
echo "converted_verilog: sha256:$(sha256sum "$TMP/gold.v" | cut -d' ' -f1)" >"$TMP/tv.txt"
prove() {  # name FAKE_BAD [flag] -> exit status; records in $TMP/<name>
  local rc=0
  PATH="$TMP/bin:$PATH" FAKE_BAD="$2" python3 -I "$HERE/equiv_lib.py" --netlist "$TMP/hier.v" \
    --gold "$TMP/gold.v" --liberty "$TMP/raw.lib" --tool-versions "$TMP/tv.txt" --klt klt \
    --module cve2_decoder --module cve2_alu --work "$TMP/$1/w" --out "$TMP/$1" ${3:+"$3"} 2>/dev/null || rc=$?
  echo "$rc"
}
field() {  # name python-expression over the summary `s`
  python3 -I -c 'import json, sys; s = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' \
    "$TMP/$1/summary.json" "$2"
}
verdicts='" ".join(str((m["verdict"], m["klt_status"])) for m in s["modules"].values())'
diagnostic="('inconclusive', 'equivalent') ('inconclusive', 'equivalent')"
for bad in 0 1; do
  n="raw$bad"
  eq "raw mode never passes (FAKE_BAD=$bad)" 3 "$(prove "$n" "$bad" --raw-liberty)"
  eq "raw verdicts keep the klt status" "$diagnostic" "$(field "$n" "$verdicts")"
  eq "raw model check is recorded" "$([[ $bad == 0 ]] && echo True || echo False)" \
    "$(field "$n" 's["sequential_cell_models_match_liberty"]')"
  ok_if "raw proof uses the original Liberty" cmp -s "$TMP/raw.lib" "$TMP/$n/w/cells.lib"
  ok_if "raw mode writes the klt reports" test -s "$TMP/$n/cve2_decoder.json" -a -s "$TMP/$n/cve2_alu.json"
done
eq "corrected mode passes a proven netlist" 0 "$(prove fixed 0)"
eq "corrected verdicts" "('equivalent', 'equivalent') ('equivalent', 'equivalent')" "$(field fixed "$verdicts")"
eq "corrected mode refuses a failed model check" 3 "$(prove refused 1)"
ok_if "and proves nothing" test ! -e "$TMP/refused/cve2_decoder.json"

test_summary equiv_test
