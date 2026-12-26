# Liberty template union: the 2026-12-25 DRC markers against 2026-12-06 (issue #241)

`flow/smoke/records/2026-12-25/` is the counter smoke flow with
`flow/merge_lib.py` keeping the table templates of every input header, at the
same `klt` 0.10.0, PDK pins, deck and place-and-route request as
`flow/smoke/records/2026-12-06/`. STA becomes complete on both corners, and the
DRC result goes from 8 markers to 14. **It is not clean.**

**ASAP7 is a predictive PDK; nothing here is fabricated or measured.** Every
number below is a tool result on the placeholder counter through a named,
pinned deck, and none is a result about the core.

## The merger is what moved the layout

A control run of the same driver, checkout and host with only
`flow/merge_lib.py` taken from `main` reproduces the 2026-12-06 `counter.def`,
`counter.gds` and `counter_asbuilt.v` byte for byte, with its 8 markers. With
this change the as-built netlist is still byte-identical and the DEF and GDS
differ. Two runs with the change produced the same DEF and GDS.

So the placement and routing difference follows from the merged Liberty alone.
The inference, not isolated further here, is that timing-driven
place-and-route now sees the flop arcs.

| Rule | 2026-12-06 | 2026-12-25 | Cause |
|---|---:|---:|---|
| `SDT.ACTIVE.AUX.2` | 6 | 6 | pinned library cell `BUFx4` |
| `M1.S.4` | 1 | 4 | unresolved M1 via landing |
| `V1.M1.EN.1` | 1 | 4 | the same four landings |

## `SDT.ACTIVE.AUX.2`: 6, the pinned cell

`counter.def` places three `BUFx4_ASAP7_75t_R` clock buffers (`clkbuf_0_clk`,
`clkbuf_1_0__f_clk`, `clkbuf_1_1__f_clk`), and the six markers are three pairs.
`BUFx4` clipped alone from the pinned cell GDS (`klt clip`) and run through the
same deck gives exactly 2 markers, both this rule. This is the shipped-cell
finding of `2026-11-05-drc.md`, at new placements.

## `M1.S.4` and `V1.M1.EN.1`: 4 + 4, four via landings

`par.json` reports these itself: `via_pad_trim.tip_check` lists four `M1.S.4`
violations, each `via_pad: true` and `router_fill: false`, and
`via_pad_trim.m1_v1_enclosures_remaining` is 4 (91 others were repaired). The
deck's markers match them one for one. Boxes are in µm.

| `M1.S.4` box, also in `tip_check` | Deck's source cell | `V1.M1.EN.1` box (`VIA_VIA12`) |
|---|---|---|
| (1.877, 2.855)–(1.899, 2.873) | `TIEHIx1` | (1.899, 2.853)–(1.917, 2.871) |
| (2.474, 3.643)–(2.493, 3.654) | `BUFx4` | (2.493, 3.645)–(2.511, 3.663) |
| (3.281, 1.235)–(3.303, 1.253) | `TIEHIx1` | (3.303, 1.233)–(3.321, 1.251) |
| (3.389, 3.067)–(3.411, 3.085) | `TIEHIx1` | (3.411, 3.069)–(3.429, 3.087) |

The third landing is the one 2026-12-06 already had, at the same box. The other
three are the same failure at new places: the released via-pad repair cannot
legalise them (klayout-tools
[#9122](https://github.com/2AMLogic/klayout-tools/issues/9122), documented as a
limitation; [#9335](https://github.com/2AMLogic/klayout-tools/issues/9335)
requests a legal reroute). None is waived here.

## The OpenROAD provenance line

`tool-versions.txt` now takes the version from stdout only, and the driver
fails if it is not version-shaped. The first 2026-12-25 run on this branch had
recorded a container image pull message there; that unmerged record set was
replaced by this run.
