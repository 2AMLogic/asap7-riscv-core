# Load-driven ABC mapping against the unconstrained mapping (issue #454)

ASAP7 is a predictive PDK and this block is never fabricated. Every timing
figure here is a **predicted pre-route estimate**: placement and clock-tree
synthesis only, no routing, wire delays estimated from placement. No T1 item
is claimed.

## Recommendation

**Keep `flow/core/records/2026-11-20/netlist.v` (byte-identical to
`abc-control`) for the next route.** Load-driven mapping changes predicted
timing very little and costs area and wire:

- SS setup WNS improves by 0.024 ns at both periods (TT: 0.028 ns). At 2.0 ns
  it is still -0.531 ns, against -0.554 ns for the baseline.
- SS setup TNS is 0.7 % worse at 1.0 ns and 1.2 % better at 2.0 ns.
- More endpoints miss at SS: 2348 against 2341 at 1.0 ns, and 1860 against
  1740 at 2.0 ns.
- Area is 3.9 % larger, instances 5.8 % more, estimated wirelength 11.3 %
  longer. Routing may erode a 0.024 ns margin; that is an inference, nothing
  was routed.

This is one driving cell and one load value. It does not show that no ABC
setting helps.

**Selection for the 2.0 ns run.** The issue asks for 2.0 ns STA on the selected
candidate. It was run on the baseline and on `abc-load`, so the comparison at
2.0 ns does not depend on picking one from the 1.0 ns ranking. `abc-control`
has the baseline's bytes, so the baseline run is its run. **Neither netlist
meets 2.0 ns at SS**, so the 500 MHz fallback is not met on this estimate;
both meet it at TT.

## Netlists

Both come from `flow/core/synth.sh <asap7-checkout> --variant <name>`: same
pinned RTL, sv2v conversion, latch map, klt 0.10.0, merged RVT SS Liberty and
1.0 ns clock. Input hashes (identical for the two) are in each
`tool-versions.txt`; the requests are in `synth.json` under `core_flow.request`.

| netlist | `constraints.abc_constr` | reported `abc_constr.source` | ABC timing | SHA-256 |
|---|---|---|---|---|
| 2026-11-20 (klt 0.9.0) | omitted | null | null | `126ea30d…22793` |
| `abc-control` | omitted | null | null | `126ea30d…22793` |
| `abc-load` | `BUFx2_ASAP7_75t_R`, 3.898 fF | `request` | 1542.9 ps | `ad2b469b…bb736` |

- **The tool upgrade and the Liberty correction did not change the unconstrained
  mapping**: `abc-control` is byte-identical to the November 20 netlist.
- **Basis for the two values**: `ABC_DRIVER_CELL` and `ABC_LOAD_IN_FF` of
  OpenROAD-flow-scripts `11aa833a11488c3a540a1d8eb4caa23fd22df703`,
  `flow/platforms/asap7/config.mk` (the revision the flow's wire RC already
  comes from). ORFS's `DONT_USE_CELLS` was not applied: it is a separate change.
- ABC's 1542.9 ps is the largest of its per-module, wire-less figures. It is
  not comparable with the STA numbers below. The worst STA paths cross module
  boundaries, which per-module mapping does not optimise as one path (an
  inference about why the gain is small).

## Synthesis

| netlist | area (um2) | instances |
|---|--:|--:|
| baseline / `abc-control` | 2694.9672 | 29785 |
| `abc-load` | 2800.5701 | 31509 |

## Predicted setup timing, pinned constraints

One clock on `clk_i`, no I/O delays. Negative endpoints are distinct endpoints,
each counted once at its worst slack over all path groups.

| netlist | period (ns) | corner | WNS (ns) | TNS (ns) | timed endpoints | negative-slack endpoints |
|---|--:|---|--:|--:|--:|--:|
| baseline / control | 1.0 | SS | -1.5544 | -2815.2 | 2425 | 2341 |
| `abc-load` | 1.0 | SS | -1.5306 | -2835.5 | 2425 | 2348 |
| baseline / control | 1.0 | TT | -0.6941 | -1103.1 | 2425 | 2206 |
| `abc-load` | 1.0 | TT | -0.6664 | -1101.0 | 2425 | 2207 |
| baseline / control | 2.0 | SS | -0.5544 | -668.3 | 2425 | 1740 |
| `abc-load` | 2.0 | SS | -0.5306 | -660.1 | 2425 | 1860 |
| baseline / control | 2.0 | TT | 0.3059 | 0.0 | 2425 | 0 |
| `abc-load` | 2.0 | TT | 0.3336 | 0.0 | 2425 | 0 |

**Coverage**: no difference between the netlists. Each times 2424 `D` pins and
one clock-gating check; each leaves 100 output ports unconstrained, and the
reset pins and input paths untimed (causes in
[`../2026-12-28/preroute-timing.md`](../2026-12-28/preroute-timing.md)).

The 1.0 ns baseline reproduces the 2026-12-28 figures. Placement and clock tree
were built for 1.0 ns; the 2.0 ns rows re-time the same checkpoint.

## Supplementary: 0 ns input and output delay (not the pinned constraints)

Both netlists time 4948 endpoints (the 2425 above, 2409 `RESETN`, 14 `SETN`,
100 outputs). WNS equals the pinned WNS in every row.

| netlist | period (ns) | corner | setup TNS (ns) | negative-slack endpoints |
|---|--:|---|--:|--:|
| baseline / control | 1.0 | SS | -2893.0 | 2440 |
| `abc-load` | 1.0 | SS | -2915.1 | 2447 |
| baseline / control | 1.0 | TT | -1122.1 | 2294 |
| `abc-load` | 1.0 | TT | -1121.1 | 2296 |
| baseline / control | 2.0 | SS | -673.4 | 1765 |
| `abc-load` | 2.0 | SS | -665.3 | 1885 |
| baseline / control | 2.0 | TT | 0.0 | 0 |
| `abc-load` | 2.0 | TT | 0.0 | 0 |

## Placement (klt, 1.0 ns, SS)

| netlist | die area (um2) | utilisation (%) | estimated wirelength (um) | clock skew (ns) |
|---|--:|--:|--:|--:|
| baseline / control | 4763.62 | 69.96 | 83263 | 0.0337 |
| `abc-load` | 4944.76 | 68.44 | 92645 | 0.0360 |

Timing records: `preroute-baseline/` and `preroute-abc-load/`, written by
`flow/core/preroute_timing.sh <asap7-checkout> --netlist <path> --label <name>`
(commands and hashes in their `tool-versions.txt`).

## Functional verification of the netlists

`verification/gate_candidate.sh <netlist> [--negative-control]`: the zero-delay
gate-level riscv-arch-test I/M/C suite against the Sail signatures, with the
unchanged `excluded.json` (72 programs, 1 excluded), vendor cell Verilog and
testbench. Records: `verification/records/2026-12-29/`.

**Limits.** The simulator is **Verilator 5.050, not the Icarus** used by
`run.sh --core --gate`: under Icarus a program took minutes on this host.
Verilator is 2-state, so X propagation is not checked. The netlist is compared
with the Sail model's signatures, not proven equivalent to the RTL:
`klt equiv`'s sequential engine at 0.10.0 stopped on the RTL side with
`Gold module contains memories or processes` (klayout-tools#9756).

| record | tested netlist SHA-256 | programs run | failed |
|---|---|--:|--:|
| `gate-abc-control-core-archtest-negative-control.json` | `126ea30db50456f0…` | 1 | 1 |
| `gate-abc-control-core-archtest.json` | `126ea30db50456f0…` | 72 | 0 |
| `gate-abc-load-core-archtest-negative-control.json` | `ad2b469b63565cd7…` | 1 | 1 |
| `gate-abc-load-core-archtest.json` | `ad2b469b63565cd7…` | 72 | 0 |

Each negative control flips one expected signature word of one program, and
the failure is that one-word mismatch. `abc-control`'s hash is also the
November 20 netlist's, so its run covers the baseline.

## If `abc-load` were adopted instead

Repeat: `evidence/item1.json` (its derived netlist in `rtl/inventory.json`, and
`synth.sh`'s default request would need `abc_constr` for `--check` to
regenerate it); P&R and its committed GDS; DRC, LVS and ERC on that layout; the
gate-level suite, with `verification/core/archtest_common.py` pointed at the
netlist and item 9 re-attested; and timing. Nothing here does any of that.

## Effect on the existing flow

- These netlists sit at `flow/core/records/2026-12-29/<variant>/netlist.v`, one
  level below what `par.sh`, `lvs.sh`, `drc.sh` and `synth.sh --check` select.
  `committed_record_path HEAD netlist.v`, the selection `par.sh` uses, still
  prints `flow/core/records/2026-11-20/netlist.v`, SHA-256
  `126ea30db50456f07f7c138490167bcc3334c760dd15b4a6f53ae56233822793`.
- Historical records are unchanged. `flow/core/synth.sh` gained the variant
  option, so `evidence/item1.json` was re-attested (its `--check` still
  reproduces the November 20 netlist) and the superseded envelope is kept as
  `evidence/records/item1-2026-11-20.json`.
