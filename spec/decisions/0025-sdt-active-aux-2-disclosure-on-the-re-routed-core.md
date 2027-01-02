# 0025 — The `SDT.ACTIVE.AUX.2` disclosure, restated for the re-routed core at the 0.10.0 deck

**Status:** proposed 2027-01-02. It takes the EE and market keys before the
operator ratifies. Follows
[decision 0021, the `SDT.ACTIVE.AUX.2` shipped-cell disclosure](0021-sdt-active-aux-2-shipped-cell-disclosure.md),
which binds itself to the 0.9.0 deck hash and says a bump of the deck or the
cell library re-opens it;
[decision 0022, the `klt` 0.10.0 and ASAP7 DRC deck pin](0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md),
which made that bump and re-attributed the counter; the operator ruling in
klayout-tools #4530; and the core DRC record
`flow/core/records/2027-01-01-drc/` (issue #277, attribution in
`flow/core/analysis/2027-01-01-drc.md`). No earlier record is edited, no pin
changes and no rule is relaxed.

**ASAP7 is a predictive PDK; nothing here is fabricated or measured.** Every
count below is a tool result against the pinned deck.

**Decision.**

1. **The 7,075 `SDT.ACTIVE.AUX.2` markers of the 2027-01-01-drc record are a
   disclosed exception, not a waiver, on the terms of decision 0021.** The
   record checks the layout with sha256
   `ba06a504e9f0a27733cc9d3a32236e9d89cc1a8a056b79f1a70bbba60de2b6ee`
   against the deck
   `sha256:82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f`
   (272 categories). All 7,075 markers lie inside instances of four masters
   on klt's shipped-cell deviation list, base and mirrored `$VAR1` variants,
   and 0 lie outside one:

   | Master | Placed | Markers | Per instance |
   |---|---:|---:|---:|
   | `BUFx2_ASAP7_75t_R` | 2,740 | 5,480 | 2 |
   | `BUFx4_ASAP7_75t_R` | 470 | 940 | 2 |
   | `OAI22xp33_ASAP7_75t_R` | 129 | 645 | 5 |
   | `BUFx4f_ASAP7_75t_R` | 5 | 10 | 2 |

   They stay in the report's violation count. No waiver file covers them and
   nothing is suppressed in the deck.
2. **The three conditions of the #4530 ruling are met on this layout at this
   deck hash.** *Reproduces on the bare cell:* each of the eight cell
   definitions in the stored GDS (the four masters, base and `$VAR1`) was
   written out alone and checked with the pinned deck
   (`--expect-rule-categories 272` satisfied). Each reports
   `SDT.ACTIVE.AUX.2` and no other rule: 2 markers for `BUFx2`, `BUFx4` and
   `BUFx4f`, 5 for `OAI22xp33`. Those per-cell counts times the placed
   counts give 7,075, so the bare cells account for every marker. *Pinned to
   named cells:* the four masters above, all on klt's deviation list with
   the rationale decision 0021 quotes. *Stated:* by this record.
   `BUFx4f` is new here. The November layout placed none.
3. **T1 item 3 stays `unmet` while these markers are present**, exactly as
   decision 0021 item 3 says. `status: "clean"` with zero violations against
   the pinned deck remains the acceptance in `spec/core.md`.
4. **The count is set by flow-inserted buffers, and the flow-side
   alternative is still not taken.** The committed netlist instantiates no
   `BUFx2`, `BUFx4` or `BUFx4f` and 116 `OAI22xp33`. Placement and
   clock-tree repair inserted the buffers: 2,740 `BUFx2` here against 346 on
   the November layout. A buffer list that avoids the ten deviation-list
   masters would remove most of the family at the source. Issue #277 puts
   that change out of scope, so it needs its own issue and a re-route.

**Consequences.**

- Every later core DRC record at this deck hash restates the per-master
  counts, as this one does. A change of the deck hash or of the cell library
  pin re-opens this record, as it re-opened decision 0021.
- Decision 0021 stays the record for the 2026-11-24 report and the 0.9.0
  deck. This record does not amend it.
- The marker count is not stable across routes of the same netlist. It
  moved from 2,293 to 7,075 with no netlist change, so a quoted count always
  names its layout hash.

**Rejected:** waiving the family under decision 0005 (it misstates the
cause, as decision 0021 explains); editing decision 0021 in place (a
committed record is not rewritten); changing the repair or CTS buffer list
in this record's PR (out of scope for #277, and it would need a third
route).
