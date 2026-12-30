# 0024 — Time the FF corner with the corrected SIMPLE RVT Liberty from upstream

**Status:** proposed 2026-12-30 (issue #32). It changes a row of the ratified spec, so it takes the
usual ratification before it is final. Follows
[decision 0002, STA corners and Vt flavours](0002-corners-and-vt-flavours.md). No earlier record is edited.

**ASAP7 is a predictive PDK; nothing here is fabricated or measured.** Timing figures are predicted.

## Context

Decision 0002 left FF (0.77 V / 0 °C) provisional because
`asap7sc7p5t_SIMPLE_RVT_FF_nldm_211120.lib` has a 0.7 V / 25 °C header, and named the trigger that
ends the deferral: the file is shown to be characterised at FF, **or a corrected file is pinned**.
`flow/core/records/2026-11-05/ff-simple-check.json` could not show the former (median FF/TT delay ratio
0.8434, verdict `inconclusive`). It did record that upstream `asap7sc7p5t_28` commit `66eaebc`
(2025-04-30, "Corrected three wrongly extracted SIMPLE_RVT_FF Liberty files.") is newer than the pin.

## Decision

1. STA takes one file from a newer commit than the cell-library pin:
   `asap7sc7p5t_28@66eaebcda32195db3777da9ba3389fbe509cba76`,
   `LIB/NLDM/asap7sc7p5t_SIMPLE_RVT_FF_nldm_250407.lib.7z`, archive sha256
   `4a4c857f91b0fbb5efc96158c8377aa1cdc40edb387899b0dfe97ffb9db519fc`. It replaces the `211120`
   SIMPLE RVT FF file. Every other file, SS and TT included, stays at the pin `f970bd3c`.
2. With that file the FF corner of `spec/core.md` is no longer provisional and hold is graded at
   SS, TT and FF.
3. The cell-library pin does not move. Synthesis, place-and-route, DRC and LVS are unaffected.

## Evidence (`flow/core/records/2026-12-30/sta/ff-simple-fix.json`)

- The corrected file declares 0.77 V and 0 °C in both the nominal header and the selected
  operating conditions. These values match the other four FF files. It contains 56 cells.
- The same check that was inconclusive on the old file gives a median SIMPLE FF/TT delay ratio of
  **0.7354** against **0.7505** for the correctly labelled INVBUF and AO groups (within the script's
  0.05 band). The table verdict is "FF-like tables".
- The ratio skips `HAxp5`, `XNOR2x1`, `XNOR2x2`, `XNOR2xp5`, `XOR2x1`, `XOR2x2` and `XOR2xp5`. Their
  corrected FF models carry extra unconditional `non_unate` arcs that the TT and SS files lack, so the
  table lists do not line up. Elsewhere the arcs differ from SS only in how `when` conditions are
  written. The extra arcs are timed as published.

## Merge adaptation

The new file names two table templates `delay_template_7x7` and `power_template_7x7`, which the SEQ
group also defines with other index values; `flow/merge_lib.py` refuses that. `flow/core/sta.sh` renames
them `*_simple_ff` inside the extracted SIMPLE file before merging. Every table states its own
`index_1` / `index_2`, so no timing value changes.

## Alternatives rejected

- Grading hold at TT: relaxes the ratified corner set.
- Moving the cell-library pin to a newer commit: changes LEF, GDS and tech LEF inputs of the committed
  layout and its DRC/LVS records, far beyond what this corner needs.
