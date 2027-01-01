#!/usr/bin/env bash
# Core DRC flow (T1 item 3): runs `klt drc --engine klayout` on the
# routed GDS (from Git or the artifact store at the committed pin, never from
# the working tree) against the pinned ASAP7 deck (decision 0022: the
# 0.10.0 packaged asap7.drc, sha256 82a03bff...dddd9f, 272 rule
# categories; spec/core.md "DRC / LVS acceptance"), and writes a dated
# record under flow/core/records/<date>/.
#
# A violations report is a recorded, valid outcome (decision 0005: each
# violation is fixed in the flow or waived under layout/waivers/, and a
# shipped-cell deviation may be a disclosed exception): the script records
# what the pinned deck reports and never filters, patches or re-runs to a
# prettier status. Nothing is suppressed in the deck.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured, and no
# DRC verdict is a silicon claim.
#
# usage: flow/core/drc.sh
#
# Prerequisites: `uvx` and network egress (the pinned klt is resolved
# automatically), or KLT_CMD + KLT_DECK_FILE to run a pre-resolved klt and
# deck file. Record publication uses GNU `ln -T` to link each record file
# into place without replacement (flow/core/record_publish.sh).
#
# Environment:
#   RECORD_DATE     record directory name (default: today, UTC). The script
#                  refuses to write into a directory that already has records.
#   KLT_CMD         klt to run (default: the release pinned in spec/core.md,
#                  via uvx)
#   KLT_DECK_FILE   asap7.drc of the pinned build (default: looked up through
#                  the pinned build's own Python; required if KLT_CMD is set)
#   KEEP_SCRATCH=1  keep the scratch directory
#
# Exit status: 0 a report was recorded (clean or violations); 1 a step
# failed, the report names a deck other than the pin, the input GDS is not
# the one the newest committed par.json pins, or a staged record leaked a
# host path; 2 a refused invocation (no committed GDS to check, or records
# already exist for the date).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=flow/lib.sh
source "$REPO/flow/lib.sh"
# shellcheck source=flow/core/record_publish.sh
source "$REPO/flow/core/record_publish.sh"
# shellcheck source=flow/core/committed_gds.sh
source "$REPO/flow/core/committed_gds.sh"
TOP=cve2_rv32imc_wrapper
GDS_PATH=layout/cve2_top.gds

# ---- pins, read from the spec -------------------------------------------
# Label-anchored and fail-closed (flow/lib.sh); the same reads the smoke
# flow makes, so the two drivers cannot drift onto different pins. The PDK
# pins are read for the shared provenance rows only (provenance_rows): DRC
# itself consumes just the GDS and the deck file.
PIN_UPSTREAM="$(spec_sha 'Upstream repo')" || exit 1
PIN_CELLS="$(spec_sha 'Cell library')" || exit 1
PIN_KLT="$(spec_klt_pin)" || exit 1
PIN_DECK="$(spec_pin 'equal to the pinned hash' 'sha256:[0-9a-f]\{64\}' 1)" || exit 1
# 272: the deck's declared rule-category count at the decision 0022 pin
# (263 was the decision 0005 deck, 267 the decision 0012 deck, which adds
# the four predictive THICKOX rules; the 0.10.0 deck checks five more via
# rules). spec/core.md "DRC / LVS acceptance" states the count.
EXPECT_CATEGORIES=272

# ---- mode gate: append-only records, one pinned date ---------------------
# The shared date gate (flow/core/record_publish.sh) with this driver's
# refusal forwarded as it has always been emitted: the diagnostic, then the
# status 2 (flow/lib.sh's die prints it).
record_date_gate core 2

klt_cmd "$PIN_KLT"
setup_scratch coredrc

# ---- input: the committed routed GDS, byte-bound and pinned --------------
# The layout selected at the resolved commit, never the working tree, bound to the
# GDS the newest committed par.json pins (flow/core/committed_gds.sh, which
# also states why both reads name the captured commit).
capture_committed_gds

# ---- the deck: the pinned build's own file, hash-checked before the run --
DECK_FILE="${KLT_DECK_FILE:-}"
if [[ -z "$DECK_FILE" && -z "${KLT_CMD:-}" ]]; then
  DECK_FILE="$(uvx --quiet --from "$PIN_KLT" python -I -c 'from klayout_tools.decks import asap7_rules as r; print(r.DECK_PATH)')"
fi
[[ -n "$DECK_FILE" && -f "$DECK_FILE" ]] || die "cannot locate the pinned asap7.drc: set KLT_DECK_FILE" 1
DECK_SHA="$(sha "$DECK_FILE")"
[[ "sha256:$DECK_SHA" == "$PIN_DECK" ]] \
  || die "asap7.drc at $DECK_FILE is sha256:$DECK_SHA, not the pin $PIN_DECK (decision 0022)" 1
mkdir -p "$SCRATCH/deck"; cp "$DECK_FILE" "$SCRATCH/deck/asap7.drc"

# ---- run the pinned klt ---------------------------------------------------
# A clean and a violations report are both successful runs of the step: klt
# drc exits non-zero on violations, so usability is judged on the report
# (flow/record_lib.py usable), not on the exit status. --timeout-s 2700:
# klt's 300 s default cannot check a core-sized stream (the counter fits
# comfortably inside it; the 93k-component core GDS does not), and the
# raise is a size accommodation, never a result wait -- the deck's own
# runtime is what it is.
echo "drc.sh: checking $GDS_PATH (sha256:$GDS_SHA) against the pinned deck $PIN_DECK" >&2
rc=0
( cd "$W" && "${KLT[@]}" drc --engine klayout --deck-file "$SCRATCH/deck/asap7.drc" \
    --expect-rule-categories "$EXPECT_CATEGORIES" --timeout-s 2700 --format json "$TOP.gds" ) \
  >"$SCRATCH/drc.out" 2>"$SCRATCH/drc.err" || rc=$?
if ! python3 -I "$REPO/flow/record_lib.py" usable "$SCRATCH/drc.out"; then
  echo "drc.sh: klt drc failed (exit $rc)" >&2
  head -c 2000 "$SCRATCH/drc.out" "$SCRATCH/drc.err" >&2
  exit 1
fi

# ---- validate the report --------------------------------------------------
# The report must name the checked layout, pinned deck and a known status before anything
# is recorded; a report from any other deck is not the acceptance check.
if ! DRC_ERR="$(python3 -I - "$SCRATCH/drc.out" "$PIN_DECK" "$GDS_SHA" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
want_deck = sys.argv[2]
deck = d.get("provenance", {}).get("deck", {}).get("content_hash")
if deck != want_deck:
    print(f"provenance.deck.content_hash is {deck!r}, expected the pin {want_deck!r}")
    sys.exit(1)
layout = d.get("provenance", {}).get("input", {}).get("content_hash")
if layout != "sha256:" + sys.argv[3]:
    print(f"provenance.input.content_hash is {layout!r}, expected the checked GDS sha256:{sys.argv[3]}")
    sys.exit(1)
if d.get("status") not in ("clean", "violations"):
    print(f"status is {d.get('status')!r}, expected 'clean' or 'violations'")
    sys.exit(1)
PY
)"; then
  die "$DRC_ERR" 1
fi

# ---- stage & validate record before publishing ----------------------------
# Assemble drc.json and tool-versions.txt in scratch and run
# record_leak_guard before creating flow/core/records/$DATE, so a redaction
# miss or tool error never leaves published outputs behind.
STAGE="$SCRATCH/record"; mkdir -p "$STAGE"
python3 -I - "$SCRATCH/drc.out" "$GDS_SHA" "$PIN_PAR" "$INPUT_REV" <<'PY' | record_write "$STAGE/drc.json" --scratch "$SCRATCH" --repo "$REPO" --home "$HOME"
import json, sys
src, gds_sha, pin_par, input_rev = sys.argv[1:5]
d = json.load(open(src, encoding="utf-8"))
d["core_flow"] = {
    "note": "klt drc of the committed routed GDS on the pinned ASAP7 deck "
            "(decision 0022). ASAP7 is a predictive PDK.",
    "predicted": True,
    "input_gds": {"path": "layout/cve2_top.gds", "sha256": gds_sha,
                  "top_cell": "cve2_rv32imc_wrapper"},
    "input_pin": {"record": pin_par, "at_commit": input_rev[:12]},
}
if d["status"] == "violations":
    d["core_flow"]["note"] += (
        " Marker dispositions are pending review against this report under decision 0005."
    )
print(json.dumps(d))
PY

# One `klt version` ask, the spelling the shared provenance rows record; klt
# has already run successfully by this point, so this only echoes a version.
KLT_V="$("${KLT[@]}" version 2>&1 | head -1 || true)"
{
  provenance_rows flow/core/drc.sh "$KLT_V"
  echo "pinned_drc_deck: $PIN_DECK  ($EXPECT_CATEGORIES categories, decision 0022)"
  echo "gds:          layout/cve2_top.gds  sha256:$GDS_SHA  (reference at HEAD ${INPUT_REV:0:12})"
  echo "input_pin:    $PIN_PAR  (core_flow.gds.sha256 equals the checked GDS)"
} >"$STAGE/tool-versions.txt"

record_leak_guard "$STAGE"

# ---- publish dated record --------------------------------------------------
# Records only: each file is installed exclusively (flow/core/record_publish.sh:
# the copy is finished under a private name and linked to its final pathname
# without replacement, so nothing existing is overwritten and a copy that
# fails partway leaves no record behind), and a failure removes exactly what
# this run created.
record_publish_dir "$STAGE" "$OUT" drc.json tool-versions.txt

# ---- summary ----------------------------------------------------------------
echo "drc.sh: records -> flow/core/records/$DATE" >&2
python3 -I - "$OUT/drc.json" <<'PY' >&2
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
counts = {}
for v in d.get("violations") or []:
    counts[v.get("rule", "?")] = counts.get(v.get("rule", "?"), 0) + 1
print(f"drc.sh: status={d.get('status')} violation_count={d.get('violation_count')}")
for rule, n in sorted(counts.items()):
    print(f"  {rule}: {n}")
PY
