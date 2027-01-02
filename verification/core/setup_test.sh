#!/usr/bin/env bash
# Self-test for the two setup modes of verification/core/setup.sh (issue #200)
# and the paths.env each of them publishes.
#
# `setup.sh --rtl` skips the ASAP7 cell-model downloads and hash checks; the
# RTL entry points (run.sh --core, fv.sh, lockstep.sh) use it. A gate run in
# the same checkout still reads the cell metadata before its simulation
# (archtest_common.gate_sources) and after it (runner.write_record), so both
# modes must publish the same keys and an --rtl run must never leave the file
# truncated or without them (#209). These cases pin that, and that an RTL cold
# start requests no model at all while a gate cold start fails on a missing or
# corrupt one.
#
# Needs no network and no toolchain: the cases run the real setup.sh in a
# scratch tree holding copies of the files it sources, with every download
# already in place (a throwaway git repo at the pinned arch-test commit, stub
# tool binaries, hash-matching stand-in cell models) and a curl on PATH that
# refuses and logs every request. The two Python consumers run against the
# published paths.env with cocotb, cocotb_tools and iverilog stood in, so the
# tracked verification/build/ is never read or written.
#
# usage: verification/core/setup_test.sh
# Exit status: 0 every case passed; 1 a case failed.
set -uo pipefail

SELF_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=flow/core/test_result.sh
source "$SELF_REPO/flow/core/test_result.sh"

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/asap7-setuptest.XXXXXX")" || exit 1
trap 'rm -rf "$SCRATCH"' EXIT

R="$SCRATCH/repo"
CORE="$R/verification/core"
B="$R/verification/build"
BIN="$SCRATCH/bin"
CURLS="$SCRATCH/curls"
OUT="$SCRATCH/out"
ERR="$SCRATCH/err"
mkdir -p "$CORE" "$R/flow/core" "$R/spec" "$R/flow/core/records/2026-11-14" "$BIN"
cp "$SELF_REPO/verification/lib.sh" "$SELF_REPO/verification/tool-versions.txt" "$R/verification/"
cp "$SELF_REPO/verification/core/setup.sh" "$SELF_REPO/verification/core/archtest_common.py" \
   "$SELF_REPO/verification/core/runner.py" "$SELF_REPO/verification/core/excluded.json" "$CORE/"
cp "$SELF_REPO/fetch_checked.sh" "$R/"
cp "$SELF_REPO/flow/core/sv2v.sh" "$R/flow/core/"
cp "$SELF_REPO/spec/core.md" "$R/spec/"
: >"$R/flow/core/records/2026-11-14/netlist.v"

PINF="$R/verification/tool-versions.txt"
pinv() { sed -n "s/^$1=//p" "$PINF"; }

# Every download curl would make is refused and logged; the inputs below are
# already in place, so only a cell-model request can reach it. runner.write_record
# reads the Icarus banner for its tools block.
cat >"$BIN/curl" <<'EOF'
#!/bin/sh
echo "$*" >>"$SETUP_TEST_CURLS"
exit 22
EOF
printf '#!/bin/sh\necho "Icarus Verilog version 13.0 (setup_test.sh stand-in)"\n' >"$BIN/iverilog"
chmod +x "$BIN/curl" "$BIN/iverilog"
export PATH="$BIN:$PATH" SETUP_TEST_CURLS="$CURLS"
: >"$CURLS"
model_requests() { grep -c 'asap7sc7p5t_' "$CURLS" || true; }

# Throwaway arch-test checkout, its commit written into the scratch pins.
AT="$B/riscv-arch-test"
mkdir -p "$AT"
git -C "$AT" init -q
git -C "$AT" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m t
sed -i "s/^riscv_arch_test_commit=.*/riscv_arch_test_commit=$(git -C "$AT" rev-parse HEAD)/" "$PINF"

stub() {  # path body
  mkdir -p "$(dirname "$1")"
  printf '#!/bin/sh\n%s\n' "$2" >"$1"
  chmod +x "$1"
}
stub "$B/sail-riscv/$(pinv sail_riscv_release)/sail-riscv-Linux-x86_64/bin/sail_riscv_sim" 'exit 0'
GREL="$(pinv riscv_gcc_release)"
stub "$B/riscv-gcc/$GREL/xpack-riscv-none-elf-gcc-${GREL#v}/bin/riscv-none-elf-gcc" 'exit 0'
LREL="$(pinv llvm_release)"
stub "$B/llvm/$LREL/LLVM-$LREL-Linux-X64/bin/clang-${LREL%%.*}" "echo 'clang version $LREL'"
mkdir -p "$B/cve2/upstream/rtl"
: >"$B/cve2/upstream/rtl/cve2_top.sv"
# The sv2v pin, read with the scope sv2v_read_pin uses.
SV2V_PIN="$(awk 'index($0, "**sv2v (decision 0010):**"){f=1} f{print} f&&/^$/{exit}' "$R/spec/core.md" \
  | grep -o 'sv2v v[0-9][0-9.]*' | head -1 | cut -d' ' -f2)"
[ -n "$SV2V_PIN" ] || { echo "setup_test.sh: no sv2v pin in spec/core.md" >&2; exit 1; }
stub "$B/sv2v/$SV2V_PIN/sv2v-Linux/sv2v" "echo 'sv2v $SV2V_PIN'"

# The modules runner.py imports: cocotb_tools at import time, cocotb inside write_record.
PY="$SCRATCH/py"
mkdir -p "$PY/cocotb" "$PY/cocotb_tools"
echo '__version__ = "setup_test.sh stand-in"' >"$PY/cocotb/__init__.py"
: >"$PY/cocotb_tools/__init__.py"
echo 'def get_runner(*a, **k): raise NotImplementedError' >"$PY/cocotb_tools/runner.py"

CELLS_COMMIT="$(pinv asap7_cells_commit)"
CELLS="$B/asap7-cells/$CELLS_COMMIT"
CELL_GROUPS="$(sed -n 's/^asap7_cells_\(.*\)_sha256=.*/\1/p' "$PINF")"
NGROUPS="$(printf '%s\n' "$CELL_GROUPS" | wc -l)"
GROUPS_CSV="$(printf '%s\n' "$CELL_GROUPS" | paste -sd, -)"
FIRST="$(printf '%s\n' "$CELL_GROUPS" | head -1)"
LAST="$(printf '%s\n' "$CELL_GROUPS" | tail -1)"

add_cells() {  # hash-matching stand-in models, their sha256s written into the scratch pins
  local g
  mkdir -p "$CELLS"
  for g in $CELL_GROUPS; do
    printf 'module asap7sc7p5t_%s; endmodule\n' "$g" >"$CELLS/asap7sc7p5t_$g.v"
    sed -i "s/^asap7_cells_${g}_sha256=.*/asap7_cells_${g}_sha256=$(sha256sum "$CELLS/asap7sc7p5t_$g.v" | cut -d' ' -f1)/" "$PINF"
  done
}

run_setup() {  # setup.sh args... : exit status; stderr in $ERR
  bash "$CORE/setup.sh" "$@" >"$OUT" 2>"$ERR"
}
expect_fail() {  # want-substring what : full setup exits 1 naming <want-substring>
  local rc=0
  run_setup || rc=$?
  if [ "$rc" -eq 1 ] && grep -qF "$1" "$ERR"; then
    ok "full setup fails on the $2, naming it"
  else
    no "full setup on the $2: exit $rc, stderr: $(cat "$ERR")"
  fi
}
keys() { sed 's/=.*//' "$B/paths.env" | LC_ALL=C sort | paste -sd' ' -; }
temp_files() { find "$B" -maxdepth 1 -name 'paths.env.*' | wc -l; }
ALL_KEYS="ASAP7_CELLS_COMMIT AT CELLS CELL_GROUPS CLANG CVE2 GCC RISCV_ARCH_TEST_COMMIT SAIL SAIL_RISCV_RELEASE SV2V"

echo "# 1. --rtl on a cold build: no cell model, every download refused"
rc=0; run_setup --rtl || rc=$?
eq "--rtl setup exits 0" "0" "$rc"
eq "--rtl requests no cell model" "0" "$(model_requests)"
eq "--rtl publishes every key, the gate metadata included" "$ALL_KEYS" "$(keys)"
eq "CELL_GROUPS is the pin order, comma-separated" "$GROUPS_CSV" "$(sed -n 's/^CELL_GROUPS=//p' "$B/paths.env")"
eq "ASAP7_CELLS_COMMIT is the pinned commit" "$CELLS_COMMIT" "$(sed -n 's/^ASAP7_CELLS_COMMIT=//p' "$B/paths.env")"
ok_if "no cell model is fetched" test ! -e "$CELLS"
cp "$B/paths.env" "$SCRATCH/paths.rtl"

echo
echo "# 2. full setup on the same cold build fails on the first missing model"
expect_fail "asap7sc7p5t_$FIRST.v" "missing model ($FIRST)"
eq "one model request was made" "1" "$(model_requests)"
ok_if "the refused download leaves no partial file" test -z "$(find "$CELLS" -name '*.part' 2>/dev/null)"
ok_if "the failed full setup leaves paths.env as --rtl wrote it" cmp -s "$SCRATCH/paths.rtl" "$B/paths.env"

echo
echo "# 3. with the models in place, full setup checks every hash and publishes the same file"
add_cells
: >"$CURLS"
rc=0; run_setup || rc=$?
eq "full setup exits 0" "0" "$rc"
eq "a warm cache requests no download" "0" "$(model_requests)"
ok_if "full and --rtl publish paths.env byte for byte" cmp -s "$SCRATCH/paths.rtl" "$B/paths.env"
cp "$B/paths.env" "$SCRATCH/paths.full"

echo
echo "# 4. --rtl after a full setup: the gate consumers still use the prepared models"
run_setup --rtl || no "--rtl after a full setup exits non-zero: $(cat "$ERR")"
ok_if "paths.env is unchanged by the --rtl run" cmp -s "$SCRATCH/paths.full" "$B/paths.env"
# The two reads a gate run makes around its simulation, archtest_common.gate_sources
# before it and runner.write_record after it, against the file --rtl just rewrote.
python3 -I - "$CORE" "$PY" "$SCRATCH" <<'PYEOF' >"$SCRATCH/consumers"
import json
import sys
from pathlib import Path

core, stubs, scratch = sys.argv[1:4]
sys.path[:0] = [core, stubs]
from archtest_common import NETLIST, gate_sources, paths  # noqa: E402
import runner  # noqa: E402

p = paths()
srcs = gate_sources(p)
models, netlist = srcs[:-1], srcs[-1]
print(f"present={sum(Path(s).is_file() for s in models)}")
print(f"order={'yes' if [s.name for s in models] == [f'asap7sc7p5t_{g}.v' for g in p['CELL_GROUPS'].split(',')] and netlist == NETLIST else 'no'}")
# prepare() has made the run dir by the time a real run reaches write_record.
run = Path(scratch) / "run"
run.mkdir()
runner.write_record(run, False, ["I-add-01"], 0, [], srcs)
record = json.loads((run / "record.json").read_text())
files = record["cell_models"]
print(f"files={' '.join(sorted(files['files']))}")
print(f"digests={' '.join(files['files'][s.name] for s in models)}")
print(f"netlist={record['netlist']['sha256']}")
print(f"commit={files['asap7sc7p5t_28_commit']}")
PYEOF
eq "gate_sources finds every prepared model present" "$NGROUPS" "$(sed -n 's/^present=//p' "$SCRATCH/consumers")"
eq "gate_sources lists them in pin order, then the netlist" "yes" "$(sed -n 's/^order=//p' "$SCRATCH/consumers")"
eq "write_record hashes every prepared model" \
  "$(for g in $CELL_GROUPS; do printf 'asap7sc7p5t_%s.v\n' "$g"; done | LC_ALL=C sort | paste -sd' ' -)" \
  "$(sed -n 's/^files=//p' "$SCRATCH/consumers")"
eq "each recorded model digest is that model's pinned sha256, in pin order" \
  "$(for g in $CELL_GROUPS; do pinv "asap7_cells_${g}_sha256"; done | paste -sd' ' -)" \
  "$(sed -n 's/^digests=//p' "$SCRATCH/consumers")"
eq "the recorded netlist digest is the netlist's sha256" \
  "$(sha256sum "$R/flow/core/records/2026-11-14/netlist.v" | cut -d' ' -f1)" \
  "$(sed -n 's/^netlist=//p' "$SCRATCH/consumers")"
eq "the record cites the pinned cell commit" "$CELLS_COMMIT" "$(sed -n 's/^commit=//p' "$SCRATCH/consumers")"

echo
echo "# 5. full setup after an --rtl setup re-checks the models and changes nothing"
run_setup || no "full setup after --rtl exits non-zero: $(cat "$ERR")"
ok_if "paths.env is still the same file" cmp -s "$SCRATCH/paths.full" "$B/paths.env"
eq "a sound cache is not re-downloaded" "0" "$(model_requests)"

echo
echo "# 6. a corrupt model: full setup refuses it, --rtl does not look"
cp "$CELLS/asap7sc7p5t_$LAST.v" "$SCRATCH/model.orig"
printf 'corrupt\n' >>"$CELLS/asap7sc7p5t_$LAST.v"
: >"$CURLS"
expect_fail "asap7sc7p5t_$LAST.v" "corrupt model ($LAST)"
eq "the corrupt model is requested again" "1" "$(model_requests)"
run_setup --rtl || no "--rtl with a corrupt model exits non-zero: $(cat "$ERR")"
eq "--rtl does not request the corrupt model" "1" "$(model_requests)"
cp "$SCRATCH/model.orig" "$CELLS/asap7sc7p5t_$LAST.v"
: >"$CURLS"
run_setup || no "full setup exits non-zero once the model is sound again: $(cat "$ERR")"
eq "a restored model needs no download" "0" "$(model_requests)"

echo
echo "# 7. an unknown argument is refused before anything is written"
rc=0; run_setup --gate || rc=$?
eq "an unknown argument exits 2" "2" "$rc"
ok_if "the usage names the one accepted flag" grep -qF 'usage: setup.sh [--rtl]' "$ERR"
ok_if "paths.env is untouched" cmp -s "$SCRATCH/paths.full" "$B/paths.env"

echo
echo "# 8. first creation follows umask; replacement keeps the existing mode"
rm -f "$B/paths.env"
(umask 077; run_setup) || no "full setup under 077 failed: $(cat "$ERR")"
eq "full setup under 077 creates a private file" "600" "$(stat -c %a "$B/paths.env")"
(umask 022; run_setup) || no "full setup under 022 failed: $(cat "$ERR")"
eq "full setup under 022 preserves the private mode" "600" "$(stat -c %a "$B/paths.env")"

rm -f "$B/paths.env"
(umask 022; run_setup) || no "full setup under 022 failed: $(cat "$ERR")"
eq "full setup under 022 creates a shared file" "644" "$(stat -c %a "$B/paths.env")"
echo 'AT=stale' >"$B/paths.env"
(umask 077; run_setup --rtl) || no "--rtl setup under 077 failed: $(cat "$ERR")"
eq "--rtl setup under 077 preserves the shared mode" "644" "$(stat -c %a "$B/paths.env")"
ok_if "--rtl replaces stale paths with the current pins" cmp -s "$SCRATCH/paths.full" "$B/paths.env"
eq "no paths.env.* staging file remains" "0" "$(temp_files)"

echo
echo "# 9. pins changed after the inputs are selected are not published"
# setup.sh runs the sv2v version check after it has selected the arch-test
# checkout and Sail, so the stub rewrites both pins between the two.
cp "$PINF" "$SCRATCH/pins.orig"
SV2V_STUB="$B/sv2v/$SV2V_PIN/sv2v-Linux/sv2v"
stub "$SV2V_STUB" "sed -i -e 's/^riscv_arch_test_commit=.*/riscv_arch_test_commit=changed/' \
  -e 's/^sail_riscv_release=.*/sail_riscv_release=changed/' '$PINF'
echo 'sv2v $SV2V_PIN'"
rm -f "$B/paths.env"
run_setup || no "full setup with pins changing mid-run exits non-zero: $(cat "$ERR")"
eq "the stub changed both pins" "changed changed" "$(pinv riscv_arch_test_commit) $(pinv sail_riscv_release)"
eq "the published arch-test commit is the prepared checkout's" \
  "$(git -C "$AT" rev-parse HEAD)" "$(sed -n 's/^RISCV_ARCH_TEST_COMMIT=//p' "$B/paths.env")"
eq "the published Sail release is the selected binary's" \
  "$B/sail-riscv/$(sed -n 's/^SAIL_RISCV_RELEASE=//p' "$B/paths.env")/sail-riscv-Linux-x86_64/bin/sail_riscv_sim" \
  "$(sed -n 's/^SAIL=//p' "$B/paths.env")"
cp "$SCRATCH/pins.orig" "$PINF"
stub "$SV2V_STUB" "echo 'sv2v $SV2V_PIN'"

echo
test_summary verification/core/setup_test.sh
