# RTL-to-netlist equivalence with a stated register map (2026-12-31, issue #478)

ASAP7 is a predictive PDK; nothing here is fabricated or measured, and no
timing is claimed.

**Netlist:** `flow/core/records/2026-11-20/netlist.v`,
`sha256:126ea30db50456f07f7c138490167bcc3334c760dd15b4a6f53ae56233822793`.
The regenerated converted RTL hashes to
`sha256:442c836867cbab82ca113c008655a9fcef4775e7baffc2ad50640c774d7a28e4`,
the netlist's recorded `converted_verilog`.

**Result: still partial.** The register file, load-store unit and controller
remain **inconclusive**. No difference between RTL and netlist was
demonstrated. The run exits 3. The blockers are now specific.

| Module | Verdict | Run time (s) | Map entries / gate flip-flops | Blocker |
|---|---|---:|---|---|
| `cve2_decoder` | equivalent | 3.5 | no flip-flops | |
| `cve2_alu` | equivalent | 9.0 | no flip-flops | |
| `cve2_clock_gate` | equivalent | 3.4 | latch only, paired by name | |
| `cve2_register_file_ff` | inconclusive | 254.6 | 992 / 992 | tied-off set |
| `cve2_load_store_unit` | inconclusive | 32.6 | 68 / 68 | tied-off set |
| `cve2_controller` | inconclusive | 32.7 | 8 / 18 | re-encoded FSM (and tied-off set/reset) |

Run times are from one run on a shared worker and exclude the diagnostic.

## Commands

```sh
D=flow/core/records/2026-12-31/equiv
N=flow/core/records/2026-11-20/netlist.v
flow/core/equiv.sh "$N" <asap7-checkout> --out "$D"
flow/core/equiv_planted.sh "$N" <asap7-checkout> --module cve2_decoder \
  --map-dir "$D" --out "$D/planted-decoder"
flow/core/equiv_planted.sh "$N" <asap7-checkout> --module cve2_load_store_unit \
  --map-dir "$D" --out "$D/planted-load-store-unit"
```

klt 0.10.17, Git `b37cfc81f05a7577295bb6e6c07c97884b33c9d0`, in a throwaway
`uvx` environment (it is not on PyPI). The `spec/core.md` pin is unchanged.
Tool and input hashes: [`tool-versions.txt`](tool-versions.txt).

## Register maps

`flow/core/equiv_map.py` derives each `<module>.map.json` inside the run above,
from the converted RTL, the netlist module and the Liberty. To regenerate the
maps, rerun the first command with a new `--out`; `--map-dir` reads committed
maps instead.

- Both sides are lowered by Yosys and simulated with the same random inputs
  (seed 478, 512 lanes, 256 cycles, reset in the first cycle only).
- The netlist flip-flop stays a black box, so its instance name survives. It is
  evaluated from its Liberty `ff` group.
- A flip-flop is mapped only if exactly one RTL bit has the same trace or its
  complement, and no other flip-flop claims that bit.
- Every mapped flip-flop (1068 in total) stores the **complement** of its RTL
  bit, as expected behind a `QN` output.
- **The map is a hint, not evidence.** It decides nothing; klt's proof does.

`<module>.request.json` holds the `register_map` that reached klt (scratch
paths redacted), and klt echoes it in `<module>.json`. How klt paired the bits
is in `summary.json` under `register_map.klt_pairing`. On the three inconclusive
runs klt listed **no pairs**: its transition check stopped before pairing.

## Blockers

### Tied-off set on a set/reset flip-flop (all three)

The library's flip-flop has both `SETN` and `RESETN`. The netlist ties the
unused one to a tie-high cell. klt imports the cell faithfully as a set-and-reset
flip-flop and does not remove the constant control, so its type differs from the
RTL's reset-only register:

```
register addr_last_o[0] is $_DFF_PN0_ in gold but $_DFFSR_PPP_ in gate
```

([klayout-tools#12354](https://github.com/2AMLogic/klayout-tools/issues/12354))

The 2026-12-29 run did not get this far, because no register was paired.

### Re-encoded state machine (controller)

Synthesis re-encoded the 4-bit `ctrl_fsm_cs` one-hot into 10 flip-flops, which
accounts for the 18 gate flip-flops against 12 RTL bits (8 + 10). In simulation,
each of the 10 (`_699_` to `_708_`) tracks exactly one value of `ctrl_fsm_cs`,
0 to 9, or its complement: see `one_hot_decode` in
[`cve2_controller.map.json`](cve2_controller.map.json). That is an observation,
not a proof. `register_map` pairs one flip-flop with one bit, so these 10 and
the 4 RTL bits stay unmapped. klt's transition check does not read
`fsm_encoding`
([klayout-tools#12355](https://github.com/2AMLogic/klayout-tools/issues/12355));
no `fsm_encoding` run was made here.

## Diagnostic: is the tie-off the only blocker? (not a verdict)

For each inconclusive module with flip-flops, the script also reruns the
request with the tied control removed: it moves each instance, in a scratch
netlist, to a derived Liberty cell without that pin. Both inputs are modified,
so this **does not establish equivalence of the committed netlist**. Reports:
`<module>.tie-diagnostic.json`.

| Module | Controls removed | klt status | Pairs proven |
|---|---|---|---|
| `cve2_register_file_ff` | 992 `SETN` | equivalent | 992 of 992, all complemented |
| `cve2_load_store_unit` | 68 `SETN` | equivalent | 68 of 68, all complemented |
| `cve2_controller` | 17 `SETN`, 1 `RESETN` | inconclusive | none (FSM still unmapped) |

So for the first two modules the maps are complete and correct, and the klt gap
is what stands between them and a verdict.

## Cell model check

The Liberty is passed to klt as shipped; the scratch edit of 2026-12-29 is gone.
klt writes its Liberty import into the proof script. The check takes that import
from a probe request, simulates the two sequential cells in Icarus, and then
requires every module's proof script to carry the same import
(`proof_used_checked_cell_import`). Counterexample replay uses the netlist klt
writes from that imported design.

| Import | `DFFASRHQNx1_ASAP7_75t_R` mismatches | `DLLx1_ASAP7_75t_R` mismatches |
|---|---:|---:|
| plain Yosys `read_liberty` | 3 (fails) | 0 |
| klt 0.10.17 proof script | 0 | 0 |

A failed or unconfirmed check gives no verdict. Releasing one asynchronous
control while the other is held is not covered.

## Negative controls

One `AND2x2` changed to `OR2x2` in a scratch copy of one module. Both are
`not_equivalent`, exit 1, with `confirmed_by_simulation: true`.

| Path | Module | Map |
|---|---|---|
| [`planted-decoder/`](planted-decoder/) | `cve2_decoder` | none needed |
| [`planted-load-store-unit/`](planted-load-store-unit/) | `cve2_load_store_unit` | the clean run's |

The load-store unit counterexample comes from klt's bounded search. It shows the
mapped setup catches this change, although the clean run of the same module is
inconclusive.

## Assumptions and not covered

As in the [2026-12-29 record](../../2026-12-29/equiv/README.md): the sv2v
conversion is not proven; standard cells behave as their RVT SS Liberty
functions; `rst_ni` only starts the bounded search. Not covered: the three
inconclusive modules, every netlist module listed under `not_covered`, wiring
between modules, timing, and the routed netlist.
