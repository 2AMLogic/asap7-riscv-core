# Counter with via-in-pin, a BUFx5 clock buffer and ten cell exclusions

**The counter reports zero DRC violations.** With the request of
[decision 0027](../../../spec/decisions/0027-via-in-pin-clock-buffer-and-cell-exclusions.md),
`klt drc` returns `status: clean` against the pinned 272-category deck. The
[January baseline](../records/2027-01-02/) had 14 markers. LVS and supply
pairing both report `match`. There is no residual marker and no waiver.

ASAP7 is a predictive PDK. These are tool results on the placeholder counter
through a named, pinned deck. Nothing was fabricated or measured. **A counter
result does not establish a core result, and T1 item 3 stays unmet** until DRC
on the final core GDS is clean.

"Clean" here has the limits stated under
[Clean criteria and coverage](#clean-criteria-and-coverage).

## What ran

`RECORD_DATE=2027-01-02-via-in-pin-bufx5 flow/smoke/run.sh <asap7-checkout>`
wrote the [new record](../records/2027-01-02-via-in-pin-bufx5/) from the
[pinned upstream and submodules](../../../spec/pdk-bringup.md). The date was
already taken by the baseline, so the record has its own label.

| Item | [January baseline](../records/2027-01-02/) | [New record](../records/2027-01-02-via-in-pin-bufx5/) |
|---|---|---|
| `klt` | 0.10.18, commit `1878a840167d` | same |
| Standalone KLayout (DRC) | 0.30.12, binary SHA-256 `1e67b171…f4005395` | same |
| KLayout module expected by the release | 0.30.14 (`klayout_version_mismatch: true`) | same |
| KLayout module (LVS) | 0.30.14 | same |
| Yosys | 0.67+post (`b8e7da6f`) | same |
| OpenROAD | `26Q3-1510-g6cb3f2b704`, seed 1 | same |
| uvx | 0.13.5 | 0.13.9 |
| DRC deck | `sha256:8f7edc4d…b8b6095d`, 272 categories, flat | same |
| LVS deck | `sha256:5c58a50e…f5ebee76` | same |
| Synthesized netlist SHA-256 | `9c43663a…5c2880f3` | same |
| `par.req.json` SHA-256 | `50d28d53…988f51fd` | `21332f9f…9bf0da3f` |

The two requests differ in three fields and nothing else: `route_pin_access`
is new, `library.dont_use` is new, and `library.cts_buffer` is `BUFx5` where it
was `BUFx4`.

All six steps recorded `ran` at `klt 0.10.18`. Synthesis, place-and-route and
predicted netlist STA returned `ok`. Place-and-route reached `route`.
[ERC](../records/2027-01-02-via-in-pin-bufx5/erc.json) returned `not_checked`
(exit 4) because ASAP7 has no antenna-ratio table (klayout-tools #4090). DRC
and LVS ran on this run's own routed `layout/counter.gds`, not on a stand-in
cell.

## DRC, rule by rule

| Rule | January | New | Change |
|---|---:|---:|---|
| `SDT.ACTIVE.AUX.2` | 6 | 0 | cleared |
| `V1.M1.EN.1` | 4 | 0 | cleared |
| `M1.S.4` | 4 | 0 | cleared |
| `M1.S.3` | 0 | 0 | none before, none after |
| `M1.S.2` | 0 | 0 | none before, none after |
| Each of the other 267 categories | 0 | 0 | none before, none after |
| **Total** | **14** | **0** | 14 cleared, 0 new, 0 remaining |

No rule gained a marker, so there is nothing to locate: the report's
`violations` list is empty and `rule_counts` is `{}`. The 14 January markers
and their boxes are in the [January replay](2027-01-02-klt-0-10-18-replay.md).

Both counts come from standalone KLayout 0.30.12 running the deck flat. Counts
can vary with the engine build, so they are quoted with it.

## Clean criteria and coverage

The [spec's criteria](../../../spec/core.md) for "DRC clean" hold for
[this report](../records/2027-01-02-via-in-pin-bufx5/drc.json):

- `status: clean` with `violation_count: 0`.
- `coverage_assertion` is satisfied: 272 categories expected, 272 observed.
  The 272 names are the same as in the January report.
- `provenance.deck.content_hash` equals the pinned
  `sha256:8f7edc4d0b4926d1234bd3d39d54a37a9fddd58779f620707a187453b8b6095d`.
  The deck is passed by file, so `released` is `false`, as the spec expects.
- `provenance.input.content_hash` equals the SHA-256 of this record's
  `layout/counter.gds`.

It is clean against that deck and no wider. Not checked:

- **62 unmodeled rules.** `ACTIVE.AUX.3`, `ACTIVE.LUP.1`, `GATE.AUX.2`;
  `M4`–`M7` `.AUX.4`, `.S.3`, `.S.4`, `.S.5` and `.W.4`; `M8` and `M9` `.S.4`
  to `.S.8`; `V0.LIG.AUX.2`, `V0.LIG.EN.4`, `V0.LISD.EN.2`, `V0.LISD.EN.3`,
  `V0.M1.AUX.3`, `V1.M2.AUX.2`, `V2.M3.AUX.2`, `V7.M8.AUX.2`, `V7.W.1`;
  `V0`–`V3` `.S.1` to `.S.4`; and `V4.S.2`, `V5.S.2`, `V6.S.2`, `V7.S.2`. The
  report's `coverage.unmodeled_rules` has the full list, identical to
  January's.
- **PAD.** `coverage.unchecked_rules` is empty and still omits it.
- **`FIN.GRID` and `GATE.GRID`.** Opt-in, and off in this run.
- Rules that need track, net, corner or grid predicates, and FEOL/MOL
  increments, as [the bring-up record](../../../spec/pdk-bringup.md) states.

The klt ASAP7 deck is not the upstream Calibre deck.

## Which setting cleared which markers

Four scratch runs of `flow/smoke/run.sh` at the same pins separate the
settings. **They are scratch runs, not records**, and are not committed. Each
used a copy of the tree with only `par_request` in `flow/lib.sh` edited.

| Request | `par.req.json` SHA-256 | `SDT.ACTIVE.AUX.2` | `V1.M1.EN.1` | `M1.S.4` | Total | LVS | `counter.gds` SHA-256 |
|---|---|---:|---:|---:|---:|---|---|
| Unchanged | `50d28d53…988f51fd` | 6 | 4 | 4 | 14 | `match` | `047396c4…175e7158` |
| Via-in-pin only | `5e70ff25…e2f8fab2` | 6 | 0 | 0 | 6 | `match` | `709e38c0…0dbf6106` |
| `BUFx5` and exclusions only | `9424d9e4…dbcd18ce` | 0 | 3 | 3 | 6 | `match` | `5d8d2652…331f456b` |
| All three | `923466bf…6047b917` | 0 | 0 | 0 | 0 | `match` | `476ba298…b5d2089a` |
| All three, with `BUFx3` | `5e28c9be…85bb95b7` | 0 | 0 | 0 | 0 | `match` | `dcde9549…51331486` |

- The unchanged run reproduced the January DEF, GDS and as-built netlist byte
  for byte on this host.
- Via-in-pin clears the eight landing markers and leaves the six in `BUFx4`.
- The buffer and exclusions clear those six. One landing pair goes with them:
  it sat on a `BUFx4` pin. Three pairs on `TIEHIx1` pins remain.
- The "all three" scratch run sent the same request value as the record, laid
  out differently in the file. Its DEF, GDS and as-built netlist are
  byte-identical to the record's, so the result repeated.

The `BUFx3` row is why the choice of buffer is not a DRC question on the
counter. [Decision 0027](../../../spec/decisions/0027-via-in-pin-clock-buffer-and-cell-exclusions.md)
gives the reason for `BUFx5` and the bare-cell DRC of each candidate.

## What moved in the layout

| File | January SHA-256 | New SHA-256 |
|---|---|---|
| `counter.def` | `3f0669f0ea9a44cab6da3a37f925e6810d8ef7f3b731cf52072eba391538b844` | `bc3e70d0c3b3126b715688ab6c1ce5fc29022769b82fb74daa20e45dc0ba321a` |
| `counter_asbuilt.v` | `f54c3c4bbefb0cce97b07a0a7b73cafc409539ad658f1e00644a93281d254c45` | `f55deb82ccc9d6d2930b97896e8307ba682a5e72cd12f9bceb901c8c5d37407c` |
| `counter.gds` | `047396c4bc2dd819b62296edbd36e765e1ef52cbe01b6c4ff294dd2e175e7158` | `476ba298dfe07228b82b6f58431026a1f1d2847c4fdad56fc154808bb5d2089a` |

The `COMPONENTS` section of `counter.def` goes from 131 to 129 instances.
Three `BUFx4` clock buffers become three `BUFx5`, and the wider buffers
displace one `FILLER` and one `FILLERxp5`. Every other master keeps its count.
**None of the ten excluded masters appears**: `AO33x2`, `BUFx2`, `BUFx4`,
`BUFx4f`, `CKINVDCx9p33`, `ICGx2p67DC`, `ICGx4DC`, `ICGx5p33DC`, `ICGx6p67DC`
and `OAI22xp33` each have zero instances.

| [`par.json`](../records/2027-01-02-via-in-pin-bufx5/par.json) field | January | New |
|---|---:|---:|
| `via_pad_trim.m1_v1_enclosures_repaired` | 91 | 0 |
| `via_pad_trim.m1_v1_enclosures_remaining` | 4 | 0 |
| `via_pad_trim.tip_check.violations` | 4 | 0 |
| `via_pad_trim.m1_landing_cut_edges_extended` | 0 | 0 |
| `route_drc_violation_count` | 0 | 0 |
| `wirelength_um` | 87 | 88 |

The router now chooses landings that need no enclosure repair at the merge.
`cell_exclusions` records the ten requested names, klt's own default
`HB*xp*_ASAP7*` and `validated: true`. The generated scripts carry the ten
`set_dont_use` lines at the start of the place, clock-tree and route stages,
`clock_tree_synthesis -root_buf BUFx5_ASAP7_75t_R -buf_list BUFx5_ASAP7_75t_R`
and `detailed_route … -via_in_pin_bottom_layer M1 -via_in_pin_top_layer M2`.
The logs hold no `DRT-0606`, `DRT-0607` or `DRT-0609` warning.

## LVS

[LVS](../records/2027-01-02-via-in-pin-bufx5/lvs.json) returned `match` with
zero errors: 418 of 418 devices and 230 of 230 nets matched. The derived
`power_connectivity.status` is also `match`. That verdict proves supply pairing
only, not power-grid continuity.

- Layout: this record's `layout/counter.gds`, by path and by hash.
- Reference: this record's `layout/counter_asbuilt.v`
  (`environment.reference_sha256` equals its SHA-256), expanded through the
  pinned cell CDL.
- Deck: `asap7`, `sha256:5c58a50e5f6a9099810b3fde37eaa8d93b0897653cb6597a831baac1f5ebee76`,
  the spec pin.
- `options.finfet_bulk` is `{"nmos": "VSS", "pmos": "VDD"}`. The cells draw no
  taps, so the tie is an assumption, disclosed by the tool as
  `device.finfet_bulk_tied`.

## Predicted timing

These are `worst_slack_ns` and `worst_hold_slack_ns` from each record's
`sta.json`, in ns, for a 1.0 ns clock. SS is 0.63 V and 100 °C. TT is 0.7 V and
25 °C.

| Record | Corner | Predicted worst setup slack (ns) | Predicted worst hold slack (ns) |
|---|---|---:|---:|
| [January](../records/2027-01-02/sta.json) | SS | 0.67248 | −0.02825 |
| January | TT | 0.78165 | −0.02116 |
| [New](../records/2027-01-02-via-in-pin-bufx5/sta.json) | SS | 0.67248 | −0.02825 |
| New | TT | 0.78165 | −0.02116 |

**Predicted hold slack is negative at both corners in both records**, with
`hold_violation_count: 9` at each corner and no setup violation.

These are `netlist_estimate` results: the synthesized counter netlist with an
ideal clock and no placement, routing, clock tree or wire load. Both records
time the same netlist (SHA-256 `9c43663a…5c2880f3`), so the figures are
identical and **say nothing about the new request**. STA at this step cannot
see the clock buffer or the router. They are not post-route figures, and no
core timing follows from them.

One provenance field is missing. The new `sta.json` has `engine_version:
null` where January's has `26Q3-1510-g6cb3f2b704`. The run was on a loaded
shared host, where klt's 5 s `openroad -version` probe timed out and the
report recorded nothing (klayout-tools #12595, open). The same run's
`tool-versions.txt` and `par.json` both record OpenROAD
`26Q3-1510-g6cb3f2b704`. Apart from that field, the two `sta.json` files
differ only in per-corner invocation ids and script hashes.

## What this does not show

- **Nothing about the core.** The core netlist already contains 116
  `OAI22xp33` instances, which `library.dont_use` does not remap. #495 re-routes
  the core with this request and grades its DRC.
- **Nothing about `M1.S.3` under via-in-pin.** The counter has none before or
  after, and the merge extended no cut edge, so the 0.10.18 repair for that
  class was not exercised.
- **Nothing about the clock tree's timing.** See above.

## Reproduce

From the repository root, with the pinned ASAP7 checkout:

```sh
RECORD_DATE=<new-label> flow/smoke/run.sh <asap7-checkout>
```

`run.sh` refuses an existing label. Compare the new `drc.json` `status`,
`violation_count` and `provenance`, and the SHA-256 of `layout/counter.gds`,
with the values above. For a scratch row, copy the tree, edit the three fields
of `par_request` in the copy's `flow/lib.sh` and run the same command there.
