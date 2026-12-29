#!/usr/bin/env bash
# Core synthesis flow: fetch the pinned CVE2 closure (hash-checked), convert it
# with the pinned sv2v, and run `klt synthesize` of the RV32IMC wrapper against
# the ratified RVT-only asap7sc7p5t_28 SS Liberty. Writes the gate-level netlist
# and the synthesis record under flow/core/records/<date>/, or, with --check,
# regenerates the netlist and byte-compares it with the newest committed
# synthesis record -- the newest flow/core/records/<date>/ that holds a
# netlist.v (a later directory written by a netlist-less flow does not take
# over the selection).
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured. Synthesis
# claims no timing: the clock constraint is passed to the tool and the report's
# `timing` field is null.
#
# usage: flow/core/synth.sh <asap7-checkout>            write a new dated record
#        flow/core/synth.sh <asap7-checkout> --check    regenerate and compare
#        (the checkout may be given as $ASAP7_DIR instead of an argument)
#
# ABC constraint experiment (issue #454): --variant abc-control|abc-load writes
# to (or, with --check, compares against) flow/core/records/<date>/<variant>/.
# A netlist one level down is selected by no other flow (par.sh, lvs.sh and the
# default --check read only <date>/netlist.v). abc-control sends the default
# request; abc-load adds constraints.abc_constr, so the two differ in nothing
# else.
#
# Structure experiment (issue #458), same --variant mechanics:
#   adder-<arch>           adds request.arithmetic.adders = <arch> (kogge-stone,
#                          sklansky or han-carlson). Requires klt to select
#                          <arch> and prove equivalence at each reported width.
#   flatten                `klt synthesize` has no request field for flattening
#   flatten-adder-<arch>   (klayout-tools), so after it has run, the run script
#                          it wrote is replayed by yosys twice: unmodified, which
#                          must reproduce klt's netlist, and with -flatten added
#                          to its `synth` command, which is the recorded netlist.
#
# <asap7-checkout> is The-OpenROAD-Project/asap7 at the pin in
# spec/pdk-bringup.md section 1; only the asap7sc7p5t_28 submodule is read, at
# its pinned commit. The script refuses any other checkout.
#
# Environment:
#   RECORD_DATE   record directory name (default: today, UTC). The script
#                 refuses to write into a directory that already has records.
#   KLT_CMD       klt to run (default: the release pinned in spec/core.md, via uvx)
#   SV2V          sv2v binary (default: the pinned release, downloaded into
#                 flow/build/sv2v and checked against its pinned sha256)
#   KEEP_SCRATCH=1  keep the scratch directory
#
# Exit status: 0 ok (and, with --check, byte-identical); 1 a step failed or
# --check found a difference; 2 refused invocation -- including --check finding
# no committed netlist to compare against at all (a refusal, not a difference).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
TOP=cve2_rv32imc_wrapper
WRAPPER="$REPO/rtl/$TOP.sv"
CELL_LIB=asap7sc7p5t_28_R
CORNER=SS

# abc-load inputs: ABC_DRIVER_CELL and ABC_LOAD_IN_FF of
# The-OpenROAD-Project/OpenROAD-flow-scripts
# 11aa833a11488c3a540a1d8eb4caa23fd22df703 flow/platforms/asap7/config.mk (the
# revision par_request's wire RC comes from), RVT flavour. The load is in fF.
ABC_DRIVING_CELL=BUFx2_ASAP7_75t_R
ABC_LOAD_FF=3.898

CHECK=0
VARIANT=""
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1 ;;
    --variant)
      [[ "${2:-}" =~ ^(abc-control|abc-load|flatten|(flatten-)?adder-(kogge-stone|sklansky|han-carlson))$ ]] \
        || die "--variant takes abc-control, abc-load, flatten or [flatten-]adder-<kogge-stone|sklansky|han-carlson>"
      VARIANT="$2"; shift ;;
    -*) die "unknown option: $1" ;;
    *) ARGS+=("$1") ;;
  esac
  shift
done
[[ ${#ARGS[@]} -le 1 ]] || die "usage: flow/core/synth.sh [<asap7-checkout>] [--check]"
ASAP7_ARG="${ARGS[0]:-${ASAP7_DIR:-}}"
[[ -n "$ASAP7_ARG" ]] || die "usage: flow/core/synth.sh <asap7-checkout> [--check] (or set ASAP7_DIR)"
[[ -d "$ASAP7_ARG" ]] || die "not a directory: $ASAP7_ARG"
ASAP7="$(cd "$ASAP7_ARG" && pwd)"

# ---- pins, read from the spec -------------------------------------------
# Label-anchored and fail-closed (flow/lib.sh); PIN_KLT is the same read the
# smoke flow makes, so the two scripts cannot drift onto different releases.
PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
PIN_KLT="$(spec_klt_pin)" || exit 1

check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"

klt_cmd "$PIN_KLT"
BUILD="$REPO/flow/build"
setup_scratch core

# ---- output directory (never overwrite) ---------------------------------
if [[ $CHECK == 0 && -z "$VARIANT" ]]; then
  new_record_dir core
elif [[ $CHECK == 0 ]]; then
  DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
  OUT="$REPO/flow/core/records/$DATE/$VARIANT"
  ! compgen -G "$OUT/*.json" >/dev/null \
    || die "records already exist in flow/core/records/$DATE/$VARIANT; set RECORD_DATE to a new label (records are append-only evidence)"
  mkdir -p "$OUT"
else
  DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
  OUT="$REPO/flow/core/records/$DATE"
fi

# ---- 1. fetch, hash-checked ----------------------------------------------
UP="$SCRATCH/upstream"
"$REPO/flow/core/fetch.sh" "$UP" >&2

# ---- 2. pinned sv2v ---------------------------------------------------------
# shellcheck source=flow/core/sv2v.sh
source "$REPO/flow/core/sv2v.sh"
sv2v_ensure "$BUILD"

# ---- 3. SystemVerilog -> Verilog ------------------------------------------
# One shared conversion (flow/core/sv2v.sh), also used by verification/core/archtest_common.py.
W="$SCRATCH/work"; mkdir -p "$W"
sv2v_convert "$SV2V" "$UP" "$WRAPPER" "$TOP" "$W/$TOP.v"
iverilog -g2012 -s "$TOP" -o "$W/$TOP.vvp" "$W/$TOP.v"
echo "synth.sh: sv2v + Icarus elaboration ok" >&2

# ---- 4. PDK overlay in scratch: merged RVT SS Liberty --------------------
PDK="$SCRATCH/pdk"; mkdir -p "$PDK/libs/$CELL_LIB"
build_liberty_overlay "$ASAP7" "$PDK" "$CELL_LIB" "$CORNER"

# ---- 5. klt synthesize ------------------------------------------------------
ABC_CONSTR=""
[[ "$VARIANT" != abc-load ]] \
  || ABC_CONSTR=",\"abc_constr\":{\"driving_cell\":\"$ABC_DRIVING_CELL\",\"load_ff\":$ABC_LOAD_FF}"
FLATTEN=0
[[ "$VARIANT" != flatten* ]] || FLATTEN=1
ADDER=""
[[ "$VARIANT" != *adder-* ]] || ADDER="${VARIANT#*adder-}"
ARITHMETIC=""
[[ -z "$ADDER" ]] || ARITHMETIC=",\"arithmetic\":{\"adders\":\"$ADDER\"}"
cat >"$W/synth.req.json" <<JSON
{"schema":"klt.synthesize.request/1","engine":"yosys","sources":["$TOP.v"],"hdl_toplevel":"$TOP",
 "pdk":{"cell_library":"$CELL_LIB","corner":"$CORNER"},"constraints":{"clock_period_ns":1.0$ABC_CONSTR}$ARITHMETIC,
 "latch_map":{"negative":{"cell":"DLLx1_ASAP7_75t_R","enable":"CLK","data":"D","q":"Q"}}}
JSON
rc=0
( cd "$W" && "${KLT[@]}" synthesize synth.req.json --pdk asap7 --pdk-root "$PDK" --format json ) >"$SCRATCH/synth.out" 2>"$SCRATCH/synth.err" || rc=$?
python3 -I "$REPO/flow/record_lib.py" usable "$SCRATCH/synth.out" \
  || { echo "synth.sh: klt synthesize failed (exit $rc)" >&2; head -c 2000 "$SCRATCH/synth.out" "$SCRATCH/synth.err" >&2; exit 1; }
NETLIST="$(synth_netlist "$W" "$TOP")"
[[ -n "$NETLIST" ]] || die "klt synthesize produced no ${TOP}_synth.v" 1
if [[ -n "$ADDER" ]]; then
  python3 -I - "$SCRATCH/synth.out" "$ADDER" <<'ADDER_PROOF' || die "response.arithmetic lacks complete equivalence proofs for $ADDER" 1
import json, sys

response, architecture = sys.argv[1:]
arithmetic = json.load(open(response)).get("arithmetic") or {}
widths = set(arithmetic.get("adder_widths") or [])
selected = [c for c in arithmetic.get("candidates") or []
            if c.get("architecture") == architecture]
if (arithmetic.get("status") != "ok"
        or arithmetic.get("selected_architecture") != architecture
        or not widths or len(selected) != 1 or selected[0].get("disqualified_reason")):
    sys.exit(1)

proofs = selected[0].get("adder_equivalence") or []
equivalent = {p["width"] for p in proofs if p.get("status") == "equivalent"}
sys.exit(0 if equivalent == widths and len(proofs) == len(equivalent) else 1)
ADDER_PROOF
fi

# ---- 5b. flattened replay (see the header) ------------------------------------
if [[ $FLATTEN == 1 ]]; then
  RUN_YS="$(ls "${NETLIST%/*}"/synth_"$TOP".run.ys)" || die "klt wrote no run script" 1
  SYNTH_LINE="synth -top $TOP"
  [[ "$(grep -cx "$SYNTH_LINE" "$RUN_YS")" == 1 ]] \
    || die "expected exactly one '$SYNTH_LINE' line in klt's run script" 1
  replay() {  # name sed-expression -- outputs go to $SCRATCH/replay_<name>/
    local d="$SCRATCH/replay_$1"; mkdir -p "$d"
    sed -e "$2" \
        -e "s#^write_verilog -noattr .*#write_verilog -noattr $d/netlist.v#" \
        -e "s#^tee -q -o [^ ]*_stats.json #tee -q -o $d/stats.json #" \
        "$RUN_YS" >"$d/replay.ys"
    # yosys runs through the pinned klt's own launcher, not directly: it pins
    # COLUMNS=4096 (a narrow terminal and a long TMPDIR otherwise wedge the
    # yosys/abc handshake), bounds the run ($KLT_YOSYS_TIMEOUT_S overrides) and
    # kills the whole process group. klt's netlist post-processing follows.
    uvx --quiet --from "$PIN_KLT" python -I - "$d/replay.ys" "$d/netlist.v" "$W" "$W/$TOP.v" <<'REPLAY' || die "yosys replay ($1) failed" 1
import sys
from klayout_tools import synthesize_timeout
from klayout_tools.synthesize import SynthesizeError, _run_yosys, _strip_signed_qualifiers
from klayout_tools.synthesize_netlist_normalize import normalize_source_paths

script, path, work, source = sys.argv[1:]
try:
    synthesize_timeout.bind_yosys_timeout({}, SynthesizeError)
    _run_yosys(script, cwd=work)
except SynthesizeError as exc:
    sys.exit(f"synth.sh: {exc}")
text = open(path).read()
open(path, "w").write(normalize_source_paths(_strip_signed_qualifiers(text), [source]))
REPLAY
  }
  # The yosys banner is the only line allowed to differ in the control.
  replay control ""
  cmp -s <(grep -v '^/\* Generated by Yosys' "$NETLIST") <(grep -v '^/\* Generated by Yosys' "$SCRATCH/replay_control/netlist.v") \
    || die "unmodified replay of klt's run script does not reproduce its netlist" 1
  FLATTEN_SED="s#^$SYNTH_LINE\$#$SYNTH_LINE -flatten#"
  replay flatten "$FLATTEN_SED"
  NETLIST="$SCRATCH/replay_flatten/netlist.v"
  [[ "$(grep -c '^module ' "$NETLIST")" == 1 ]] || die "flattened netlist still has a hierarchy" 1
fi

# Yosys embeds the absolute path of the converted Verilog in some internal net
# names (sv2v function casts). Strip the scratch work dir so the committed
# netlist is independent of where the script ran; the name otherwise stays.
sed "s#$W/##g" "$NETLIST" >"$SCRATCH/netlist.v"
NETLIST="$SCRATCH/netlist.v"
! grep -q "$SCRATCH" "$NETLIST" || die "scratch path still present in netlist" 1

# ---- 6. compare (--check) or record ---------------------------------------
if [[ $CHECK == 1 ]]; then
  WANT="${VARIANT:+$VARIANT/}netlist.v"
  LATEST="$(newest_record_with "$REPO/flow/core/records" "$WANT")" \
    || die "no committed netlist to compare against: nothing under flow/core/records/ holds a $WANT"
  if cmp -s "$NETLIST" "$LATEST$WANT"; then
    echo "synth.sh: regenerated netlist is byte-identical to ${LATEST#"$REPO"/}$WANT" >&2
    exit 0
  fi
  echo "synth.sh: regenerated netlist DIFFERS from ${LATEST#"$REPO"/}$WANT" >&2
  exit 1
fi

FLAT_STATS=""
if [[ $FLATTEN == 1 ]]; then
  # Measure the Verilog that will be archived. The in-memory replay includes
  # Yosys $scopeinfo cells that write_verilog omits.
  FLAT_STATS="$SCRATCH/netlist-stats.json"
  yosys -Q -T -q -p "read_verilog \"$NETLIST\"; tee -o \"$FLAT_STATS\" stat -json -top $TOP -liberty \"$PDK/lib/${CELL_LIB}_$CORNER.lib\""
fi

cp "$NETLIST" "$OUT/netlist.v"

# The record is assembled here and redacted and written by record_write
# (flow/lib.sh -> flow/record_lib.py), the one path to flow/*/records/.
python3 -I - "$SCRATCH/synth.out" "$(sha "$NETLIST")" "$W/synth.req.json" "$VARIANT" "$FLAT_STATS" <<'SYNTH_RECORD' | record_write "$OUT/synth.json" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME"
import json, sys

src, netlist_sha, request, variant, flat_stats = sys.argv[1:]
response = json.load(open(src))
core_flow = {"note": "Synthesis of the RV32IMC wrapper around unmodified CVE2; predicted PDK, no timing claimed.", "predicted": True}
if variant:
    issue = "ABC constraint comparison (issue #454)" if variant.startswith("abc-") else "Synthesis structure comparison (issue #458)"
    core_flow = {
        "note": issue + "; predicted PDK. Any timing field is ABC's pre-layout, wire-less estimate, not STA.",
        "predicted": True, "variant": variant, "request": json.load(open(request))}
if flat_stats:
    # Keep the hierarchical response, including its original netlist hash.
    stats = json.load(open(flat_stats))["design"]
    record = {
        "core_flow": core_flow, "predicted": True,
        "netlist_sha256": netlist_sha,
        "area_um2": stats["area"], "instance_count": stats["num_cells"],
        "instance_counts_by_type": stats["num_cells_by_type"],
        "flatten": {
            "outside_klt_synthesize": "yosys -s <klt run script>, `synth -top <top>` replaced by `synth -top <top> -flatten`",
            "command": "flow/core/synth.sh <asap7-checkout> --variant " + variant,
            "unmodified_replay_reproduces_klt_netlist": True,
            "modules_in_netlist": 1},
        "klt_hierarchical_response": response,
    }
else:
    response["netlist_sha256_as_emitted_by_klt"] = response.get("netlist_sha256")
    response["netlist_sha256"] = netlist_sha
    response["core_flow"] = core_flow
    record = response
print(json.dumps(record))
SYNTH_RECORD

# One `klt version` ask, the spelling the shared provenance rows record (see
# flow/lib.sh); klt has already run successfully by this point, so this only
# echoes a version.
KLT_V="$("${KLT[@]}" version 2>&1 | head -1 || true)"
# Shared head rows from flow/lib.sh (one provenance vocabulary, shared with
# flow/smoke/run.sh), then this driver's own rows.
{
  provenance_rows flow/core/synth.sh "$KLT_V"
  [[ -z "$VARIANT" ]] \
    || echo "command:      flow/core/synth.sh <asap7-checkout> --variant $VARIANT"
  echo "sv2v:         $SV2V_VERSION  (release asset sha256 $PIN_SV2V_SHA; binary sha256 $(sha "$SV2V"))"
  echo "iverilog:     $(iverilog -V 2>&1 | head -1)"
  echo "cve2:         $(python3 -I -c 'import json,sys; print(next(i for i in json.load(open(sys.argv[1]))["imports"] if i["from"]=="openhwgroup/cve2")["commit"])' "$REPO/reuse.lock.json")"
  echo "reuse.lock.json: sha256:$(sha "$REPO/reuse.lock.json")"
  echo "wrapper:      sha256:$(sha "$WRAPPER")"
  echo "converted_verilog: sha256:$(sha "$W/$TOP.v")"
  echo "liberty_corner: RVT $CORNER (merged)  sha256:$(sha "$PDK/lib/${CELL_LIB}_$CORNER.lib")"
  echo "netlist:      sha256:$(sha "$OUT/netlist.v")"
} >"$OUT/tool-versions.txt"

# Record and tool-versions.txt are both on disk now: neither may name a host
# path (records are append-only evidence, so a redaction miss is permanent).
record_leak_guard "$OUT"
echo "synth.sh: records -> flow/core/records/$DATE${VARIANT:+/$VARIANT}" >&2
