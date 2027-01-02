# 0026 — Pin klayout-tools 0.10.18 and the ASAP7 DRC deck

**Proposed 2027-01-02 for #493.** EE and market review precede operator
ratification. This changes the flow pin in [the core spec](../core.md)
and supersedes the release and DRC hash of
[decision 0022](0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md).

ASAP7 is a predictive PDK. Nothing here is fabricated or measured. The
[replay](../../flow/smoke/analysis/2027-01-02-klt-0-10-18-replay.md)
checks the placeholder counter only.

## Release and deck identity

Use `klayout-tools==0.10.18` for the smoke flow, core synthesis, place-and-route,
DRC, LVS and the artifact client. The annotated
[tag v0.10.18](https://github.com/2AMLogic/klayout-tools/releases/tag/v0.10.18)
peels to commit `1878a840167d2727683d3b3834e67fe2f7e2b288`. The
[PyPI wheel](https://pypi.org/project/klayout-tools/0.10.18/#files)
`klayout_tools-0.10.18-py3-none-any.whl` has SHA-256
`edf205bddfc7b7eef915438221db634c0b6f67bcccfaa1a083be5796d120cdc9`.
Its `_build_info.py` and all six [January reports](../../flow/smoke/records/2027-01-02/)
identify that commit.

| Wheel contents | Decision 0022 | This decision |
|---|---|---|
| Release | 0.10.0 | 0.10.18 |
| `klayout_tools/decks/asap7.drc` SHA-256 | `82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f` | `8f7edc4d0b4926d1234bd3d39d54a37a9fddd58779f620707a187453b8b6095d` |
| Default DRC categories | 272 | 272 |
| `klayout_tools/decks/asap7.py` SHA-256 (LVS) | `5c58a50e5f6a9099810b3fde37eaa8d93b0897653cb6597a831baac1f5ebee76` | unchanged |

I checked both wheels against the SHA-256 values published by PyPI and
hashed the extracted decks. The flow still requires each reported
`provenance.deck.content_hash` to match. DRC takes the packaged deck by
file (`released: false`) and LVS selects `asap7` by name (`released: true`).

## Why this release

0.10.18 is the first PyPI release with all the changes needed for #494.
The [December experiment](../../flow/smoke/analysis/2026-12-29-via-in-pin.md)
already exercised the opt-in `route_pin_access` field (klayout-tools #10349)
on 0.10.15. That wheel also includes the V1 enclosure repairs (#9335 and
#11085), but lacks the repair for a via landing that cuts a library pin
edge short enough to trigger `M1.S.3` (#12102). The 0.10.18 merge includes
that repair. Upstream #11090 and #11080 documented remaining markers.

This change keeps [`par_request`](../../flow/lib.sh) intact, including
the explicit power straps and clock buffer chosen before the upgrade.
The release reserves ASAP7 `HB*` delay cells for hold repair (#11927), so
an unchanged request alone cannot guarantee an unchanged route. The new
GDS merge preserves master names and fine-grid library geometry (#12081,
#12174). The counter DEF and as-built netlist stayed byte-identical, while
the GDS changed on GATE and LIG.

## Differences in the DRC deck

Comparing the two packaged decks shows identical rule output declarations.
The January report matches all 272 default category names from
`klt drc --engine klayout --deck-file asap7.drc --list-rule-categories`.
The following changes explain why the hash moves despite the same count.

- **Execution mode.** Flat remains the default. Opt-in hierarchical
  execution uses KLayout deep mode, reads 13 sensitive rules' inputs flat
  and falls back to flat for magnified or non-orthogonal placements.
  Progress lines identify the active phase and mode for timeout diagnostics.
- **Grid.** The deck checks geometry on the common grid of the input
  database unit and 0.25 nm. This preserves fractional thresholds that
  would otherwise round away on coarser streams. Both counter inputs
  already use 0.25 nm.
- **Via checks.** For Manhattan geometry the deck can skip isolated
  rectangular cuts with at least 5 nm of metal at both ends of either
  axis. Those cuts already satisfy the asymmetric enclosure test. The
  remaining candidates go through the original checks for `V0.M1.EN.1`,
  `V1.M1.EN.1`, `V1.M2.EN.2` and `V2.M3.EN.2`.

The same 62 rules remain unmodeled. An empty `coverage.unchecked_rules`
still omits PAD. The limits on track, net, corner and grid predicates,
FEOL/MOL increments and the opt-in `FIN.GRID` and `GATE.GRID` checks stand.
As in [decision 0013](0013-asap7-deck-record-follow-ups.md), a clean
claim must disclose those limits and identify the deck by hash.

## Checks and consequences

- The standalone DRC engine was KLayout 0.30.12 in both runs. The expected
  version rose from 0.30.13 to 0.30.14, so both report a version mismatch.
  The existing record writer continues to tag the binary directory and
  preserve the basename and digest. Although 0.10.18 supports portable
  paths, this keeps the record format stable. All six reports passed
  `env-provenance lint-envelope` with no allowed prefixes.
- [Counter DRC](../../flow/smoke/records/2027-01-02/drc.json) reports **14
  violations**, unchanged from December 25. The bare-cell check and
  transformed edges in the replay renew the
  [decision 0021 disclosure](0021-sdt-active-aux-2-shipped-cell-disclosure.md)
  for six `SDT.ACTIVE.AUX.2` markers in three `BUFx4_ASAP7_75t_R` instances
  on the January counter GDS at this deck hash. The four `V1.M1.EN.1` and
  four `M1.S.4` markers also count. No waiver or suppression applies.
- [Counter LVS](../../flow/smoke/records/2027-01-02/lvs.json) and derived
  supply pairing both match with the existing `device.finfet_bulk_tied`
  assumption. The extraction deck and both acceptance tests are unchanged.
- The artifact client now requires Python 3.11 or newer. The signoff job
  uses 3.12 for both environments and keeps the grader at
  `klayout-tools==0.8.0` under
  [decision 0008](0008-item-6-not-applicable-and-signoff-pin.md).
  The workflow and README require a new item 10 envelope. No item 9 input
  changed. Both envelopes passed the 0.8.0 checks.

The core layout, DRC report and shipped-cell disclosure in
[PR #491](https://github.com/2AMLogic/asap7-riscv-core/pull/491)
remain bound to 0.10.0 until #495 reruns the core after #494. The November
core records retain their 0.9.0 provenance. No earlier record, waiver,
PDK, cell library, RTL or netlist changes here. **T1 item 3 stays unmet**
until DRC on the final core GDS reports `clean` with zero violations.
