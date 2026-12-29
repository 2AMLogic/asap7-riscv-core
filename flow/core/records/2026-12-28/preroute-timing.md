# Predicted pre-route timing of the core with the corrected Liberty merge (issue #450)

ASAP7 is a predictive PDK and this block is never fabricated. Every timing
figure here is a **predicted** tool result. **Wire delays are estimates** from
cell placement (`estimate_parasitics -placement`), not extracted from routes.
No T1 item is claimed.

## Verdict

- **#284 should route a new layout, not reproduce the old one.** The library
  fix changes placement and clock-tree synthesis almost everywhere (below). The
  committed `layout/cve2_top.gds` was routed with the old library, so a
  byte-comparing `par.sh --check` at this revision is expected to fail. That
  expectation is an inference; nothing was routed here.
- **1 GHz does not look reachable** from this netlist and flow. At SS the worst
  setup slack is -1.554 ns at a 1.0 ns clock, a path of about 2.55 ns.
- **The 500 MHz fallback does not look reachable as the flow stands either.**
  A 2.0 ns clock needs the worst slack to be at least -1.0 ns at this 1.0 ns
  analysis, so the SS path is about 0.55 ns too long before routing. This is a
  judgement from a pre-route estimate, not an STA run at 2.0 ns.
- At TT (-0.694 ns, about 1.69 ns) 500 MHz would be met on this estimate. The
  target is stated at the slow corner, so this does not change the verdict.

## What was run

- Command: `flow/core/preroute_timing.sh <asap7-checkout>`. Revisions, tool
  versions and library, netlist and script hashes: `tool-versions.txt`.
- Netlist: `flow/core/records/2026-11-20/netlist.v`.
- Flow: the pinned `par_request` (seed 1, same floorplan and settings), with
  `target_stage` `cts` instead of `route`. **Stage reached: clock-tree
  synthesis.** No global or detailed route. The request is in
  `preroute-timing.json`.
- Variants: `new` is `flow/merge_lib.py` at the input revision; `old` is the
  same file at `10453cd9376ca9c1206f7dcd02b1c58e8b135a54`, the parent of the
  template-union fix 52ce9cb (its SS library hash equals the one in the
  2026-11-22 record). `repeat` is a second `new` run. Netlist, tools, settings
  and seed are the same in all three.
- STA: each placement is timed with the **corrected** library at SS and TT,
  clock `clk_i` 1.0 ns, propagated through the built clock tree.
- The pinned flow places at SS. TT is analysis of that SS placement; nothing
  was placed at TT.

## Constraint coverage (corrected-library placement, same counts at SS and TT)

The pinned constraint set is one clock and no I/O delays.

| endpoint class | total | timed (pinned) | not timed, cause |
|---|--:|--:|---|
| flip-flop and latch `D` pins | 2424 | 2424 | none |
| clock-gating check | 1 | 1 | none |
| flip-flop `RESETN`/`SETN` pins | 4846 | 0 | 2423 are driven from `rst_ni`, which has no input delay; 2423 are the other pin of each flip-flop, tied high |
| output ports | 104 | 0 | 100 have no output delay (listed in the JSON and `check_setup` reports); `instr_addr_o[1:0]` and `data_addr_o[1:0]` are the other 4 and stay untimed even with a delay (constant address bits) |

The 100 listed by `check_setup`: `instr_addr_o[31:2]`, `data_addr_o[31:2]`,
`data_wdata_o[31:0]`, `data_be_o[3:0]`, `core_sleep_o`, `data_req_o`,
`data_we_o`, `instr_req_o`. All 156 non-clock input ports have no input delay,
so paths starting at them are not timed.

## Predicted slack, pinned constraints

| placement | corner | setup WNS (ns) | setup TNS (ns) | hold WNS (ns) | hold TNS (ns) |
|---|---|--:|--:|--:|--:|
| corrected library | SS | -1.5544 | -2815.2 | 0.0794 | 0.0 |
| corrected library | TT | -0.6941 | -1103.1 | 0.0546 | 0.0 |
| old library | SS | -3.3518 | -5566.6 | 0.0824 | 0.0 |
| old library | TT | -1.8675 | -2883.0 | 0.0562 | 0.0 |

Setup and hold each cover 2425 endpoints. No result is missing
(`missing_results` is empty). The flow's own in-flow STA agrees for the
corrected library (SS setup -1.55415 ns, hold 0.0794 ns) and reports
`unconstrained` (1e+39) for the old one, with STA-1253 warnings for the
dropped table templates. That matches the 2026-11-22 record's symptom.

### Supplementary: 0 ns input and output delay

Not part of the pinned flow. It adds the boundary and reset paths: 4948 timed
endpoints (the 2425 above, 2409 `RESETN`, 14 `SETN`, 100 outputs).

| placement | corner | setup WNS (ns) | setup TNS (ns) | hold WNS (ns) | hold TNS (ns) |
|---|---|--:|--:|--:|--:|
| corrected library | SS | -1.5544 | -2893.0 | -0.4138 | -471.4 |
| corrected library | TT | -0.6941 | -1122.1 | -0.2804 | -312.6 |
| old library | SS | -3.3518 | -5713.9 | -0.4077 | -380.0 |
| old library | TT | -1.8675 | -2948.4 | -0.2770 | -256.5 |

The negative hold slack here comes with assuming inputs that change at the
clock port's edge while the clock reaches the flip-flops about 0.35 to 0.38 ns
later. It depends on the assumed input delay and is not a finding about the
core. Real I/O budgets are a spec question.

## Ten worst setup paths, corrected library

`core/` stands for `u_cve2_top/u_cve2_core/`. Module names come from the
netlist hierarchy; the modules each path passes through are in the JSON
(`modules_traversed`), and full cell-by-cell reports are in `reports/`.

### SS

| # | slack (ns) | startpoint | start module | endpoint | end module |
|--:|--:|---|---|---|---|
| 1 | -1.5540 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1393_/D` | `cve2_fetch_fifo` |
| 2 | -1.5540 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1402_/D` | `cve2_fetch_fifo` |
| 3 | -1.5520 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1382_/D` | `cve2_fetch_fifo` |
| 4 | -1.5520 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1394_/D` | `cve2_fetch_fifo` |
| 5 | -1.5520 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1399_/D` | `cve2_fetch_fifo` |
| 6 | -1.5520 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1405_/D` | `cve2_fetch_fifo` |
| 7 | -1.5510 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1391_/D` | `cve2_fetch_fifo` |
| 8 | -1.5510 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1386_/D` | `cve2_fetch_fifo` |
| 9 | -1.5510 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1409_/D` | `cve2_fetch_fifo` |
| 10 | -1.5510 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1383_/D` | `cve2_fetch_fifo` |

All ten start at one `if_stage` flip-flop and end in the prefetch FIFO. The
worst passes through decoder, ALU, ID stage and controller logic (57 cell
outputs on the path, including the clock-to-output arc).

### TT

| # | slack (ns) | startpoint | start module | endpoint | end module |
|--:|--:|---|---|---|---|
| 1 | -0.6941 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_12324_/D` | `cve2_register_file_ff` |
| 2 | -0.6935 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_12323_/D` | `cve2_register_file_ff` |
| 3 | -0.6914 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_12451_/D` | `cve2_register_file_ff` |
| 4 | -0.6904 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_11811_/D` | `cve2_register_file_ff` |
| 5 | -0.6898 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_11812_/D` | `cve2_register_file_ff` |
| 6 | -0.6854 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_12452_/D` | `cve2_register_file_ff` |
| 7 | -0.6845 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_11809_/D` | `cve2_register_file_ff` |
| 8 | -0.6831 | `core/if_stage_i/_0963_/QN` | `cve2_if_stage` | `core/register_file_i/_12321_/D` | `cve2_register_file_ff` |
| 9 | -0.6804 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1399_/D` | `cve2_fetch_fifo` |
| 10 | -0.6803 | `core/if_stage_i/_0974_/QN` | `cve2_if_stage` | `core/if_stage_i/prefetch_buffer_i/fifo_i/_1393_/D` | `cve2_fetch_fifo` |

## Placement difference, old against corrected library

Instances matched by name; tap and endcap cells excluded.

| quantity | corrected | old |
|---|--:|--:|
| instances | 34419 | 31046 |
| utilisation (%) | 69.9576 | 63.4886 |
| estimated wirelength (um) | 83263.3 | 70701.2 |
| clock skew (ns) | 0.03368 | 0.07687 |

Of 30597 instance names in both, 11 keep the same cell, location and
orientation; 354 change cell type. Displacement is 3.6886 um median,
5.0042 um mean and 72.4673 um maximum, on a die of 4763.62 um2 (about 69 um
square). 3822 names exist only in the corrected run and 449 only in the
old one (names of tool-inserted buffers need not correspond).

The `repeat` run is identical to `new` in every instance's cell, location and
orientation, so the difference is not run-to-run variation.

## Limits

- Pre-route: routing can move these numbers in either direction.
- The old-library comparison was run on klt 0.10.0, today's pin. The committed
  layout was produced with klt 0.9.0, so this does not show that the old-library
  run here equals the committed layout's placement.
- No FF corner (decision 0002).
