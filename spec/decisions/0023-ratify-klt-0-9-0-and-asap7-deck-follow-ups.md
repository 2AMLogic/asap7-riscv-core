# 0023 — Ratification of the klt 0.9.0 pin and ASAP7 deck follow-ups

**Status:** accepted 2026-12-19. The operator ratified the klt pin in
[decision 0012](0012-pin-klt-0-9-0-and-ratify-asap7-drc-deck.md) and the corrections and claims rule in
[decision 0013](0013-asap7-deck-record-follow-ups.md). This record supersedes the
`proposed` status in those two files. [Operator ruling on #174, `d19-w7-f3`](https://github.com/2AMLogic/asap7-riscv-core/issues/174#issuecomment-7873625227)

## Basis for ratification

- **0012 (klt pin).** On PR #66, independent EE and market reviewers assessed
  `a70fc0fb53a59b5da79e8cad01ad7ab5e75299cc`. On November 6 the operator
  ratified that head by merge under `r7-q20` (merge commit `3d221a6`).
  [EE `approve`](https://github.com/2AMLogic/asap7-riscv-core/pull/66#issuecomment-6691311983) ·
  [Market `competitive`](https://github.com/2AMLogic/asap7-riscv-core/pull/66#issuecomment-6691312507) ·
  [Operator ruling `r7-q20`](https://github.com/2AMLogic/asap7-riscv-core/pull/66#issuecomment-6692370623)
- **0013 (deck follow-ups).** Both November 19 reviews on #174 cover
  `0ea4eb36c484c27b6b18f0213f2a1cf9a791b5db`. One Builder session ran and
  posted the EE and market reviews separately. Both verdicts disclose that limit
  on reviewer independence. [EE `approve`](https://github.com/2AMLogic/asap7-riscv-core/issues/174#issuecomment-6998654790) ·
  [Market `competitive`](https://github.com/2AMLogic/asap7-riscv-core/issues/174#issuecomment-6998655093)

## Which pins apply

| Scope | klt for DRC, LVS and smoke | DRC deck SHA-256 | Default rule categories |
|---|---|---|---:|
| Historical pin ratified here | 0.9.0 | `14f146f02cd731de3e0b59452eadfdab9c2c947724a219a1002a31b5e0f12d13` | 267 |
| Current pin in [the core spec](../core.md) | 0.10.0 | `82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f` | 272 |

[Decision 0022](0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md) introduced the
current pin. Its status is `proposed`. Both releases use the 0013 LVS extraction
deck `asap7` at `sha256:5c58a50e5f6a9099810b3fde37eaa8d93b0897653cb6597a831baac1f5ebee76`.
The separate `klt signoff` pin is 0.8.0.

Under 0013, a buyer-facing DRC or LVS clean claim must identify the klt ASAP7 deck
by hash and apply to the DUT checked on the predictive PDK. The DRC flow passes
the packaged deck by file (`released: false`), and LVS selects its deck by name
(`released: true`). The content hash identifies each deck. PAD is unchecked even
though the DRC report lists an empty `coverage.unchecked_rules`. The November 5
counter run reported DRC `violations` and LVS `mismatch`.
[Counter DRC report](../../flow/smoke/records/2026-11-05/drc.json) ·
[Counter LVS report](../../flow/smoke/records/2026-11-05/lvs.json)
