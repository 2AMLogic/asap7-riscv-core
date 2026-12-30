# Predicted post-route timing of the routed core (issue #32, T1 item 5)

ASAP7 is a predictive PDK and this block is never fabricated. Every figure here is a **predicted**
tool result. **Item 5 stays `unmet`: setup fails at all three corners at both periods.**

## Verdict (`klt sta`, clock `clk_i`, propagated)

| period | corner | setup WNS (ns) | setup TNS (ns) | setup violations | hold WNS (ns) | hold violations | setup | hold |
|---|---|--:|--:|--:|--:|--:|---|---|
| 1.000 ns | [SS 0.63 V / 100 °C](sta-1ns-SS.json) | -3.702 | -6130.59 | 2344 | +0.082 | 0 | **fail** | pass |
| 1.000 ns | [TT 0.7 V / 25 °C](sta-1ns-TT.json) | -2.090 | -3236.44 | 2279 | +0.056 | 0 | **fail** | pass |
| 1.000 ns | [FF 0.77 V / 0 °C](sta-1ns-FF.json) | -1.185 | -1640.94 | 2255 | +0.038 | 0 | **fail** | pass |
| 2.000 ns | [SS 0.63 V / 100 °C](sta-2ns-SS.json) | -2.702 | -3840.26 | 2266 | +0.082 | 0 | **fail** | pass |
| 2.000 ns | [TT 0.7 V / 25 °C](sta-2ns-TT.json) | -1.090 | -1029.83 | 1799 | +0.056 | 0 | **fail** | pass |
| 2.000 ns | [FF 0.77 V / 0 °C](sta-2ns-FF.json) | -0.185 | -64.70 | 642 | +0.038 | 0 | **fail** | pass |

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
- In the driver-to-net diagnostics, OpenSTA reported 355 `STA-2204` errors per run
  (`get_property NULL is not an object`). The generated Tcl catches those lookups and continues.
  Treat the driver-to-net detail as partial. The engine also warned that register power activity
  did not converge within 50 passes (`STA-2402`). This record grades timing only.

## Functional half

`verification/records/2026-11-05/klt-fv-core-archtest.json` records 72 programs and 0 failures
(C-cebreak-01 excluded, decision 0011); the negative control fails as intended. It was not re-run.
It is an RTL result and a collection of per-program responses, not one native `klt` report. The
manifest does not cite it or this STA, so item 5 reads `unmet`; how to cite the suite is still to be
settled when timing passes.

## Reproduction

The six reports were generated with the committed driver at `267f272c728f4efebdaa496d268713f8bbe47eee`.
Set `ASAP7_DIR` to the pinned checkout and `ROUTE_EXPORT_DIR` to the unpacked #284 bundle.
Run from that revision with an unused record date.

```bash
RECORD_DATE=YYYY-MM-DD STA_SPLIT_CORNERS=1 flow/core/sta.sh "$ASAP7_DIR" "$ROUTE_EXPORT_DIR"
```

Each `sta-<period>-<corner>.request.json` has a corresponding native `klt sta` response.
The run used `klayout-tools==0.10.0` and the Linux x86-64 OpenROAD build
`26Q4-4932-g463a21e510` (executable SHA-256
`9da9611a9864c6e92e849f4023357a18b846bbd2543ca87217c0ae2690f581e2`).
OpenRCX and all six timing analyses used that build. OpenROAD reported 36 technology-LEF
conversions rounded to the 1000 DBU/µm grid when reading the routed design.

The driver verified the staged DEF and Verilog against the route-export record at the run revision.
It normalized the SPEF date before launching STA. The SPEF digest in every report is
`7093f77ace0dfeae7d957d6074e55818a3b1f7e65e4b2f2ed1900fd4dd4e9b26`.
The driver checked each response against its clock, period, corner and staged DEF, SPEF and
Liberty bytes before publishing the complete set. The full input hashes are in
[tool-versions.txt](tool-versions.txt).
