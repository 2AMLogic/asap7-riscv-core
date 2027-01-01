#!/usr/bin/env bash
# Core place-and-route flow (T1 item 2): runs `klt place-and-route` of the
# committed gate-level netlist (the newest flow/core/records/<date>/netlist.v
# at HEAD, read from Git, never from the working tree)
# with the decision 0004 floorplan (60 % utilisation, aspect 1.0, single
# block, no macro) and the pinned PDK inputs, and writes the routed GDS to
# layout/cve2_top.gds plus a par record under flow/core/records/<date>/, or,
# with --check, refuse unless the netlist selected at HEAD is the one the
# newest committed flow/core/records/<date>/par.json pins in
# core_flow.input_netlist (a moved input fails the regeneration claim before
# anything is routed), then regenerate the GDS, validate the response, and
# compare it bytewise with the Git blob or by SHA-256 with the stored
# layout's committed manifest. Neither check needs store access.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured. The
# flow claims no timing: the clock constraint is passed to the tool and any
# timing figure in the response is a predicted tool result, never a design
# claim (STA is issue #34's own flow).
#
# The request inherits the smoke flow's verified grid settings (PR #234's
# flow/smoke/records/2026-11-21): floorplan.tracks offsets at the deck grid
# origin (M4/M5 0.012, M6/M7 0.016; klayout-tools #4493) and the explicit
# on-grid PDN strap recipe. At klt 0.10.0 the asap7sc7p5t preset accepts
# the RVT key asap7sc7p5t_28_R (#7001) and builds a PDN. The counter's
# pinned deck reported 8 markers with explicit straps and 20 with the preset
# (decision 0022). The explicit straps use M5 0.216 um wide so the tech LEF's wide-V4 bar
# (VIARULE M5_M4widePWR0p864) applies, pitches that are multiples of the
# layer pitch (0.048 M5 / 0.064 M6), strap centres on the deck's edge grid
# (12 nm mod 24 for M5, 16 nm mod 32 for M6, measured against the core
# origin) and connects[].ongrid snapping the M3/M4 via stubs onto the
# tracks.
#
# usage: flow/core/par.sh <asap7-checkout> --check    regenerate and compare
#        flow/core/par.sh <asap7-checkout>            write a new dated record
#        (the checkout may be given as $ASAP7_DIR instead of an argument)
#
# --check --export <dir>: once the regenerated GDS matches the reference,
# publish the routed DEF and the matching routed
# Verilog (plus the ODB, when the pinned run produced one) together at <dir>,
# with a manifest.json naming the top cell, the captured INPUT_REV, the input
# netlist's path and sha256, the compared GDS's sha256 and every exported
# artifact's filename and sha256 -- one bundle a Spot worker copies as a unit
# (#284) and verifies against the committed reference before accepting. The
# bundle is staged beside <dir> and made visible in a single rename; a failed
# run publishes nothing and leaves <dir> free for a retry, and an existing
# <dir> is a refusal before anything runs.
#
# <asap7-checkout> is The-OpenROAD-Project/asap7 at the pins in
# spec/pdk-bringup.md section 1, with the asap7_pdk_r1p7 and asap7sc7p5t_28
# submodules initialised. The script refuses any other checkout.
#
# Prerequisites on $PATH: `openroad` (required by `klt place-and-route`; build
# `26Q3-1510-g6cb3f2b704` produced the committed layout, recorded in
# flow/core/records/2026-11-22/tool-versions.txt), `uvx` and `python3`;
# writing a new record also queries `yosys -V` and `openroad -version` for
# tool-versions.txt, the latter through the shared reader (openroad_version,
# flow/lib.sh): a failed ask or a non-version stdout stops the run.
# --export uses Linux renameat2(RENAME_NOREPLACE) on the destination
# filesystem; record publication uses GNU `ln -T` to link each record file
# into place without replacement (flow/core/record_publish.sh).
#
# Environment:
#   RECORD_DATE     record directory name (default: today, UTC). The script
#                  refuses to write into a directory that already has records.
#   KLT_CMD         klt to run (default: the release pinned in spec/core.md,
#                  via uvx)
#   KEEP_SCRATCH=1  keep the scratch directory
#
# Exit status: 0 ok (and, with --check, matching the committed reference,
# with any --export bundle published); 1 a step
# failed, the response failed validation, the OpenROAD version ask failed or
# printed no version, a staged record leaked a host path,
# an export could not be published, or --check found a difference -- a GDS
# byte difference, or the selected netlist not being the one the newest
# committed par.json pins, or that record having no readable input pin; 2
# refused invocation -- including --check finding no committed
# HEAD:layout/cve2_top.gds to compare against at all (a refusal, not a
# difference), --export without --check, and an --export destination that
# already exists.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=flow/core/record_publish.sh
source "$REPO/flow/core/record_publish.sh"
# shellcheck source=flow/core/committed_gds.sh
source "$REPO/flow/core/committed_gds.sh"
TOP=cve2_rv32imc_wrapper
CELL_LIB=asap7sc7p5t_28_R
GDS_OUT="$REPO/layout/cve2_top.gds"

CHECK=0
EXPORT_DEST=""
EXPORT_GIVEN=0
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1; shift ;;
    --export)
      [[ $# -ge 2 ]] || die "usage: flow/core/par.sh <asap7-checkout> --check --export <dir>: --export needs a directory argument"
      EXPORT_DEST="$2"; EXPORT_GIVEN=1; shift 2 ;;
    -*) die "unknown option: $1" ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[[ ${#ARGS[@]} -le 1 ]] || die "usage: flow/core/par.sh [<asap7-checkout>] [--check] [--export <dir>]"
ASAP7_ARG="${ARGS[0]:-${ASAP7_DIR:-}}"
[[ -n "$ASAP7_ARG" ]] || die "usage: flow/core/par.sh <asap7-checkout> [--check] [--export <dir>] (or set ASAP7_DIR)"
[[ -d "$ASAP7_ARG" ]] || die "not a directory: $ASAP7_ARG"
ASAP7="$(cd "$ASAP7_ARG" && pwd)"

# ---- --export gate -----------------------------------------------------------
# The bundle is published on the --check comparison path only, so an export
# request without --check is a refused invocation, and a destination that
# already exists is refused here -- before the pins, the scratch and the
# route -- so a caller learns immediately that the path is taken and a failed
# run always leaves the requested destination free for a retry. Trailing
# slashes are normalised so the staging directory is a sibling of the
# destination, never a path inside it.
if [[ $EXPORT_GIVEN == 1 ]]; then
  [[ -n "$EXPORT_DEST" ]] || die "--export needs a non-empty directory path"
  while [[ "$EXPORT_DEST" == */ && "$EXPORT_DEST" != "/" ]]; do EXPORT_DEST="${EXPORT_DEST%/}"; done
  [[ $CHECK == 1 ]] \
    || die "--export publishes on the --check comparison path; rerun with --check (usage: flow/core/par.sh <asap7-checkout> --check --export <dir>)"
  [[ ! -e "$EXPORT_DEST" && ! -L "$EXPORT_DEST" ]] \
    || die "export destination already exists: $EXPORT_DEST (a failed run leaves it free for a retry; remove a published bundle or choose another path)"
fi

# ---- pins, read from the spec -------------------------------------------
# Label-anchored and fail-closed (flow/lib.sh); the same reads the smoke flow
# makes, so the two drivers cannot drift onto different pins. The PDK pin is
# read too: place-and-route consumes the layer map asap7_fromAPR.layermap
# from asap7_pdk_r1p7 for the DEF->GDS merge.
PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
PIN_PDK="$(spec_sha 'PDK (DRM')" || exit 1
PIN_KLT="$(spec_klt_pin)" || exit 1

check_pin "$ASAP7" "$PIN_UPSTREAM" "upstream asap7"
check_pin "$ASAP7/asap7sc7p5t_28" "$PIN_CELLS" "submodule asap7sc7p5t_28"
check_pin "$ASAP7/asap7_pdk_r1p7" "$PIN_PDK" "submodule asap7_pdk_r1p7"

klt_cmd "$PIN_KLT"
setup_scratch corepar

# ---- mode gate: immutable --check baseline or append-only precheck ----------
# Record mode takes its date from the shared gate (flow/core/record_publish.sh,
# the same selection and occupied-directory refusal as drc.sh and lvs.sh,
# refusing with exit 2 and the diagnostic alone) and defers creating $OUT
# until the staged record passes every check, so a rejected run leaves
# neither a partial record dir nor a replaced layout behind. --check writes
# no record: it selects no date and is never refused for one. Capture HEAD
# once so the reference GDS, netlist and P&R record come from the same commit
# even if the checkout advances mid-run.
INPUT_REV="$(git -C "$REPO" rev-parse --verify 'HEAD^{commit}')" \
  || die "cannot resolve HEAD to select the committed routing inputs" 2
if [[ $CHECK == 1 ]]; then
  select_gds_reference
  if [[ -n "$STORED_GDS_SHA" ]]; then
    REFERENCE_SHA="$STORED_GDS_SHA"
  else
    GDS_REF="$INPUT_REV:layout/cve2_top.gds"
    git -C "$REPO" cat-file -e "$GDS_REF" 2>/dev/null \
      || die "no committed HEAD:layout/cve2_top.gds to compare against" 2
    COMMITTED_GDS="$SCRATCH/committed.gds"
    git -C "$REPO" cat-file blob "$GDS_REF" >"$COMMITTED_GDS"
    [[ -s "$COMMITTED_GDS" ]] || die "committed HEAD:layout/cve2_top.gds is empty" 2
    REFERENCE_SHA="$(sha "$COMMITTED_GDS")"
  fi
else
  record_date_gate core
fi

# ---- input: the committed gate-level netlist -----------------------------
# Captured once from one Git revision: the newest committed
# flow/core/records/<date>/netlist.v at INPUT_REV, read as a blob. The working
# tree is never consulted, so an untracked or edited netlist cannot become the
# routed input, and the bytes hashed for the records are the bytes the router
# receives (a pristine copy is hashed; the router gets a second copy).
NETLIST_SRC="$(committed_record_path "$INPUT_REV" netlist.v)"
[[ -n "$NETLIST_SRC" ]] \
  || die "no committed netlist to place: no flow/core/records/<date>/netlist.v at HEAD"
W="$SCRATCH/work"; mkdir -p "$W"
NETLIST_IN="$SCRATCH/input-netlist.v"
git -C "$REPO" cat-file blob "$INPUT_REV:$NETLIST_SRC" >"$NETLIST_IN" \
  || die "cannot read $NETLIST_SRC at $INPUT_REV" 1
[[ -s "$NETLIST_IN" ]] || die "committed $NETLIST_SRC is empty" 1
NETLIST_SHA="$(sha "$NETLIST_IN")"

# ---- --check input pin ------------------------------------------------------
# The byte-compare validates the newest committed par.json's regeneration
# claim, so --check must refuse unless the netlist just selected is the one
# that record pins in core_flow.input_netlist. Without this gate a newer
# committed netlist (a re-synthesis) would be routed while the evidence pins
# the older one, and the compare would report an unexplained GDS difference
# instead of the moved input. The pin is read from Git at INPUT_REV, like the
# netlist itself, so working-tree records cannot self-verify; with no
# committed par.json at all (first run) there is no pin and behaviour is
# unchanged. Record mode never passes this gate: it is how a moved input is
# re-pinned, routing the newest netlist and writing the record that pins it.
# The record is selected by the shared lookup (flow/core/committed_gds.sh),
# the same one drc.sh and lvs.sh bind their evidence to, and its pins are
# read by the shared reader there, the same one decodes them for both
# checkers. A historical netlist-only record can replay a tracked layout.
# When the record also pins a GDS, never use a stale Git blob as a missing
# store entry, even if regeneration would match the stale bytes.
if [[ $CHECK == 1 && -n "${PIN_PAR:-}" ]]; then
  read_committed_pins --replay "$INPUT_REV" "$PIN_PAR" \
    PIN_NL_PATH=input_netlist.path PIN_NL_SHA=input_netlist.sha256 'PIN_GDS_SHA=gds.sha256?' \
    || die "--check cannot read the input pin: $PIN_PAR at ${INPUT_REV:0:12} has no readable core_flow.input_netlist (a committed par.json without it is a broken record)" 1
  if [[ -n "$PIN_GDS_SHA" && "$PIN_GDS_SHA" != "$REFERENCE_SHA" ]]; then
    die "--check input pin mismatch: $PIN_PAR pins GDS sha256:$PIN_GDS_SHA, reference is sha256:$REFERENCE_SHA" 1
  fi
  if [[ "$PIN_NL_SHA" != "$NETLIST_SHA" ]]; then
    die "--check input pin mismatch: HEAD selects $NETLIST_SRC (sha256:$NETLIST_SHA) but the newest committed record $PIN_PAR pins $PIN_NL_PATH (sha256:$PIN_NL_SHA); rerun without --check to write the record that re-pins the new input" 1
  fi
fi
cp "$NETLIST_IN" "$W/${TOP}_synth.v"

# ---- PDK overlay in scratch (the checkout is read only) ------------------
# The same overlay the smoke flow builds (flow/smoke/run.sh): merged RVT SS
# Liberty, then the physical half through the one staging both routing drivers
# share (stage_physical_overlay, flow/lib.sh) -- the cell LEF/GDS and tech LEF
# copied unmodified (OpenROAD rejects a symlinked LEF, ORD-0001) and the
# pinned PDK's own asap7_fromAPR.layermap as the KLayout layer map for the
# DEF->GDS merge. The stager also names the four sources that the
# tool-versions.txt rows below hash.
ROOT="$SCRATCH/pdk"; mkdir -p "$ROOT"
build_liberty_overlay "$ASAP7" "$ROOT" "$CELL_LIB" SS
stage_physical_overlay "$ASAP7" "$ROOT" "$CELL_LIB"
PDKARGS=(--pdk asap7 --pdk-root "$ROOT")

# ---- the request ----------------------------------------------------------
# The one template both flow drivers send (par_request, flow/lib.sh), which
# is how this driver inherits the smoke flow's verified grid settings: the
# field rationale lives with the template. The netlist is the wrapper's
# <top>_synth.v; the clock port is the wrapper's clk_i.
par_request "$TOP" clk_i "$CELL_LIB" >"$W/par.req.json"

# ---- run the pinned klt ----------------------------------------------------
echo "par.sh: placing and routing ${TOP} from $NETLIST_SRC at ${INPUT_REV:0:12}" >&2
rc=0
( cd "$W" && "${KLT[@]}" place-and-route par.req.json "${PDKARGS[@]}" --format json ) \
  >"$SCRATCH/par.out" 2>"$SCRATCH/par.err" || rc=$?
if [[ $rc -ne 0 ]] || ! python3 -I "$REPO/flow/record_lib.py" usable "$SCRATCH/par.out"; then
  echo "par.sh: klt place-and-route failed (exit $rc)" >&2
  head -c 2000 "$SCRATCH/par.out" "$SCRATCH/par.err" >&2
  exit 1
fi

# ---- outputs & response validation (both modes) -----------------------------
PR="$W/.klt/place-and-route"
for f in "$TOP.gds" "$TOP.def" "$TOP.v"; do
  [[ -s "$PR/$f" ]] || die "klt place-and-route produced no $f in its run tree" 1
done

# Validate the response before --check compares or record mode publishes:
# the run must report status "ok" at stage "route", and the item 2 acceptance
# edge cases require an actual power grid (power.pdn true) and a named
# tapcell master. A response failing any check is a failed run in both modes.
if ! RESP_ERR="$(python3 -I - "$SCRATCH/par.out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
if d.get("status") != "ok":
    print(f"status is {d.get('status')!r}, expected 'ok'")
    sys.exit(1)
if d.get("stage_reached") != "route":
    print(f"stage_reached is {d.get('stage_reached')!r}, expected 'route'")
    sys.exit(1)
power = d.get("power")
if not isinstance(power, dict) or power.get("pdn") is not True:
    print("power.pdn is not true in the place-and-route response")
    sys.exit(1)
tap = power.get("tapcell_master")
if not isinstance(tap, str) or not tap.strip():
    print("no power.tapcell_master in the place-and-route response")
    sys.exit(1)
PY
)"; then
  die "$RESP_ERR" 1
fi

# ---- compare (--check) and export (--check --export <dir>) ------------------
# The export requires a successful comparison as well as the response
# validation and the DEF/Verilog existence checks above, so a rejected route,
# a missing output or a GDS difference publishes nothing. The bundle is staged
# beside the destination -- same directory, hence one filesystem, hence one
# rename makes it visible as a unit -- and every failure removes the staging
# directory, leaving the requested destination free for a retry. The manifest
# digests are computed from the staged copies, so they always describe the
# bytes the destination actually receives, and the leak guard runs over the
# staged bundle for the same reason it runs over a staged record: nothing
# published from this flow may name a host path.
export_bundle() (
  local f stage gds_sha
  if ! gds_sha="$(sha "$PR/$TOP.gds")" || [[ ! $gds_sha =~ ^[0-9a-f]{64}$ ]]; then
    echo "par.sh: cannot compute SHA-256 for $TOP.gds" >&2
    return 1
  fi
  [[ "$gds_sha" == "$REFERENCE_SHA" ]] || return 1
  mkdir -p -- "$(dirname -- "$EXPORT_DEST")" || return 1
  stage="$(mktemp -d -- "$EXPORT_DEST.export.XXXXXX")" || return 1
  trap 'rm -rf -- "$stage"' EXIT
  for f in "$TOP.def" "$TOP.v"; do
    cp -- "$PR/$f" "$stage/$f" || return 1
  done
  # An ODB accompanies the DEF when the pinned run produced one; it is
  # optional, so its absence is not a failure.
  [[ ! -s "$PR/$TOP.odb" ]] || cp -- "$PR/$TOP.odb" "$stage/$TOP.odb" || return 1
  python3 -I - "$stage" "$TOP" "$INPUT_REV" "$NETLIST_SRC" "$NETLIST_SHA" \
    "$gds_sha" <<'PY' || return 1
import hashlib, json, os, sys
stage, top, rev, nl_path, nl_sha, gds_sha = sys.argv[1:7]
def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()
artifacts = [{"filename": n, "sha256": sha256(os.path.join(stage, n))}
             for n in sorted(os.listdir(stage))]
manifest = {
    "schema_version": 1,
    "note": "Routed export published by flow/core/par.sh --check --export: the "
            "routed DEF and the matching routed Verilog (plus the ODB when the "
            "pinned run produced one) of the top cell below, exported only "
            "after the regenerated GDS matched the Git blob or stored layout "
            "pin at input_rev, so gds.sha256 is the digest "
            "of both. Predictive PDK; nothing here is fabricated or measured.",
    "predicted": True,
    "top_cell": top,
    "input_rev": rev,
    "input_netlist": {"path": nl_path, "sha256": nl_sha},
    "gds": {"path": "layout/cve2_top.gds", "sha256": gds_sha},
    "artifacts": artifacts,
}
with open(os.path.join(stage, "manifest.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, sort_keys=True)
    f.write("\n")
PY
  record_leak_guard "$stage" || return 1
  rename_noreplace "$stage" "$EXPORT_DEST" || return 1
  trap - EXIT
)
if [[ $CHECK == 1 ]]; then
  if [[ -n "$STORED_GDS_SHA" ]]; then
    actual="$(sha "$PR/$TOP.gds")"
    [[ "$actual" == "$REFERENCE_SHA" ]] \
      || die "regenerated GDS DIFFERS from stored layout (got sha256:$actual, committed sha256:$REFERENCE_SHA)" 1
    echo "par.sh: regenerated GDS matches stored layout (sha256:$REFERENCE_SHA)" >&2
  elif cmp -s "$PR/$TOP.gds" "$COMMITTED_GDS"; then
    echo "par.sh: regenerated GDS is byte-identical to HEAD:layout/cve2_top.gds (sha256:$REFERENCE_SHA)" >&2
  else
    die "regenerated GDS DIFFERS from HEAD:layout/cve2_top.gds (got sha256:$(sha "$PR/$TOP.gds"), committed sha256:$REFERENCE_SHA)" 1
  fi
  if [[ $EXPORT_GIVEN == 1 ]]; then
    if ! export_bundle; then
      if [[ -e "$EXPORT_DEST" || -L "$EXPORT_DEST" ]]; then
        die "publishing the export to $EXPORT_DEST failed: the destination exists (nothing of this run was published there); remove it or choose another path" 1
      fi
      die "publishing the export to $EXPORT_DEST failed; nothing was left published, retry the run" 1
    fi
    echo "par.sh: export -> $EXPORT_DEST (routed DEF and netlist of $TOP with manifest.json)" >&2
  fi
  exit 0
fi

# ---- stage & validate record before publishing ------------------------------
# Assemble par.json and tool-versions.txt in scratch and run record_leak_guard
# before creating flow/core/records/$DATE or replacing layout/cve2_top.gds, so
# a redaction miss or tool error never leaves published outputs behind.
STAGE="$SCRATCH/record"; mkdir -p "$STAGE"
GDS_SHA="$(sha "$PR/$TOP.gds")"
python3 -I - "$SCRATCH/par.out" "$GDS_SHA" "$NETLIST_SRC" "$NETLIST_SHA" <<'PY' | record_write "$STAGE/par.json" --scratch "$SCRATCH" --asap7 "$ASAP7" --repo "$REPO" --home "$HOME"
import json, sys
src, gds_sha, netlist_path, netlist_sha = sys.argv[1:5]
d = json.load(open(src, encoding="utf-8"))
d["core_flow"] = {
    "note": "Place-and-route of the RV32IMC wrapper's gate-level netlist on ASAP7; "
            "predictive PDK, no timing claimed (STA is a separate flow). Floorplan "
            "per decision 0004 (60% utilisation, aspect 1.0, single block, no macro); "
            "grid settings inherited from the verified smoke run of PR #234.",
    "predicted": True,
    "input_netlist": {"path": netlist_path, "sha256": netlist_sha},
    "gds": {"path": "layout/cve2_top.gds", "sha256": gds_sha,
            "top_cell": "cve2_rv32imc_wrapper"},
}
print(json.dumps(d))
PY

# One `klt version` ask, the spelling the shared provenance rows record; klt
# has already run successfully by this point, so this only echoes a version.
KLT_V="$("${KLT[@]}" version 2>&1 | head -1 || true)"
# The OpenROAD build through the shared reader (openroad_version,
# flow/lib.sh), the way the smoke driver records it: stdout only, so a
# containerised openroad's image-pull notice on stderr never reaches the
# record, and a failed ask or a line that is not version-shaped stops the run
# here -- before a record or the layout is published.
V_OPENROAD="$(openroad_version)" || exit 1
# Shared head rows from flow/lib.sh (one provenance vocabulary, shared with
# flow/core/synth.sh), then this driver's own rows.
{
  provenance_rows flow/core/par.sh "$KLT_V"
  echo "openroad:     $V_OPENROAD"
  echo "asap7_pdk_r1p7: $PIN_PDK"
  echo "tech_lef_source:  sha256:$(sha "$TECH_SRC")"
  echo "layer_map:    sha256:$(sha "$LAYERMAP_SRC")  (asap7_pdk_r1p7 cdslib/asap7_TechLib_10/asap7_fromAPR.layermap)"
  echo "cell_lef:     sha256:$(sha "$CELL_LEF_SRC")"
  echo "cell_gds:     sha256:$(sha "$CELL_GDS_SRC")"
  echo "liberty_corner: RVT SS (merged)  sha256:$(sha "$ROOT/lib/${CELL_LIB}_SS.lib")"
  echo "input_netlist: $NETLIST_SRC  sha256:$NETLIST_SHA  (blob at HEAD ${INPUT_REV:0:12})"
  echo "gds:          layout/cve2_top.gds  sha256:$GDS_SHA"
} >"$STAGE/tool-versions.txt"

record_leak_guard "$STAGE"

# ---- publish dated record and layout ----------------------------------------
# Order matters for retryability: the record files are installed first
# (flow/core/record_publish.sh: each copy is finished under a private name
# and linked to its final pathname without replacement, so nothing existing
# is overwritten, a copy that fails partway leaves no record behind, and a
# directory squatting on a target path is an error), the leak guard runs
# over the published record, and layout/cve2_top.gds is replaced last by one
# atomic rename. Any failure before that rename removes exactly what this
# run created, leaving the previous layout in place and the record directory
# free for a retry.
record_publish_begin "$OUT"
GDS_TMP="$GDS_OUT.tmp.$$"
publish_rollback() {
  rm -f "$GDS_TMP"
  record_rollback
}
publish() {
  mkdir -p "$OUT" "$(dirname "$GDS_OUT")" || return 1
  cp "$PR/$TOP.gds" "$GDS_TMP" || return 1
  record_publish "$STAGE" "$OUT" par.json tool-versions.txt || return 1
  ( record_leak_guard "$OUT" ) || return 1
  mv -f "$GDS_TMP" "$GDS_OUT" || return 1
}
if ! publish; then
  publish_rollback
  die "publishing the record and layout failed; nothing was left published (the previous layout is untouched), retry the run" 1
fi
echo "par.sh: records -> flow/core/records/$DATE; layout -> layout/cve2_top.gds" >&2
