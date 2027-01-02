# asap7-riscv-core

Place-and-route of an Ibex/CVE2-class RISC-V core on
[ASAP7](https://github.com/The-OpenROAD-Project/asap7), a **predictive**
7 nm FinFET PDK — designed by AI agents driving
[klayout-tools](https://github.com/2AMLogic/klayout-tools) and the
open-source cocotb + Icarus, Yosys and OpenROAD flow.

**ASAP7 is a predictive PDK, not a foundry process.** It models a 7 nm
FinFET node for research and teaching; no fab manufactures it. This block is
**layout, DRC and timing only, and it is never fabricated.** Every result in
this repo is a tool result against a predictive model — there is no silicon,
no shuttle and no measurement at the end of the ladder.

**The core is routed on ASAP7. DRC still fails, and LVS and STA on the current layout are pending.**
The current layout is the
[2027-01-01 re-route](layout/README.md#the-current-layout-the-2027-01-01-re-route)
of `cve2_rv32imc_wrapper`, the RV32IMC wrapper around unmodified CVE2:
[`cve2_top.gds`](https://github.com/2AMLogic/asap7-riscv-core/releases/download/core-layout-2027-01-01/cve2_top.gds)
(65 MB, sha256 `ba06a504…0de2b6ee`). One run of `flow/core/par.sh` on the
[committed netlist](flow/core/records/2026-11-20/netlist.v) produced it with
`klt` 0.10.0, OpenROAD `26Q3-1510-g6cb3f2b704` and seed 1. **That run has not
been replayed**, so reproducibility is not claimed.
[The route](flow/core/records/2027-01-01/par.json) meets T1 item 2. The GDS is
over the 5 MB limit for Git, so its
[manifest](flow/core/records/2027-01-01/artifacts.json) pins it in the artifact
store. `layout/cve2_top.gds` in Git is the earlier November layout.

The [DRC run on this layout](flow/core/analysis/2027-01-01-drc.md) found
**13,819 markers in 8 rules** under the
[0.10.0 deck](spec/decisions/0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md)
(`sha256:82a03bff…dddd9f`, 272 categories, standalone KLayout 0.30.12):

- 7,075 `SDT.ACTIVE.AUX.2` markers in shipped `BUFx2`, `BUFx4`, `BUFx4f` and
  `OAI22xp33` cells, disclosed under
  [decision 0025](spec/decisions/0025-sdt-active-aux-2-disclosure-on-the-re-routed-core.md).
- 4,079 `V1.M1.EN.1` and 2,645 `M1.S.2`–`M1.S.5` markers at router V1 landings
  on library pins.
- 20 `M4.AUX.1` and `M4.AUX.2` markers at three stacked V3/V4 landings.

None is waived. **T1 item 3 stays unmet** until the final core GDS has zero
violations.

The [November layout](layout/README.md#reproduce-the-november-core-layout) used
`klt` 0.9.0, and two runs produced identical GDS files. Its
[DRC report](flow/core/records/2026-11-24/drc.json) found 20,540 markers in 11
rules under the
[0.9.0 deck](spec/decisions/0012-pin-klt-0-9-0-and-ratify-asap7-drc-deck.md)
(`sha256:14f146f0…e0f12d13`, 267 categories, reported KLayout 0.30.14).
The [analysis](flow/core/analysis/2026-11-24-drc.md) attributes 18,247 to
router and power-grid geometry covered by the [November waivers](layout/waivers/).
The remaining 2,293 are `SDT.ACTIVE.AUX.2` markers in shipped `BUFx4`, `BUFx2`
and `OAI22xp33` cells, disclosed under
[decision 0021](spec/decisions/0021-sdt-active-aux-2-shipped-cell-disclosure.md).
The re-route supersedes those waivers.

**The flow now pins `klayout-tools==0.10.18`.** The
[January counter replay](flow/smoke/analysis/2027-01-02-klt-0-10-18-replay.md)
still reports 14 DRC markers on standalone KLayout 0.30.12, the same as
[December 25](flow/smoke/analysis/2026-12-25-liberty-template-union-drc.md).
LVS and supply pairing both match with the declared `finfet_bulk` ties
(`device.finfet_bulk_tied`). The 272-category DRC deck leaves 62 rules
unmodeled. PAD remains unchecked, and `FIN.GRID` and `GATE.GRID` are opt-in.
No core route has used this pin yet. #494 owns the routing request changes and
#495 the next core run.

The operator ratified the historical 0.9.0 pin and deck follow-ups in
[decision 0023](spec/decisions/0023-ratify-klt-0-9-0-and-asap7-deck-follow-ups.md).
[Decision 0026](spec/decisions/0026-pin-klt-0-10-18-and-asap7-drc-deck.md)
supersedes the 0.10.0 pin in
[decision 0022](spec/decisions/0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md).
Both proposals await ratification.

The zero-delay `riscv-arch-test` run on the `2026-11-14` netlist passed
[72 of 72 tests](verification/records/2026-11-15/) with one exclusion under
[decision 0011](spec/decisions/0011-c-cebreak-01-mtvec-not-writable.md).
The [November 6 record](verification/records/2026-11-06/) covers the earlier netlist.

**Built agent-native.** Every specification, decision record, testbench, and
line of documentation here is produced by AI agents working from a ratified
spec and an append-only evidence trail — not human-authored work that agents
merely assisted with. Verification is the product: every claim traces to a
recorded result. Where the agents hit friction with the open-source tooling —
most often [klayout-tools](https://github.com/2AMLogic/klayout-tools) — that
friction is filed as a public issue against the tool itself, so the fix
benefits everyone using ASAP7, not just this repo.

## Why this block, on this PDK

Every other fleet PDK is a planar node at 130–180 nm. ASAP7 brings
FinFET-era layout rules — quantized device widths on a fin grid, a fixed
gate pitch, and much tighter metal rules — that klayout-tools has never had
to check. A RISC-V core is a well-understood, mid-sized digital block, so it
is a good probe: when something fails, the cause is almost certainly the PDK
setup, the rule deck or the tools, not the design.

The PDK is also not in the fleet's `open_pdks` store, so bringing it up
under `klt` — technology files, layer map, cell library, a rule deck klt can
run — is part of this repo's work, and most of its early friction.

## Scope

- **In scope**: bringing ASAP7 up under `klt`; synthesis, floorplan,
  placement, clock-tree synthesis and routing of the core; DRC and LVS of the
  result; multi-corner STA.
- **Not in scope**: designing the core (it is used unmodified from a pinned
  upstream commit), caches or SRAM, an SoC around it, and anything that
  implies manufacture.
- **Core RTL**: the same upstream core and configuration that
  `sky130-riscv-soc` selects, so the two repos stress the tools with the same
  design on very different PDKs.

## Target specification (ratified in [`spec/core.md`](spec/core.md); summary below)

All frequencies are predicted by STA against ASAP7's predictive models.

| Parameter | Target | Fallback | Stretch |
|---|---|---|---|
| Core | RV32IMC, Ibex/CVE2-class, unmodified | RV32EC | — |
| Standard cells | ASAP7 7.5-track library | — | — |
| Predicted clock (post-route STA, slow corner) | 1 GHz | 500 MHz | 1.5 GHz |
| DRC | clean against the ratified ASAP7 rule deck under `klt` | clean with every waiver recorded | — |
| LVS | clean | — | — |

Maturity ladder: ASAP7 brought up under `klt` → spec ratified → core RTL
passing the architectural tests in simulation → synthesized → placed and
routed → DRC/LVS-clean → post-route multi-corner STA closed at the target.
**That is the end of the ladder; there is no fabrication step.**
**The core is placed and routed.** The [P&R record](flow/core/records/2027-01-01/par.json)
binds the synthesized netlist to the stored core GDS. The next rung requires
clean DRC and LVS. The [DRC run on the re-routed core](flow/core/analysis/2027-01-01-drc.md)
reported 13,819 markers, and a matching core LVS report is still outstanding.

## Repo layout

```
spec/          ratified spec + decision records, including the PDK bring-up
rtl/           core configuration wrapper (the core is pinned upstream)
verification/  cocotb testbenches + architectural-test runs
flow/          ASAP7 smoke flow and its dated result records
manifests/     block manifest and the klt signoff verdict of record
attest/        klt --attest inventories; evidence/ holds the generated envelopes
layout/        GDS + DRC/LVS reports + STA reports (klayout-tools driven)
```

## Reproduce

Every committed result maps to one command below. All of them are tool results
against a predictive model; none is a measurement.

Pins these rely on: host simulators and Python in
[`verification/tool-versions.txt`](verification/tool-versions.txt) (iverilog
13.0, Verilator 5.050, Python 3.12) and cocotb in
[`verification/requirements.txt`](verification/requirements.txt); the ASAP7
commits in [`spec/pdk-bringup.md`](spec/pdk-bringup.md) section 1; and
`klayout-tools==0.8.0` for the signoff steps (decisions
[0008](spec/decisions/0008-item-6-not-applicable-and-signoff-pin.md) and
[0009](spec/decisions/0009-item-10-repo-hygiene-attestation.md)).

| Result | Command | Needs |
|---|---|---|
| Harness lint + cocotb test (placeholder DUT, no claim about the core) | `verification/run.sh` | pinned iverilog, Verilator, Python |
| Harness negative control (passes only if the broken assertion fails) | `verification/run.sh --negative-control` | same |
| [Counter smoke records](flow/smoke/records/2027-01-02/) at `klt` 0.10.18 (P&R `ok`, LVS `match`, [14 DRC markers](flow/smoke/analysis/2027-01-02-klt-0-10-18-replay.md)) | `RECORD_DATE=<new date> flow/smoke/run.sh <asap7-checkout>` | Pinned ASAP7 checkout, Yosys, OpenROAD, standalone KLayout and network for `uvx`. Use a fresh date. |
| `manifests/asap7-riscv-core.signoff.json` (tier verdict of record) | `flow/core/signoff.sh` from the committed revision ([compare or regenerate](manifests/README.md#regenerate-the-record)) | network for `uvx`, broker access for [stored outputs](layout/README.md#store-a-new-core-output) |
| `evidence/item10.json` (repo-hygiene attestation) | `uvx --python 3.12 --from "klayout-tools==0.8.0" klt signoff --attest 10 --inventory attest/item10.json -o evidence/item10.json` | pinned iverilog and Verilator (the harness checks run) |

`--python 3.12` matters for the `--attest` command: `uvx` puts its own Python
first on `PATH`, `klt` runs the harness checks with that `PATH`, and
`verification/run.sh` refuses any Python other than the pinned 3.12.

Re-check the attestation without the simulators (the harness checks are shown
as `[SKIP]`, file hashes still verified):

```sh
uvx --python 3.12 --from "klayout-tools==0.8.0" klt signoff --attest 10 \
    --inventory attest/item10.json --check evidence/item10.json
```

The attestation hashes `README.md`, `LICENSE` and the workflow files, so after
editing any of them re-run the `--attest 10 ... -o` command above, commit the
inputs and envelope, then regenerate the signoff record in the same PR. CI (`.github/workflows/ci.yml` for the
harness, `.github/workflows/signoff.yml` for the record and attestation) fails
on a stale one.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
