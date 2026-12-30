# Predicted post-route timing of the routed core (issue #32, T1 item 5)

ASAP7 is a predictive PDK and this block is never fabricated. Every figure here is a **predicted**
tool result. **Item 5 stays `unmet`: setup fails at all three corners at both periods.**

## Verdict (`klt sta`, clock `clk_i`, propagated)

| period | corner | setup WNS (ns) | setup TNS (ns) | setup violations | hold WNS (ns) | hold violations | setup | hold |
|---|---|--:|--:|--:|--:|--:|---|---|
| 1.000 ns | SS 0.63 V / 100 °C | -3.702 | -6131.09 | 2344 | +0.082 | 0 | **fail** | pass |
| 1.000 ns | TT 0.7 V / 25 °C | -2.090 | -3236.75 | 2279 | +0.056 | 0 | **fail** | pass |
| 1.000 ns | FF 0.77 V / 0 °C | -1.185 | -1641.12 | 2255 | +0.038 | 0 | **fail** | pass |
| 2.000 ns | SS | -2.702 | -3840.72 | 2266 | +0.082 | 0 | **fail** | pass |
| 2.000 ns | TT | -1.090 | -1030.00 | 1800 | +0.056 | 0 | **fail** | pass |
| 2.000 ns | FF | -0.185 | -64.70 | 642 | +0.038 | 0 | **fail** | pass |

The SS path needs about 4.70 ns (predicted 212.7 MHz; TT 323.7, FF 457.7). Neither the 1 GHz target
nor the 500 MHz fallback of decision 0003 is met, so **the fallback is not invoked**. The 2.000 ns run
is reported as information. Timing closure is issue #471.

The worst setup path at every corner and period runs from
`u_cve2_top/u_cve2_core/if_stage_i/_0960_/QN` to
`u_cve2_top/u_cve2_core/cs_registers_i/gen_cntrs[8].gen_imp.mcounters_variable_i/_641_/D`.

## Inputs and method

- Geometry: the routed DEF of #284 (`flow/core/records/2026-12-29/route-export.json`), design
  `cve2_rv32imc_wrapper`, the same DEF at every corner. That route used klt 0.9.0 and the older
  Liberty merge; the timing analysis here uses the corrected merge.
- Parasitics: OpenRCX on that DEF with the OpenROAD-flow-scripts ASAP7 rules, written as SPEF. **One
  rule set serves all three corners** (no interconnect corners), and the rules are a predictive model.
- Libraries: RVT NLDM at the pin, SIMPLE FF from [decision 0024](../../../../../spec/decisions/0024-simple-ff-corrected-liberty.md).
- Constraints: one clock on `clk_i`; no I/O delays, uncertainty or derate.
- Tool versions and hashes: `tool-versions.txt`. Requests: `sta-*.request.json`.

## Constraint coverage

`timing_status` is `constrained` and all four slacks are finite at every corner, but
`constraint_completeness` is **`incomplete`**, so hold "pass" covers only the timed endpoints.

- 100 output ports are unconstrained (no output delay). No register is unclocked (2424 clock sinks).
- Input ports have no input delay, so paths that start at them are not timed. Under the same
  constraint set, `flow/core/records/2026-12-28/preroute-timing.md` lists the untimed classes,
  including the asynchronous set/reset pins.
- Parasitics reached 24342 of 24342 nets named by the SPEF. The design nets without one are `VDD`,
  `VSS`, `boot_addr_i[0]` and `boot_addr_i[1]`. No STA-1253 or STA-1311 Liberty warnings.
- Max capacitance has 2 (SS), 3 (TT) and 3 (FF) violations. Max transition is reported as
  `unsupported` (not checked).

## Functional half

`verification/records/2026-11-05/klt-fv-core-archtest.json` records 72 programs and 0 failures
(C-cebreak-01 excluded, decision 0011); the negative control fails as intended. It was not re-run.
It is an RTL result and a collection of per-program responses, not one native `klt` report. The
manifest does not cite it or this STA, so item 5 reads `unmet`; how to cite the suite is still to be
settled when timing passes.

## Provenance caveats

- The record was produced at `input_rev` `cd80867`, before `flow/core/sta.sh` was committed. After the
  run the script gained: a glob for the tech LEF filename, generation of `ff-simple-fix.json`,
  pinning of the SPEF `*DATE` line and a `sta_script` provenance row. The final script was run end to
  end with `klt sta` replaced by a stub replaying these reports: merged-input Liberty, DEF and Verilog
  hashes and `ff-simple-fix.json` matched. `ff-simple-fix.json` here was made by the same
  `ff_simple_check.py` on the same files, outside the recorded run.
- `spef_content_hash` in the reports covers a SPEF that carries the run time in its `*DATE` line.
  Without that line both runs give sha256
  `be9a852841c7e614b9d4efc61567b1cb302f2f7b7bcd2da380ae18c802da10f0`.
