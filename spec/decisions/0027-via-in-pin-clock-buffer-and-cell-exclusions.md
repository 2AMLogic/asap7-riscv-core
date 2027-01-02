# 0027 — Route with M1–M2 via-in-pin, a BUFx5 clock buffer and ten cell exclusions

**Proposed 2027-01-02 for #494.** EE and market review precede operator
ratification. This changes the shared place-and-route request in
[`flow/lib.sh`](../../flow/lib.sh) (`par_request`). It changes no pin, deck,
waiver or acceptance criterion in [the core spec](../core.md).

ASAP7 is a predictive PDK. Nothing here is fabricated or measured. Every
result below is a tool result on the placeholder counter, and a counter result
does not establish a core result.

## Decision

Both flow drivers send one request. It now carries three settings:

| Field | Value |
|---|---|
| `route_pin_access` | `{"via_in_pin_bottom_layer": "M1", "via_in_pin_top_layer": "M2"}` |
| `library.cts_buffer` | `BUFx5_ASAP7_75t_R` (was `BUFx4_ASAP7_75t_R`) |
| `library.dont_use` | the ten full names below |

The exclusions are the ten base names in the pinned wheel's
`klayout_tools.decks.asap7_rules.SHIPPED_CELL_DEVIATIONS`, each with the RVT
suffix `_ASAP7_75t_R`: `AO33x2`, `BUFx2`, `BUFx4`, `BUFx4f`, `CKINVDCx9p33`,
`ICGx2p67DC`, `ICGx4DC`, `ICGx5p33DC`, `ICGx6p67DC` and `OAI22xp33`. All ten
names are in the pinned RVT LEF and the merged SS and TT Liberty.

With this request the counter reports **zero DRC violations** against the
pinned 272-category deck, down from 14. LVS and supply pairing both report
`match`. The [dated analysis](../../flow/smoke/analysis/2027-01-02-via-in-pin-bufx5.md)
compares the [new record](../../flow/smoke/records/2027-01-02-via-in-pin-bufx5/)
with the [January baseline](../../flow/smoke/records/2027-01-02/) rule by rule
and states the coverage limits of that result.

## This prevents new insertions. It does not remap the input.

`library.dont_use` becomes OpenROAD `set_dont_use` lines at the start of the
place, clock-tree and route stages. Placement, clock-tree synthesis and
repair can then no longer pick one of the ten masters. An instance that is
already in the input netlist is left alone and reaches the layout.

- **Counter.** Its synthesized netlist holds none of the ten. The three
  `BUFx4` instances in earlier counter layouts were clock buffers that
  place-and-route inserted. The new `layout/counter.def` has zero instances of
  all ten.
- **Core.** [`flow/core/records/2026-11-20/netlist.v`](../../flow/core/records/2026-11-20/netlist.v)
  already contains **116 `OAI22xp33_ASAP7_75t_R` instances** and none of the
  other nine. This request does not remove them. A core route with it can
  still carry those instances and their `SDT.ACTIVE.AUX.2` markers. That
  netlist has zero `BUFx2` and `BUFx4` instances, so the ones disclosed under
  [decision 0021](0021-sdt-active-aux-2-shipped-cell-disclosure.md) were
  inserted after synthesis. Those insertions are what this request stops.

Removing the 116 instances means re-synthesizing with the same list in
`constraints.dont_use`. That replaces the committed netlist, which
[T1 item 1](../../evidence/item1.json) attests by hash. It is a separate
decision. #495 owns the core re-route and its DRC.

## Why these values

### Via-in-pin on M1–M2

With the range set, the router discards a V1 whose M1 enclosure extends past
the pin shape it lands on. Those landings are what the merge-time repair left
behind in January: four `V1.M1.EN.1` and four `M1.S.4` markers pairing at four
landings. The [December experiment](../../flow/smoke/analysis/2026-12-29-via-in-pin.md)
showed the effect at 0.10.15. It holds at the 0.10.18 pin: the merge now
reports zero enclosures repaired and zero remaining, against 91 and 4 in
January. klt requires both bounds together, because OpenROAD treats a lone
bound as an unbounded or an empty range. No other `route_pin_access` key is
set, and none was tested.

### BUFx5 as the clock buffer

The clock buffer has to change for two reasons. `BUFx4` is one of the ten, and
it is also klt's built-in ASAP7 RVT default, so dropping the field would
select it again. klt also rejects a request whose exclusions cover the active
clock buffer.

I clipped each RVT buffer from the pinned cell GDS and ran the pinned deck on
it alone (`klt clip --cell`, then `klt drc` with `--expect-rule-categories
272`, standalone KLayout 0.30.12). Width is from the pinned LEF. Area, load
limit and input capacitance are from the merged SS Liberty.

| Buffer | Bare-cell DRC | Width (µm) | Area (µm²) | `max_capacitance`, pin Y (fF) | Input capacitance, pin A (fF) |
|---|---|---:|---:|---:|---:|
| `BUFx2` | 2 `SDT.ACTIVE.AUX.2` | 0.270 | 0.07290 | 92.16 | 0.5065 |
| `BUFx3` | clean | 0.324 | 0.08748 | 92.16 | 0.5877 |
| `BUFx4` (previous) | 2 `SDT.ACTIVE.AUX.2` | 0.378 | 0.10206 | 184.32 | 0.5114 |
| `BUFx4f` | 2 `SDT.ACTIVE.AUX.2` | 0.432 | 0.11664 | 184.32 | 0.9486 |
| **`BUFx5` (chosen)** | clean | 0.432 | 0.11664 | 184.32 | 0.5875 |
| `BUFx6f` | clean | 0.540 | 0.14580 | 184.32 | 1.1192 |
| `BUFx8` | clean | 0.648 | 0.17496 | 368.64 | 0.7958 |

`BUFx10`, `BUFx12`, `BUFx12f`, `BUFx16f` and `BUFx24` are also clean alone
and larger still.

**`BUFx5` is the smallest buffer off the list that keeps `BUFx4`'s Liberty
load limit.** It is one 54 nm placement site wider. The pinned CDL gives its
output stage 15 fins against 12. `BUFx3` is the only smaller clean buffer, and
its load limit is half of `BUFx4`'s.

This is a like-for-like replacement, not a tuned clock tree. The counter has
eight flip-flops and three clock buffers, so it cannot rank buffers for the
core. If the core's timing asks for a different buffer, #495 or #6 changes
this field with evidence from a routed core.

### Ten full names

The list names each master in full, so the report's
`cell_exclusions.requested` reads as the list and a pattern cannot swallow a
cell by accident. klt checked every name against the resolved Liberty
(`cell_exclusions.validated: true`). It adds the list to its own default,
`HB*xp*_ASAP7*`, which it lifts for hold repair only. The counter layout
holds no `HB` cell.

## Evidence on the counter

The analysis attributes each marker family with four scratch runs of
`flow/smoke/run.sh` at the 0.10.18 pin. They are scratch runs, not records.

| Request | `SDT.ACTIVE.AUX.2` | `V1.M1.EN.1` | `M1.S.4` | Total | LVS |
|---|---:|---:|---:|---:|---|
| Unchanged (the [January record](../../flow/smoke/records/2027-01-02/), reproduced byte for byte) | 6 | 4 | 4 | 14 | `match` |
| Via-in-pin only | 6 | 0 | 0 | 6 | `match` |
| `BUFx5` and the ten exclusions only | 0 | 3 | 3 | 6 | `match` |
| **All three (the [new record](../../flow/smoke/records/2027-01-02-via-in-pin-bufx5/))** | 0 | 0 | 0 | **0** | `match` |
| All three, with `BUFx3` | 0 | 0 | 0 | 0 | `match` |

Each setting clears its own family and leaves the other. Neither is enough
alone.

## Alternatives

- **Keep `BUFx4` and disclose its markers** under decision 0021. The counter
  would keep six violations. The spec's clean criterion is zero violations,
  and a disclosure does not meet it.
- **Waive the markers.** A waiver records a violation. It does not remove one,
  and the spec bars using one to relax a ratified rule.
- **`BUFx3`.** Clean on the counter as well. Rejected for the halved load
  limit, which would be a weaker clock buffer on the core without evidence
  that the core tolerates it.
- **A larger buffer (`BUFx8` and up).** Clean alone. More area and input load
  than the buffer being replaced, with no result here that calls for it.
- **Glob patterns such as `BUFx4*`.** Shorter, but a pattern can cover a cell
  nobody meant to exclude, including the clock buffer.
  [`flow/core/par_test.sh`](../../flow/core/par_test.sh) fails such a request.
- **Other pin-access keys** (`via_access_layer`, `min_access_points`). Not
  needed to clear the counter and not tested.
- **Remapping the core netlist.** Out of scope here, as above.

## Limits of this evidence

- **The counter does not exercise the `M1.S.3` risk.** The December analysis
  cites a larger block where the same M1–M2 range raised `M1.S.3` on `TIEHIx1`
  pins. 0.10.18 repairs that class at the merge. The counter reports zero
  `M1.S.3` before and after, and the merge reports zero cut edges extended, so
  this record neither shows the problem nor tests the repair. #495 must grade
  `M1.S.3` on the core.
- **Marker counts belong to the engine build that produced them.** DRC ran on
  standalone KLayout 0.30.12. The release expects 0.30.14, and the report
  records `klayout_version_mismatch: true`.
- **Clean is clean against this deck.** The deck leaves 62 rules unmodeled.
  PAD is unchecked, and `FIN.GRID` and `GATE.GRID` are opt-in and off. The
  analysis lists them.
- **No timing conclusion.** The counter's `sta.json` is an ideal-clock
  estimate on the synthesized netlist. It cannot see the clock buffer or the
  router, and it is identical in both records.

## Checks and consequences

- [`flow/core/par_test.sh`](../../flow/core/par_test.sh) renders the wrapper
  and the counter requests and checks both for the M1–M2 bounds, the clock
  buffer, coverage of the ten names and that no exclusion covers the buffer.
  It spells the ten names out itself, so a name dropped from the request fails.
- `flow/core/preroute_timing.sh` derives its request from the same template.
  Its next run uses the new buffer and exclusions.
- The committed core layout and every earlier record predate this request and
  are unchanged. The core is re-routed in #495.
- `attest/item9.json` covers `flow/lib.sh`. The superseded envelope is retained
  at `evidence/records/item9-2027-01-01-05a2d38.json` and item 9 is
  regenerated in the same change.
- **T1 item 3 stays unmet** until DRC on the final core GDS reports `clean`
  with zero violations.
