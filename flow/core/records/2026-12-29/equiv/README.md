# RTL-to-netlist equivalence, module by module (2026-12-29, issue #461)

ASAP7 is a predictive PDK; nothing here is fabricated or measured, and no
timing is claimed.

**Netlist:** `flow/core/records/2026-11-20/netlist.v`,
`sha256:126ea30db50456f07f7c138490167bcc3334c760dd15b4a6f53ae56233822793`.

**Result: partial.** Three modules are proven, three are inconclusive, and no
difference between RTL and netlist was demonstrated. The run exits 3.

| Module | Verdict | Run time (s) | Matched registers (gold / gate / compared) |
|---|---|---:|---|
| `cve2_decoder` | equivalent | 2.8 | not applicable (no registers) |
| `cve2_alu` | equivalent | 11.3 | not applicable (no registers) |
| `cve2_clock_gate` | equivalent | 2.6 | 0 / 1 / 0 (see below) |
| `cve2_register_file_ff` | inconclusive | 321.9 | 1 / 992 / 0 |
| `cve2_load_store_unit` | inconclusive | 15.2 | 10 / 68 / 1 |
| `cve2_controller` | inconclusive | 10.1 | 9 / 18 / 2 |

The counts are klt's `coverage.registers`, which counts by register name: a
32-bit RTL register is one gold entry, while each unnamed netlist flip-flop is
its own gate entry. Run times are from one run on a shared worker.

The clock gate's latch is included and proven. Its RTL latch `clk_en` against
`DLLx1_ASAP7_75t_R` is not a flip-flop, so klt's flip-flop counts do not
describe it; both of its `$equiv` cells are proven.

## Why three modules are inconclusive

Synthesis kept no name on most state nets: the netlist's flip-flops drive
auto-generated `_<n>_` wires from their inverting `QN` pins. The sequential
engine pairs registers by name, so it has nothing to pair and takes no
register map from the request
([klayout-tools#12115](https://github.com/2AMLogic/klayout-tools/issues/12115)).
These three modules are **not** checked by this record.

## Method

```sh
flow/core/equiv.sh flow/core/records/2026-11-20/netlist.v <asap7-checkout> --out <dir>
```

`klt equiv`, `engine: yosys-sequential`, one run per module
(`flow/core/equiv_lib.py`), default induction depth, 600 s per stage.

- Gold: the pinned CVE2 closure plus wrapper, converted by the pinned sv2v. Its
  hash equals the netlist's `converted_verilog` (`sha256:442c8368…`).
- Parameters: read from elaborating the whole design from the wrapper. Each
  elaborated module name must equal the netlist module name, hash included.
  Values are in [`summary.json`](summary.json).
- Gate: the module's own netlist text, header renamed to the RTL module name.
- klt 0.10.15 in a throwaway `uvx` environment, newer than the spec pin because
  the report's `coverage` block is needed. The spec pin is unchanged.
  Versions: [`tool-versions.txt`](tool-versions.txt).

## Assumptions

- The sv2v conversion preserves the SystemVerilog meaning. It is not proven;
  the RTL side of each proof is the converted Verilog.
- Standard cells behave as their RVT SS Liberty functions, as Yosys reads them.
  The cell Verilog is not compared.
- **Liberty correction.** Yosys 0.67 `read_liberty` models
  `DFFASRHQNx1_ASAP7_75t_R` wrongly: its asynchronous set is active when both
  controls are deasserted
  ([klayout-tools#12114](https://github.com/2AMLogic/klayout-tools/issues/12114)).
  The script removes the two `clear_preset_var` lines from a scratch copy of
  the Liberty, which keeps the library's "clear wins" priority, then checks the
  resulting flip-flop and latch models against a truth table in Icarus. It
  stops as inconclusive if that check fails. Releasing one asynchronous control
  while the other is held is not covered by the check.
- `request.reset` (`rst_ni` active low) is set for modules with that port. It
  only starts the bounded counterexample search (stage 2) from reset; it does
  not constrain the induction proof.
- No other constraints are applied. Module inputs are unconstrained.

## Not covered

- The register file, load-store unit and controller (inconclusive, above).
- Every other netlist module, listed in `summary.json` under `not_covered`.
- Wiring between modules, at the top level and at intermediate levels.
- Timing, and the routed netlist.

## Controls and evidence

| Path | What it shows |
|---|---|
| `<module>.json`, `summary.json` | The klt reports and verdicts above. |
| [`planted-decoder/`](planted-decoder/) | `flow/core/equiv_planted.sh`: one `AND2x2` changed to `OR2x2` in a scratch copy of the decoder is reported not equivalent (exit 1), with a counterexample replayed in Icarus. |
| [`flatten/`](flatten/) | The `flatten` netlist of #458 has no module boundaries: reported, inconclusive (exit 3). |
| [`uncorrected-liberty/`](uncorrected-liberty/) | `--raw-liberty`: without the correction, klt reports a load-store unit `counterexample`. It comes from the wrong cell model, not from the netlist. The script never passes a module in this mode. |
