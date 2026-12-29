# Adder structures and flattened mapping against the baseline (issue #458)

ASAP7 is a predictive PDK and this block is never fabricated. Every timing
figure here is a **predicted pre-route estimate**: placement and clock-tree
synthesis only, no routing, wire delays estimated from placement. No T1 item
is claimed.

## Recommendation

**Change the netlist for the next route to `flatten/netlist.v`.** Against the
baseline it improves predicted SS setup WNS by 0.348 ns (-1.554 to -1.206 ns
at 1.0 ns, -0.554 to -0.206 ns at 2.0 ns) and SS setup TNS by 20 % at 1.0 ns
and 68 % at 2.0 ns. Cell area is 0.1 % smaller, instances 3.1 % more,
estimated wirelength 1.5 % shorter.

- **Neither target is met.** SS setup still fails at 1.0 ns and at 2.0 ns.
- Nothing was routed, so the gain is not shown to survive routing.
- Adopting it is a separate change (out of scope here); see the last section.
- **No adder structure is recommended.** On the hierarchical design all three
  are 0.01 to 0.02 ns worse at SS than the baseline and cost 9 to 12 % more
  area. On the flattened design all three are 0.17 to 0.27 ns worse than
  flattening alone.

## Selection rule

The best candidate is the variant with the highest (least negative) SS setup
WNS at 1.0 ns under the pinned constraints; variants within 0.01 ns are ranked
by SS setup TNS at 1.0 ns, then by cell area. `flatten` wins on WNS by 0.17 ns,
and also has the best TNS at both periods.

## Results (setup, pinned constraints, ns)

One clock on `clk_i`, no I/O delays. "Cells" is synthesis instance count; the
worst-path cell count excludes the launching flip-flop.

| netlist | SS 1.0 WNS | SS 1.0 TNS | SS 2.0 WNS | SS 2.0 TNS | TT 1.0 WNS | TT 1.0 TNS | TT 2.0 WNS | TT 2.0 TNS | cells | area (um2) | worst path (SS, 1.0 ns) |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|---|
| baseline | -1.554 | -2815.2 | -0.554 | -668.3 | -0.694 | -1103.1 | 0.306 | 0.0 | 29785 | 2695.0 | 57 cells: if_stage → decoder → alu → id_stage → controller → core → fetch_fifo → rv32imc_wrapper → fetch_fifo |
| `flatten` | -1.206 | -2259.6 | -0.206 | -211.9 | -0.455 | -749.8 | 0.545 | 0.0 | 30704 | 2692.7 | 44 cells, `_47700_/QN` to `_48039_/D` (flat names) |
| `adder-kogge-stone` | -1.567 | -2823.4 | -0.567 | -686.5 | -0.697 | -1087.0 | 0.303 | 0.0 | 33778 | 3007.2 | 54 cells: if_stage → core → register_file_ff → multdiv_fast → klt_add_kogge_stone_35 → multdiv_fast → ex_block → id_stage → wb → register_file_ff |
| `adder-sklansky` | -1.574 | -2906.6 | -0.574 | -742.5 | -0.699 | -1145.4 | 0.301 | 0.0 | 32970 | 2944.9 | 59 cells: if_stage → decoder → alu → klt_add_sklansky_34 → alu → id_stage → controller → core → fetch_fifo → rv32imc_wrapper → fetch_fifo |
| `adder-han-carlson` | -1.575 | -2896.6 | -0.575 | -733.4 | -0.702 | -1144.0 | 0.298 | 0.0 | 33171 | 2959.5 | 57 cells: if_stage → register_file_ff → multdiv_fast → klt_add_han_carlson_35 → multdiv_fast → ex_block → id_stage → wb → register_file_ff |
| `flatten-adder-kogge-stone` | -1.375 | -2400.0 | -0.375 | -343.5 | -0.572 | -846.0 | 0.428 | 0.0 | 30710 | 2683.6 | 51 cells, `_47842_/QN` to `_46802_/D` (flat names) |
| `flatten-adder-sklansky` | -1.403 | -2451.0 | -0.403 | -401.9 | -0.591 | -878.3 | 0.409 | 0.0 | 30966 | 2695.2 | 50 cells, `_48279_/QN` to `_46932_/D` (flat names) |
| `flatten-adder-han-carlson` | -1.472 | -2590.9 | -0.472 | -513.4 | -0.631 | -963.0 | 0.369 | 0.0 | 30752 | 2694.1 | 49 cells, `_48030_/QN` to `_47062_/D` (flat names) |

| netlist | flip-flops | SS 1.0 neg. endpoints / timed | SS 2.0 neg. endpoints | die area (um2) | utilisation (%) | est. wirelength (um) | clock skew (ns) |
|---|--:|--:|--:|--:|--:|--:|--:|
| baseline | 2423 | 2341 / 2425 | 1740 | 4764 | 69.96 | 83263 | 0.0337 |
| `flatten` | 2384 | 2267 / 2386 | 1351 | 4760 | 70.81 | 81998 | 0.0322 |
| `adder-kogge-stone` | 2423 | 2316 / 2425 | 1763 | 5299 | 69.46 | 94206 | 0.0327 |
| `adder-sklansky` | 2423 | 2350 / 2425 | 1765 | 5192 | 70.10 | 91813 | 0.0410 |
| `adder-han-carlson` | 2423 | 2344 / 2425 | 1771 | 5217 | 69.62 | 92217 | 0.0439 |
| `flatten-adder-kogge-stone` | 2384 | 2276 / 2386 | 1430 | 4744 | 70.63 | 82352 | 0.0351 |
| `flatten-adder-sklansky` | 2384 | 2245 / 2386 | 1521 | 4764 | 70.88 | 82968 | 0.0330 |
| `flatten-adder-han-carlson` | 2384 | 2270 / 2386 | 1616 | 4762 | 71.43 | 85682 | 0.0443 |

Placement and clock tree were built for 1.0 ns; the 2.0 ns figures re-time the
same checkpoint. No result is missing from any timing record.

### Supplementary: 0 ns input and output delay (not the pinned constraints)

| netlist | SS 1.0 WNS | SS 1.0 TNS | SS 2.0 WNS | SS 2.0 TNS |
|---|--:|--:|--:|--:|
| baseline | -1.554 | -2893.0 | -0.554 | -673.4 |
| `flatten` | -1.305 | -2332.3 | -0.305 | -213.9 |
| `adder-kogge-stone` | -1.567 | -2904.6 | -0.567 | -691.3 |
| `adder-sklansky` | -1.574 | -3002.3 | -0.574 | -747.2 |
| `adder-han-carlson` | -1.575 | -3012.0 | -0.575 | -738.1 |
| `flatten-adder-kogge-stone` | -1.375 | -2466.4 | -0.375 | -344.8 |
| `flatten-adder-sklansky` | -1.403 | -2520.4 | -0.403 | -405.3 |
| `flatten-adder-han-carlson` | -1.472 | -2664.7 | -0.472 | -517.7 |

## What was run

Every variant uses the pinned RTL, sv2v conversion, latch map, klt 0.10.0,
merged RVT SS Liberty and 1.0 ns clock of the baseline:

```bash
flow/core/synth.sh <asap7-checkout> --variant <name>
flow/core/preroute_timing.sh <asap7-checkout> \
    --netlist flow/core/records/2026-12-29/<name>/netlist.v --label <name>
```

Requests are in each `synth.json` under `core_flow.request`; input hashes are in
each `tool-versions.txt`.

| netlist | SHA-256 |
|---|---|
| `2026-11-20/netlist.v` (= `abc-control`) | `126ea30db50456f07f7c138490167bcc3334c760dd15b4a6f53ae56233822793` |
| `flatten/netlist.v` | `e05f834ea62bf889c3d023e31c9dc4445db8f865cb990f7650dc57df1f9ae86b` |
| `adder-kogge-stone/netlist.v` | `976dc00330b6d4ea0754fb01f121915119f278e41d229b3c2d6d9c2fca9c8dd2` |
| `adder-sklansky/netlist.v` | `9a0668a5167d479b6f5c5ac93f9f90caa8b9ceddea2e787add26903af150a4c4` |
| `adder-han-carlson/netlist.v` | `73fb291d9deb5d47549d4b2aa9a90eb882eee19740bf46b33b3ecac8210b9050` |
| `flatten-adder-kogge-stone/netlist.v` | `f75ab3c8cf24221d18335328436185bd169afb77e99c82d08eee47e926cc1900` |
| `flatten-adder-sklansky/netlist.v` | `59f1d486c3697458c741fd4759b55c85db44732ed66b70e4fb3b180928f531f6` |
| `flatten-adder-han-carlson/netlist.v` | `bfeedc85e7683b8b323b8990f5326c578728297b17ff89487941c83fe631d515` |

- **Adder variants** add `"arithmetic": {"adders": "<arch>"}` (default
  `min_width` 8). Each `response.arithmetic` reports `status: ok` with that
  architecture selected, at widths 31, 32, 34, 35, 40 and 64, and every
  generated adder proven `equivalent` by `klt equiv`; `synth.sh` refuses the
  run otherwise. The hierarchical netlists keep the generated adders as
  modules, so ABC does not optimise across their boundaries. That this costs
  timing is an inference, not tested on its own.
- **Flattened variants**: klt 0.10.0 has no request field for flattening
  ([klayout-tools#11986](https://github.com/2AMLogic/klayout-tools/issues/11986)).
  `synth.sh` therefore replays the run script klt wrote with
  `synth -top <top>` changed to `synth -top <top> -flatten`, and applies klt's
  netlist post-processing. It first replays the script unmodified and refuses
  to continue unless that reproduces klt's netlist (banner line aside). Each
  flattened netlist has exactly one `module`. Yosys reads back the emitted
  Verilog to measure the area and cell counts in `synth.json`.
  `klt_hierarchical_response` retains klt's original hierarchical metrics and
  netlist hash.
- For `flatten-adder-*`, `response.arithmetic` is that of the klt run whose
  script was replayed; the replay reads the same generated adder sources.
- The flattened netlists have 39 fewer flip-flops (2384 against 2423), so
  timed endpoints fall from 2425 to 2386. Which registers were removed was not
  analysed.

## Functional verification of the best candidate

`verification/gate_candidate.sh flow/core/records/2026-12-29/flatten/netlist.v
[--negative-control]`: the zero-delay gate-level riscv-arch-test I/M/C suite
against the Sail signatures (72 programs, 1 excluded), under Verilator, which
is 2-state. Records in `verification/records/2026-12-29/`, netlist SHA-256
`e05f834ea62bf889…`:

| record | programs run | failed |
|---|--:|--:|
| `gate-flatten-core-archtest.json` | 72 | 0 |
| `gate-flatten-core-archtest-negative-control.json` | 1 | 1 (intended one-word mismatch in `I-add-01`) |

The netlist is compared with the Sail model's signatures, not proven equivalent
to the RTL. The other variants were not simulated.

## If `flatten` is adopted

Repeat: `evidence/item1.json` (its derived netlist in `rtl/inventory.json`, and
`--check` would need the flattened route); P&R and its committed GDS; DRC, LVS
and ERC on that layout; the gate-level suite, with
`verification/core/archtest_common.py` pointed at the netlist and item 9
re-attested; and timing. Nothing here does any of that. A native flatten field
in klt (klayout-tools#11986) would remove the replay step.

## Effect on the existing flow

The variants sit one level below `flow/core/records/<date>/netlist.v`, so no
default flow selects them. `flow/core/synth.sh` gained the variant names, so
`evidence/item1.json` was re-attested (its `--check` still reproduces the
2026-11-20 netlist) and the superseded envelope is kept as
`evidence/records/item1-2026-12-29.json`. Historical records are unchanged.
