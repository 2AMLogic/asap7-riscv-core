# 0022 — Pin `klayout-tools==0.10.0` for DRC, LVS and the smoke flow; ratify the 0.10.0 ASAP7 DRC deck hash

**Status:** proposed 2026-12-06. A ratification PR: it takes the EE and market keys before the operator ratifies.
Follows
[decision 0012, the `klt` 0.9.0 and ASAP7 DRC deck pin](0012-pin-klt-0-9-0-and-ratify-asap7-drc-deck.md),
its correction in [decision 0013](0013-asap7-deck-record-follow-ups.md), and the measured recheck of
`flow/smoke/analysis/2026-11-23-upstream-disposition-recheck.md` (issue #245), which found both fixes this
bump waits on merged upstream but unreleased. Implements issue #246. No earlier record is edited.

**ASAP7 is a predictive PDK; nothing here is fabricated or measured.** Every count below is a tool result
on the placeholder counter through the pinned deck, not a result about the core.

## Decision

1. **The `klt` pin in [`spec/core.md`](../core.md) becomes the release `klayout-tools==0.10.0`.** It
   supersedes the 0.9.0 release pin of decision 0012 for DRC, LVS, the smoke flow,
   core synthesis and core place-and-route.
   `klt signoff` stays at `klayout-tools==0.8.0` (decision 0008, `manifests/README.md`,
   `.github/workflows/signoff.yml`). Items 9 and 10 were re-attested at 0.8.0 after their inputs changed.
   Item 9 ran the core cold start. Each regenerated envelope passed `klt signoff --attest <item>
   --inventory attest/item<item>.json --check evidence/item<item>.json` at that pin.
2. **The DRC deck hash that "DRC clean" means is replaced:**

   | | Pin of decisions 0012 / 0013 | Pin of this decision |
   |---|---|---|
   | Build | `0.9.0` (`v0.9.0`, `5dbbad05ff42`) | `0.10.0` (`v0.10.0`, `9152898a2cde`) |
   | DRC `provenance.deck.content_hash` | `sha256:14f146f02cd731de3e0b59452eadfdab9c2c947724a219a1002a31b5e0f12d13` | `sha256:82a03bffe81e6335038cf687333983dde090d4c262f72bc64d4dde7345dddd9f` |
   | `--expect-rule-categories` | 267 | 272 |
   | LVS `provenance.deck.content_hash` | `sha256:5c58a50e5f6a9099810b3fde37eaa8d93b0897653cb6597a831baac1f5ebee76` | unchanged |

   Both drivers require the reported deck SHA-256 to match the pin. Renaming or
   substituting a rule in the deck changes that hash even if the count stays at 272.
   The count checks that the engine registered all 272 categories on the layout.
   For this replay, the sorted `coverage.rule_categories` in each December DRC report
   also matched all 272 names from `klt drc --engine klayout --deck-file asap7.drc
   --list-rule-categories` with the default deck variables. This is the basis for
   keeping the hash and count checks without maintaining a separate rule-name file.

3. **The LVS deck pin of decision 0013 stands unchanged.** The 0.10.0 wheel packages `asap7.py` with the
   same SHA-256, and `klt deck info --deck asap7` on 0.10.0 reports it as the extraction deck.
4. **"Not checked yet" is unchanged in substance.** The 0.10.0 report, like the 0.9.0 one, lists
   `coverage.unchecked_rules` as empty; its 62 `unmodeled_rules` (67 in 0.9.0) are the same rules minus
   the five this release began checking, still the ones needing track, net, corner or grid predicates
   (klayout-tools #3147) and FEOL/MOL increments (#2812). PAD is still not named by the tool. A clean
   claim states these as unchecked itself, as before.
5. **The explicit-strap PDN recipe is kept.** At 0.10.0 the `asap7sc7p5t` preset is accepted with the RVT
   overlay key and builds a PDN (klayout-tools #7001, fixed by PR #7231). The released deck reports
   8 markers on the explicit-strap counter and 20 on the preset counter. On that evidence the flow
   retains the explicit request in `flow/lib.sh`. Both counts, and every December DRC report, were measured on
   standalone KLayout 0.30.12 (`klayout_version_mismatch: true`; 0.10.0 was tested against 0.30.13), so this
   choice is scoped to that engine build and is not re-measured on 0.30.13. [Replay and per-rule comparison](../../flow/smoke/analysis/2026-12-06-klt-0-10-0-replay.md)
6. **The DRC engine's binary is scrubbed, not allowed.** Since klayout-tools #5844 (first released in
   0.10.0; 0.9.2 recorded only an explicit `--klayout-binary` override) every
   `klt drc --engine klayout` report records the standalone KLayout that ran
   the deck as `environment.klayout_binary`, an absolute host path. `klt drc` has no `portable_paths` at this pin
   (`--portable-paths` is klayout-tools #9008, merged after the tag), and
   `klt env-provenance lint-envelope` fails `flow/smoke/run.sh` on the bare path. `flow/record_lib.py`
   now rewrites that field's directory to `<klayout-bin-dir>`, the remedy the pinned release documents;
   the basename and `environment.klayout_binary_sha256` are carried unchanged, and the lint keeps an
   empty allow-list.
7. **Renew the shipped-cell disclosure for the December explicit-strap counter.** The six
   `SDT.ACTIVE.AUX.2` markers identified below remain in the violation total under this decision's
   0.10.0 deck hash. Core attribution under this deck requires a new core DRC run (#277).

## Release identity

- Tag `v0.10.0`, an annotated tag (object `bfc16335218242993a02902f443d81bffd26ad63`, 2026-12-03) on
  commit `9152898a2cde84ba0ec2d95b1053ba3274053108`; published 2026-12-05T04:30Z. Upstream release
  tracker klayout-tools #6930 closed as completed 2026-12-06.
- PyPI wheel `klayout_tools-0.10.0-py3-none-any.whl`, SHA-256
  `7318120b43cbb86075d43ce064bf6aac7be2610bc732004a91fd20a62e0d9393`. Read from that wheel:
  `klayout_tools/decks/asap7.drc` is `sha256:82a03bff…dddd9f` (53,659 bytes) and
  `klayout_tools/decks/asap7.py` is `sha256:5c58a50e…ebee76` (14,575 bytes), both equal to the hashes
  the records carry. Every record's `provenance.klt_git_commit` is `9152898a…`.
- The wheel declares `klayout>=0.30`: the Python module the DEF→GDS merge and LVS run on is whatever
  PyPI serves, not a pinned version.

## What the release carries for this flow

Each merge commit is an ancestor of `v0.10.0` (GitHub compare API, `behind_by: 0`):

| klt change | Issue | Merge commit |
|---|---|---|
| Repair opposing ASAP7 M1 landing pads (pad–pad tips) | #4508, PR #7142 | `5b02378e3d12` |
| Accept the ASAP7 RVT descriptor key for the PDN preset and post-route SPEF | #7001, PR #7231 | `d77516188c71` |
| Repair guarded ASAP7 M1 pad-to-wire tip spacing | #7397, PR #7442 | `3c5876425124` |
| Repair the pdngen M2-M5 power stack after the DEF→GDS merge | #6909, PR #7084 | `237b98d89af5` |
| Repair router off-grid M4 after the DEF→GDS merge | #7817, PR #7823 | `052d9b51fc0c` |
| Check asymmetric ASAP7 V1 enclosure by M1 (`V1.M1.EN.1`) | PR #7476 | `c65558d99` |
| Check ASAP7 upper-metal via end caps | PR #7774 | `7bdc35058` |
| Measure `M4–M7 W.3` per polygon across the track | #7226, PR #7339 | `f728b5af6c80` |

## What changed in the deck

`diff` of the two packaged `asap7.drc` files (84 lines):

1. **Five rule categories are added** (267 + 5 = 272): `V0.M1.EN.1` (Table 3.11.1, M1 end-caps V0 with
   5 nm on one of two opposite sides and 5 nm or 0 nm on the other), `V1.M1.EN.1` (Table 3.13.1, M1
   enclosure of V1 on opposite sides at least 5 nm and 2 nm), `V1.M2.EN.2` and `V2.M3.EN.2` (Table
   3.13.1, upper-metal via end caps) and `V3.M4.AUX.2` (Table 3.13.1, V3 exactly as wide as M4 across
   the M4 length). All five were listed in 0.9.0's `coverage.unmodeled_rules`. The deck retains all
   267 previous categories.
2. **One existing check's implementation changed:** the `M4–M7 W.3` even-multiple widths are measured
   per polygon across the track (`Region#width` with the across-track angle) instead of on the merged
   edge set, which paired a wide shape's edge with a separate shape's edge across a gap
   (klayout-tools #7226). This can remove false width markers across gaps. The counter shows
   no W.3 count change.
3. **The header comment states 272**, the correction klayout-tools #5073 asked for and decision 0013
   noted was still stale at 0.9.0, and the opt-in grid-origin comment no longer says "263".

The deck retains the existing rule IDs and their numeric thresholds. The two opt-in grid-origin rules
(`FIN.GRID.1`, `GATE.GRID.1`) remain outside the default categories, and this repo still does not pass them.

## Evidence

`flow/smoke/records/2026-12-06/`, one run of `flow/smoke/run.sh` against the pinned ASAP7 checkout with
the explicit-strap request of `flow/lib.sh` unchanged, every step at `run_state: "ran"` on
`klt 0.10.0`, exit status 0. `par.json` is `ok` and its routed DEF and as-built netlist are
byte-identical to the 2026-11-21 record's; only the DEF→GDS merge differs. `drc.json` carries the new
hash and 272 categories. LVS is `match` with 0 errors on the unchanged deck hash, and its
`power_connectivity.status` reads `match` where the 0.9.0 record read `unchecked` (klayout-tools #5757).

The December counter reports **8 violations**, against 44 in the November 0.9.0 record.
Six are the shipped-cell `SDT.ACTIVE.AUX.2` markers documented below.
The 28 `V4.M4.EN.1` and 7 `V4.M5.EN.2` PDN-stack
markers are gone (the power-stack repair), and so are the two `M1.S.5` router tips (the pad-to-wire
repair grew each landing's cut-flush face from 22 nm to 37 nm). Two markers remain at one router via
landing that no repair reaches: the `M1.S.4` tip at its 2026-11-21 coordinates and one `V1.M1.EN.1`
on the same cut, the rule this release began checking. Upstream closed #9122 after PR #9126
documented this limitation of 0.10.0. Both violations remain in the deck result. A follow-up
requests a legal reroute for the paired failure. [Upstream disposition](https://github.com/2AMLogic/klayout-tools/pull/9126) · [Routing request #9335](https://github.com/2AMLogic/klayout-tools/issues/9335)

For core T1 item 3, #277 must reroute the core and grade its final GDS against the pinned deck.
If that run reproduces the landing failure, the route or via access must change and pass DRC
and LVS again. Shipped-cell violations also count. Item 3 stays unmet until the core report
is `clean` with zero violations. The counter run and the upstream ticket do not satisfy it.

### Shipped-cell disclosure at the new deck hash

Decision 0021 requires a fresh attribution when the deck hash changes.
[Decision 0021](0021-sdt-active-aux-2-shipped-cell-disclosure.md)

The December DRC report binds these six markers to the explicit-strap counter GDS with SHA-256
`2e5292225f4687ceca788279c3e4d202619e9072a1a8a169f7981b8d62c806e7` under the 0.10.0 deck in
decision item 2. [December DRC report](../../flow/smoke/records/2026-12-06/drc.json)

Running that deck on the bare `BUFx4_ASAP7_75t_R` from the pinned library
(`f970bd3c3292b79ae4d022a3ec80533534614066`) reports exactly two violations, both
`SDT.ACTIVE.AUX.2`. They are horizontal SDT edges at x = 42–66 nm and y = 108 and 162 nm
with no overlapping horizontal ACTIVE edge. The placed masters, including GDS variant
`BUFx4_ASAP7_75t_R$VAR1`, have identical SDT (88/0) and ACTIVE (11/0) polygons on those layers.

Applying the GDS instance transforms to the two bare-cell edges gives the six report boxes
below. Each box is a horizontal segment. Origins and box coordinates use the GDS database
unit of 0.25 nm. Local y values are ordered to match the corresponding box y values.

| DEF instance | GDS origin and transform | Report box x span | Report box y values | Cell-local y (nm) | Report source cell |
|---|---|---|---|---|---|
| `clkbuf_1_1__f_clk` | (5832, 15120), reflect across x-axis (FS) | 6000–6096 | 14472, 14688 | 162, 108 | `VIA_via5_6_216_288_1_1_58_322` |
| `clkbuf_0_clk` | (7344, 6480), reflect across x-axis (FS) | 7512–7608 | 5832, 6048 | 162, 108 | `BUFx4_ASAP7_75t_R` |
| `clkbuf_1_0__f_clk` | (10152, 4320), translation (N) | 10320–10416 | 4752, 4968 | 108, 162 | `VIA_via5_6_216_288_1_1_58_322` |

The source-cell field uses bounding-box containment. The four boxes attributed to a via
overlap its instance bounds. That via contains M5, V5 and M6 geometry only. The transformed
bare-cell edges account for all six markers. Decision 0021's disclosure therefore applies to
these six counted counter violations at the new deck hash. No waiver or marker suppression
was applied. The clean criterion remains zero violations, and core T1 item 3 remains unmet.

## Differences from decision 0012 and decision 0013, accounted for

- Decision 0012's deck hash, category count and build are superseded by the table above; its "not
  checked" list, its `klt signoff` pin and its "no other pin changes" statement stand.
- Decision 0013 item 1 still holds: `drc.json` records `provenance.deck.name: "asap7.drc"`,
  `released: false`, because the flow passes the deck by file; the pin is the hash.
- Decision 0013 item 3's LVS deck hash is unchanged, so "LVS clean" names the same deck.
- The smoke STA driver retires the 1000× unit warning and its active #4089 issue tag.
  Upstream closed #4089 on 2026-10-23. At both SS and TT the November 0.9.0 report
  already shows `consistent_with_aggregate: true` for setup and hold. The December
  report reproduces those slacks and both `fmax_mhz` values. This corrects the smoke
  annotation for behavior present at both pins. [Upstream #4089](https://github.com/2AMLogic/klayout-tools/issues/4089)
- New since both records: a `klt drc` report carries `environment.klayout_binary` and
  `environment.klayout_binary_sha256`, the build identity of the engine (klayout-tools #8141). The
  committed record keeps the digest and a tagged directory (decision item 6). The engine is not pinned
  by this repo: the record was produced by the standalone KLayout 0.30.12 this host provides, where the
  2026-11-21 record ran 0.30.13 and 0.10.0 was tested against 0.30.13; `provenance.klayout_version_mismatch`
  is `true` in both records.

## Not changed

Every other pin in `spec/core.md` and `spec/pdk-bringup.md` (ASAP7 upstream, cell library, PDK, core,
sv2v); every earlier record directory. The two waiver files under `layout/waivers/` that this PR
touches bind to the 0.9.0 deck hash of the core DRC record they waive and stay pending retirement
under #277. Their stated reason ("no released klt can produce a clean core GDS") is historical for the
tool fixes that shipped in 0.10.0, but the counter replay does not show the core clean: it measures
`V4.M4.EN.1` 28 → 0, `V4.M5.EN.2` 7 → 0 and `M1.S.5` 2 → 0, while `M1.S.4` stays at 1 (the same
bounding box as in November, one marker); `M1.S.2`, `M1.S.3` and `M3.S.2` are 0 in both counter
records. Each of those two waivers carries a status note saying so. No other waiver file is edited.

**The core's artifacts stay bound to 0.9.0 until they are re-run.** The accepted netlist
(`flow/core/records/2026-11-20/`), the committed layout (`flow/core/records/2026-11-22/`) and the first
core DRC record (`flow/core/records/2026-11-24/`) were produced with klt 0.9.0. At the new pin,
`flow/core/synth.sh --check` would compare a 0.10.0 synthesis against the November netlist.
That comparison has yet to run. The T1 item 1 synthesis flow owns netlist regeneration and
re-attestation if the netlist changes. Issue #277 takes the committed netlist as input and owns
the core re-route and DRC at 0.10.0. The November DRC verdict belongs to its original deck.
[Item 1 inventory](../../rtl/inventory.json) · [November layout and DRC replay instructions](../../layout/README.md)

**Rejected:** waiting for `klt drc --portable-paths` (#9008) before bumping — the repairs behind the
core's 2026-11-24 waivers (klayout-tools #6909, #7397, #7817) are released now, and the scrub is the
documented consumer remedy at this pin;
`lint-envelope --allow-prefix /usr/bin` — the release's own documentation names it only for a consumer
whose lint does not keep an empty allow-list, which this repo's does; switching to the preset — 12 more
markers under the same deck, 8 of them the off-grid `M5.AUX.1` strap edges the explicit recipe exists to
avoid.
