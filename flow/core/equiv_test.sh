#!/usr/bin/env bash
# Offline self-test of flow/core/equiv_lib.py's decisions: module extraction,
# verdict and exit mapping, register counts, the refusals that run no proof
# (hash mismatch, no module boundary, failed cell-model check), the register
# map each module's request carries, the check that each proof imported the
# cells as tested, the tie-off diagnostic's rewrite, and the pairing rules of
# flow/core/equiv_map.py. Stand-in tools replace klt, yosys, iverilog and vvp,
# so it needs no PDK or network. The planted wrapper is also exercised with
# a stand-in proof driver. The live negative control is
# flow/core/equiv_planted.sh.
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
confirmed = {"status": "counterexample", "counterexample": {"confirmed_by_simulation": True}}
print("verdicts", v(0, {"status": "equivalent"}), v(3, confirmed),
      v(4, {"status": "inconclusive"}), v(1, {"error": "x"}), v(None, {}), v(1, {"status": "equivalent"}))
unconfirmed = [None, {}, {"confirmed_by_simulation": None}, {"confirmed_by_simulation": False},
               {"confirmed_by_simulation": 1}, {"confirmed_by_simulation": "true"}]
print("unconfirmed", all(v(3, dict(confirmed, counterexample=c)) == "inconclusive" for c in unconfirmed))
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
eq "a mismatch needs an explicitly confirmed replay" True "$(got unconfirmed)"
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

# The register map's pairing rules and the diagnostic's rewrite, on small values.
out="$(python3 -I - "$HERE/equiv_map.py" "$HERE/equiv_lib.py" <<'PY'
import runpy, sys
m = runpy.run_path(sys.argv[1])
full = 0b11111111
gold = {"a": 0b00001111, "b": 0b00110011, "c": 0b00110011, "s[0]": 0b01010101, "s[1]": 0b00000111}
gate = {"_1_": full ^ gold["a"], "_2_": gold["b"], "_3_": full & ~gold["s[0]"] & ~gold["s[1]"]}
mapping, unresolved, unpaired, inverted = m["match"](gold, gate, full)
print("mapping", mapping, inverted)
print("unresolved", unresolved)
print("unpaired", unpaired)
print("onehot", m["one_hot"](gold, gate, unresolved, unpaired, full))
twice = m["match"]({"a": gold["a"]}, {"_1_": gold["a"], "_2_": gold["a"]}, full)
print("claimed", twice[0], twice[2])

lib = runpy.run_path(sys.argv[2])
cell = """library (l) {
cell (DFFASRHQNx1_ASAP7_75t_R) {
  ff (IQN,IQNN) {
    clear : "!SETN";
    clear_preset_var1 : L;
    preset : "!RESETN";
  }
  pin (RESETN) { direction : input; }
  pin (SETN) { direction : input; timing () { x : 1; } }
}
}
"""
ff = "  DFFASRHQNx1_ASAP7_75t_R _9_ (\n    .CLK(c),\n    .RESETN(rst_ni),\n    .SETN(_1_)\n  );\n"
tie = "  TIEHIx1_ASAP7_75t_R _8_ (\n    .H(_1_)\n  );\n"
gate, new, count = lib["specialise_ties"](tie + ff, cell)
derived = new[new.index("cell (DIAG_NO_SETN)"):]
print("tied", count, "DIAG_NO_SETN _9_" in gate, ".SETN" in gate, ".RESETN(rst_ni)" in gate)
print("derived", "clear :" in derived, "pin (SETN)" in derived, 'preset : "!RESETN"' in derived, "clear_preset" in derived)
try:
    lib["specialise_ties"](ff, cell)
    print("untied accepted")
except ValueError:
    print("untied refused")
PY
)"
eq "a gate bit maps to the one gold bit it equals or complements" "{'_1_': 'a'} ['_1_']" "$(got mapping)"
eq "ambiguous and unmatched bits are left out" "{'_2_': ['b', 'c'], '_3_': []}" "$(got unresolved)"
eq "their gold bits are listed" "['b', 'c', 's[0]', 's[1]']" "$(got unpaired)"
eq "a re-encoded state bit is described" "{'_3_': 's==0'}" "$(got onehot)"
eq "two flip-flops claiming one bit map neither" "{} ['a']" "$(got claimed)"
eq "only the tied control is removed" "{'SETN': 1} True False True" "$(got tied)"
eq "derived cell keeps the live control" "False False True False" "$(got derived)"
eq "an untied flip-flop is not rewritten" "refused" "$(got untied)"

# The proof path with stand-in tools. klt reports the chosen Yosys executable
# and writes the Liberty reads for each proof. Only the decoder can return a
# planted counterexample, so the other modules exercise verdict precedence.
mkdir "$TMP/bin"
cat >"$TMP/bin/yosys" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == -V ]]; then echo "Yosys fixture"; exit; fi
script="$3"; [[ "$2" == -s ]] && script="$(cat "$3")"
out="${script%\"*}"; out="${out##*\"}"
case "$out" in
  *.json) echo '{"modules": {"cve2_decoder": {}, "cve2_alu": {}, "cve2_controller": {}}}' >"$out" ;;
  *) printf 'module %s (a);\nendmodule\n' DFFASRHQNx1_ASAP7_75t_R DLLx1_ASAP7_75t_R >"$out" ;;
esac
SH
cat >"$TMP/bin/proof-yosys" <<'SH'
#!/usr/bin/env bash
echo "$3" >>"$YOSYS_CALLS"
exec yosys "$@"
SH
printf '#!/bin/sh\n' >"$TMP/bin/iverilog"
cat >"$TMP/bin/vvp" <<'SH'
#!/bin/sh
case "$1" in *proof*) echo "BAD=${FAKE_BAD:-0}" ;; *) echo "BAD=2" ;; esac
SH
cat >"$TMP/bin/klt" <<'PY'
#!/usr/bin/env python3
import json
import os
import sys
from pathlib import Path

if sys.argv[1] == "version":
    if sys.argv[2:] == ["--format", "json"]:
        print(json.dumps({"git_commit": os.environ.get("FIXTURE_COMMIT")}))
    else:
        print("klt fixture")
    sys.exit(0)
if sys.argv[1:3] == ["env-provenance", "emit"]:
    print(json.dumps({"python_version": "3.14.2"}))
    sys.exit(0)

work = Path.cwd()
reads, binary = "faithful", os.environ["KLT_YOSYS_BINARY"]
drift = os.environ.get("FAKE_DRIFT")
if work.name == "cell_probe" and drift == "unknown":
    binary = None
if work.name != "cell_probe":
    if drift == "import":
        reads = "different"
    if drift == "binary":
        binary = "/other/yosys"
artifacts = work / ".klt" / "equiv"
artifacts.mkdir(parents=True, exist_ok=True)
(artifacts / "equiv_seq_stage1.ys").write_text(
    f"design -stash gold_design\nread_liberty {reads}\nread_verilog gate.v\n")
report = {"status": "equivalent", "yosys_binary": binary}
if work.name == "cve2_decoder" and "FAKE_REPLAY" in os.environ:
    replay = json.loads(os.environ["FAKE_REPLAY"])
    report.update(status="counterexample", counterexample={"confirmed_by_simulation": replay})
    if replay is None:
        report["diagnostics"] = [{"code": "simulation_unavailable"}]
    print(json.dumps(report))
    raise SystemExit(3)
print(json.dumps(report))
PY
chmod +x "$TMP"/bin/*
printf 'module cve2_decoder(a);\nendmodule\nmodule cve2_alu(a);\nendmodule\n' >"$TMP/hier.v"
printf 'module cve2_controller(a);\n  input rst_ni;\n  DFFASRHQNx1_ASAP7_75t_R _7_ (\n  );\nendmodule\n' >>"$TMP/hier.v"
printf '  clear_preset_var1 : L;\nkept;\n' >"$TMP/raw.lib"
mkdir "$TMP/maps"
echo '{"gold_bits": 1, "gate_flip_flops": 1, "unresolved_gate": {}, "unpaired_gold": [], "register_map": {"_7_": "q"}}' \
  >"$TMP/maps/cve2_controller.map.json"
echo "converted_verilog: sha256:$(sha256sum "$TMP/gold.v" | cut -d' ' -f1)" >"$TMP/tv.txt"
prove() {  # name FAKE_BAD [FAKE_DRIFT] -> exit status; records in $TMP/<name>
  local rc=0
  KLT_YOSYS_BINARY="$TMP/bin/proof-yosys" YOSYS_CALLS="$TMP/$1.yosys.log" \
    PATH="$TMP/bin:$PATH" FAKE_BAD="$2" FAKE_DRIFT="${3:-0}" python3 -I "$HERE/equiv_lib.py" --netlist "$TMP/hier.v" \
    --gold "$TMP/gold.v" --liberty "$TMP/raw.lib" --tool-versions "$TMP/tv.txt" --klt klt --map-dir "$TMP/maps" \
    --module cve2_decoder --module cve2_alu --module cve2_controller \
    --work "$TMP/$1/w" --out "$TMP/$1" 2>/dev/null || rc=$?
  echo "$rc"
}
field() {  # file python-expression over the JSON `s`
  python3 -I -c 'import json, sys; s = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$TMP/$1" "$2"
}
verdicts='" ".join(m["verdict"] for m in s["modules"].values())'
eq "a proven netlist passes" 0 "$(prove fixed 0)"
eq "verdicts" "equivalent equivalent equivalent" "$(field fixed/summary.json "$verdicts")"
eq "the Liberty is passed as shipped" "$TMP/raw.lib" \
  "$(field fixed/cve2_controller.request.json 's["gate"]["liberty"]')"
eq "a module's request carries its own map" "{'_7_': 'q'}" \
  "$(field fixed/cve2_controller.request.json 's["register_map"]')"
for m in cve2_decoder cve2_alu; do
  eq "$m has no flip-flops, so no map" False "$(field "fixed/$m.request.json" '"register_map" in s')"
done
eq "the failing plain import is recorded" "False True" "$(field fixed/summary.json \
  '"%s %s" % (s["plain_read_liberty_model_matches"], s["sequential_cell_models_match_liberty"])')"
eq "a failed model check is not a pass" 3 "$(prove refused 1)"
ok_if "and proves nothing" test ! -e "$TMP/refused/cve2_decoder.json" -a ! -e "$TMP/refused/cve2_controller.json"
eq "a proof with another cell import is not a pass" 3 "$(prove drift 0 import)"
eq "drift verdicts" "inconclusive inconclusive inconclusive" "$(field drift/summary.json "$verdicts")"

eq "both cell checks use the Yosys selected by klt" \
  "$(printf '%s\n' "$TMP/fixed/w/cells_plain.ys" "$TMP/fixed/w/cells_proof.ys")" "$(cat "$TMP/fixed.yosys.log")"
eq "identical imports with a different proof executable give no verdict" 3 "$(prove other-yosys 0 binary)"
eq "the executable mismatch is recorded" False "$(field other-yosys/summary.json \
  's["modules"]["cve2_decoder"]["proof_used_checked_cell_import"]')"
eq "a probe without a resolved Yosys gives no verdict" 3 "$(prove missing-yosys 0 unknown)"
ok_if "no module runs with an unidentified probe executable" test ! -e "$TMP/missing-yosys/cve2_decoder.request.json"
eq "unavailable replay makes the run inconclusive" 3 "$(FAKE_REPLAY=null prove no-replay 0)"
eq "unavailable replay keeps its diagnostic" simulation_unavailable \
  "$(field no-replay/cve2_decoder.json 's["diagnostics"][0]["code"]')"

ok_if "map fields are checked before making a proof request" \
  python3 -I - "$HERE/equiv_lib.py" "$TMP/maps/cve2_controller.map.json" <<'PY'
import json, runpy, sys

validate = runpy.run_path(sys.argv[1])["validate_map"]
with open(sys.argv[2]) as src:
    valid = json.load(src)
cases = [None, [], {}]
for field in valid:
    missing_field = valid.copy()
    del missing_field[field]
    cases.append(missing_field)
for field, bad_values in {
    "gold_bits": [-1, True], "gate_flip_flops": [None, "1"],
    "register_map": [[], {"_7_": ""}, {"_7_": 7}],
    "unresolved_gate": [[], {"_7_": "q"}, {"_7_": [False]}], "unpaired_gold": ["q", [1]],
}.items():
    cases.extend(dict(valid, **{field: bad}) for bad in bad_values)
for case in cases:
    try:
        validate(case)
    except ValueError:
        continue
    sys.exit(f"accepted invalid map: {case}")
PY
echo '{}' >"$TMP/maps/cve2_controller.map.json"
eq "a bad map preserves an earlier confirmed mismatch" 1 "$(FAKE_REPLAY=true prove bad-map 0)"
eq "each module keeps its own verdict" "not_equivalent equivalent inconclusive" "$(field bad-map/summary.json "$verdicts")"
eq "the earlier counterexample report survives" True \
  "$(field bad-map/cve2_decoder.json 's["counterexample"]["confirmed_by_simulation"]')"
eq "the bad map is identified against its module" True \
  "$(field bad-map/summary.json '"register_map" in s["modules"]["cve2_controller"]["reason"]')"
ok_if "no proof runs with the bad map" test ! -e "$TMP/bad-map/cve2_controller.request.json"

# Exercise the planted-control entry point with parameterized module names
# and an equiv.sh stand-in replaying (or failing to emit) a summary.
fixture="$TMP/fixture/flow/core"
mkdir -p "$fixture"
cp "$HERE"/{equiv_lib.py,equiv_planted.sh} "$fixture/"
cat >"$fixture/equiv.sh" <<'SH'
#!/usr/bin/env bash
cp "$1" "$CAPTURE_NETLIST"
print_summary=0
has_out=0
for arg; do
  case "$arg" in --out) has_out=1 ;; --print-summary) print_summary=1 ;; esac
done
if [[ -n "${FAKE_SUMMARY:-}" && ( $has_out == 0 || $print_summary == 1 ) ]]; then
  cat "$FAKE_SUMMARY"
fi
exit "${FAKE_EXIT:-1}"
SH
chmod +x "$fixture/equiv.sh"
cat >"$TMP/planted.v" <<'V'
module \$paramod$ab\cve2_decoder (a);
  NAND2x2_ASAP7_75t_R nand_cell (a);
  AND2x2_ASAP7_75t_R d1 (a);
  AND2x2_ASAP7_75t_R d2 (a);
endmodule
module \$paramod\cve2_alu\P=1 (a);
  // AND2x2_ASAP7_75t_R comment (a);
  AND2x2_ASAP7_75t_R_extra other (a);
  AND2x2_ASAP7_75t_R a1 (a);
endmodule
V
control() {
  local rc=0
  CAPTURE_NETLIST="$TMP/planted-copy.v" "$fixture/equiv_planted.sh" "$TMP/planted.v" "$TMP" "$@" \
    >"$TMP/control.stdout" 2>"$TMP/control.stderr" || rc=$?
  echo "$rc"
}
eq "fresh confirmed decoder evidence passes without --out" 0 \
  "$(FAKE_SUMMARY="$TMP/bad-map/summary.json" control)"
ok_if "the default control still emits its summary" cmp -s "$TMP/bad-map/summary.json" "$TMP/control.stdout"
sed 's/AND2x2_ASAP7_75t_R d1/OR2x2_ASAP7_75t_R d1/' "$TMP/planted.v" >"$TMP/expected.v"
ok_if "only the first exact decoder cell is mutated" cmp -s "$TMP/expected.v" "$TMP/planted-copy.v"
eq "another module's mismatch cannot pass the ALU control" 1 \
  "$(FAKE_SUMMARY="$TMP/bad-map/summary.json" control --module cve2_alu)"
sed 's/AND2x2_ASAP7_75t_R a1/OR2x2_ASAP7_75t_R a1/' "$TMP/planted.v" >"$TMP/expected.v"
ok_if "the ALU parameter suffix resolves to the exact cell" cmp -s "$TMP/expected.v" "$TMP/planted-copy.v"
eq "a setup failure with no summary fails the control" 1 "$(control)"
eq "old records in --out cannot pass the control" 1 "$(control --out "$TMP/bad-map")"
eq "a current confirmed replay also passes with --out" 0 \
  "$(FAKE_SUMMARY="$TMP/bad-map/summary.json" control --out "$TMP/current")"
eq "the control also requires the proof's mismatch exit" 1 \
  "$(FAKE_SUMMARY="$TMP/bad-map/summary.json" FAKE_EXIT=3 control)"
# Even if a broken wrapper claims a mismatch, the planted check requires replay.
sed 's/"replay_confirmed": true/"replay_confirmed": false/' "$TMP/bad-map/summary.json" >"$TMP/unconfirmed.json"
eq "a claimed mismatch without replay fails the control" 1 "$(FAKE_SUMMARY="$TMP/unconfirmed.json" control)"

# Run the public driver with the same proof stand-ins. Only source acquisition,
# conversion and PDK extraction are stubbed; publication uses the real helpers.
# shellcheck source=flow/core/core_test_lib.sh
source "$HERE/core_test_lib.sh"
FX="$TMP/fixture"
FA="$TMP/asap7"
init_asap7_fixture
mkdir -p "$FX/spec" "$FX/rtl"
printf '| Upstream repo | %s |\n| Cell library | %s |\n' "$SHA_UP" "$SHA_CELLS" >"$FX/spec/pdk-bringup.md"
touch "$FX/rtl/cve2_rv32imc_wrapper.sv" "$FX/reuse.lock.json"
cp "$HERE/../"{lib.sh,record_lib.py} "$FX/flow/"
cp "$HERE/"{equiv.sh,record_publish.sh} "$fixture/"
cp "$TMP/bin/proof-yosys" "$FX/"
printf '#!/bin/sh\necho "uv fixture"\n' >"$TMP/bin/uvx"
chmod +x "$TMP/bin/uvx"
cat >>"$FX/flow/lib.sh" <<'SH'
build_liberty_overlay() {
  mkdir -p "$2/lib"
  touch "$2/lib/${3}_SS.lib"
}
SH
cat >"$fixture/sv2v.sh" <<'SH'
sv2v_ensure() { SV2V=fixture SV2V_VERSION=fixture PIN_SV2V_SHA=fixture; }
sv2v_convert() { touch "$5"; }
SH
cat >"$fixture/fetch.sh" <<'SH'
#!/usr/bin/env bash
set -eu
# Schedule a second real caller after the first one's output preflight. Save
# its published files so the assertions can detect any write by the loser.
if [[ -n "${COMPETE_FOR:-}" ]]; then
  out="$COMPETE_FOR"
  unset COMPETE_FOR
  "$(dirname "$0")/equiv.sh" "$OTHER_NETLIST" "$PDK" --tool-versions "$VERSIONS" --module cve2_alu --out "$out"
  cp -r -- "$out" "$out.winner"
fi
if [[ -n "${COLLIDE_WITH:-}" ]]; then echo "occupied" >"$COLLIDE_WITH"; fi
exit "${FETCH_EXIT:-0}"
SH
chmod +x "$fixture/fetch.sh"
cp "$TMP/hier.v" "$TMP/other.v"
echo '// other input' >>"$TMP/other.v"
driver() {
  local rc=0
  PATH="$TMP/bin:$PATH" KLT_CMD=klt KLT_YOSYS_BINARY="$FX/proof-yosys" YOSYS_CALLS="$TMP/shell-yosys.log" \
    VERSIONS="$TMP/tv.txt" PDK="$FA" OTHER_NETLIST="$TMP/other.v" \
    "$fixture/equiv.sh" "$TMP/hier.v" "$FA" --tool-versions "$TMP/tv.txt" --module cve2_decoder "$@" \
    >"$TMP/driver.stdout" 2>"$TMP/driver.stderr" || rc=$?
  echo "$rc"
}
eq "a fetch failure gives the caller an inconclusive status" 3 "$(FETCH_EXIT=1 driver)"
eq "a file for --out is a refused invocation" 2 "$(driver --out "$TMP/hier.v")"
eq "a missing option value is a refused invocation" 2 "$(driver --out)"
eq "a confirmed mismatch reaches the public caller" 1 "$(FAKE_REPLAY=true driver)"
eq "the returned mismatch has a confirmed replay" True \
  "$(field driver.stdout 's["modules"]["cve2_decoder"]["replay_confirmed"]')"

commit=0123456789abcdef0123456789abcdef01234567
outdir="$TMP/records with spaces"
mkdir "$outdir"
touch "$outdir/keep"
eq "an existing directory can receive a confirmed record" 1 \
  "$(FIXTURE_COMMIT=$commit FAKE_REPLAY=true driver --out "$outdir" --print-summary)"
versions="$outdir/tool-versions.txt"
ok_if "the override identifies its own revision" grep -Fxq "klt_source:   $commit" "$versions"
ok_if "the Python version comes from the selected klt" grep -Fxq 'klt_python:   Python 3.14.2' "$versions"
ok_if "the version row identifies the override" grep -Fxq 'klt:          klt fixture  (KLT_CMD override)' "$versions"
ok_if "the configured default is separately labeled" grep -q '^klt_default_pin: .*@b37cfc81' "$versions"
ok_if "pre-existing unrelated files survive" test -f "$outdir/keep"
eq "a record already present is refused" 2 "$(driver --out "$outdir")"
eq "unavailable build metadata still permits a completed run" 0 "$(driver --out "$TMP/unknown")"
ok_if "a missing Git revision is explicit" grep -Fxq 'klt_source:   unknown' "$TMP/unknown/tool-versions.txt"

for initial in absent existing; do
  dest="$TMP/race-$initial"
  if [[ $initial == existing ]]; then mkdir "$dest"; fi
  eq "publisher losing the race ($initial destination) returns inconclusive" 3 \
    "$(COMPETE_FOR="$dest" FAKE_REPLAY=true driver --out "$dest" --print-summary)"
  ok_if "loser emits no mismatch summary" test ! -s "$TMP/driver.stdout"
  ok_if "the winning record is byte-identical after the collision" diff -r "$dest.winner" "$dest"
  eq "the winner has only its requested reports" \
    'cve2_alu.json cve2_alu.request.json summary.json tool-versions.txt' "$(dir_entries "$dest")"
  eq "the summary identifies the winning input" "$(sha256sum "$TMP/other.v" | cut -d' ' -f1)" \
    "$(field "race-$initial/summary.json" 's["netlist_sha256"]')"
done
# An existing directory is populated with exclusive links, summary last. If
# that link collides, rollback must remove only this run's earlier links.
dest="$TMP/partial"
mkdir "$dest"
eq "a late collision in an existing directory gives no mismatch verdict" 3 \
  "$(COLLIDE_WITH="$dest/summary.json" FAKE_REPLAY=true driver --out "$dest")"
eq "only the competing path remains after rollback" 'summary.json' "$(dir_entries "$dest")"
eq "the competing file keeps its contents" occupied "$(cat "$dest/summary.json")"

# A late failure while staging must leave the destination available for retry.
mv "$FX/reuse.lock.json" "$FX/saved.lock"
eq "failed provenance cannot deliver a confirmed verdict" 3 \
  "$(FAKE_REPLAY=true driver --out "$TMP/retry" --print-summary)"
ok_if "failed staging publishes no directory" test ! -e "$TMP/retry"
ok_if "failed staging emits no summary" test ! -s "$TMP/driver.stdout"
mv "$FX/saved.lock" "$FX/reuse.lock.json"
eq "the same destination can be retried" 1 "$(FAKE_REPLAY=true driver --out "$TMP/retry")"

test_summary equiv_test
