# layout

The committed layout artifact of this block (T1 item 2). ASAP7 is a
predictive PDK: this is layout only, never fabricated, and no timing is
claimed here — STA is a separate flow, and DRC/LVS against the pinned deck
are recorded separately.

- `cve2_top.gds` — routed GDS, top cell `cve2_rv32imc_wrapper` (the RV32IMC
  wrapper around the unmodified CVE2 core), placed and routed by
  `klt place-and-route` from the committed gate-level netlist
  (`flow/core/records/2026-11-20/netlist.v`, decision 0004 floorplan:
  60 % utilisation target, aspect 1.0, single block, no macro).
  sha256 `abaf794b569e5956e5f4340e1ffc5ae5e6395b087ef7cf91f83591d3cec407e1`.

## Reproduce the November core layout

Run the following from the repository root. Revision `1f1d006` contains the
November GDS, its input netlist, the P&R and DRC records, and the
0.9.0 flow pin. Set `ASAP7_DIR` to the absolute path of the pinned ASAP7 checkout
with both submodules initialised. Put OpenROAD `26Q3-1510-g6cb3f2b704` on
`PATH` and provide `uvx` with network access. The route used the KLayout
0.30.13 Python package for the GDS merge. [ASAP7 checkout pins](../spec/pdk-bringup.md)
· [Recorded tool versions](../flow/core/records/2026-11-22/tool-versions.txt)

```sh
git worktree add --detach ../asap7-core-november 1f1d006d912ec2df39c979a6a0ee5385c6b77a3f
KLT_CMD='uvx --quiet --from klayout-tools==0.9.0 --with klayout==0.30.13 klt' \
  ../asap7-core-november/flow/core/par.sh "$ASAP7_DIR" --check
```

To export the November layout, append `--export /path/to/new-bundle` to that
same check command. It publishes the routed
`cve2_rv32imc_wrapper.def` and the matching routed Verilog — plus the ODB when
the pinned run produced one, and a `manifest.json` naming the top cell, the
input revision, the input netlist's path and sha256, the compared GDS's
sha256 and every exported artifact's filename and sha256 — as one directory,
staged beside the destination and made visible in a single rename only after the
byte-compare has passed. That bundle is what a Spot worker copies as a unit
(#284); the manifest's GDS digest lets it verify the bundle against the
committed `layout/cve2_top.gds` before accepting it. Export requires Linux
`renameat2(RENAME_NOREPLACE)` support on the destination filesystem. The driver
refuses an existing destination before routing (exit 2). If another publisher
claims the path during routing or staging, the losing run exits 1 and the
winner's bundle stays intact. A checksum failure leaves the path free for retry.

Two independent full runs (2026-11-22, pinned `klt` 0.9.0, OpenROAD
`26Q3-1510-g6cb3f2b704`, seed 1) produced byte-identical GDS streams at the
sha256 above. The run's response and its tool/input pins are committed beside
this file's generator: `flow/core/records/2026-11-22/par.json` (`status: ok`,
`stage_reached: route`, `power.pdn: true`,
`power.tapcell_master: TAPCELL_ASAP7_75t_R`) and
`flow/core/records/2026-11-22/tool-versions.txt`. Predicted areas from that
response: die 4763.62 µm², core 4465.56 µm², utilisation 63.49 %.

## Fetch the published November export

One export of the November layout is stored as a
[release asset](https://github.com/2AMLogic/asap7-riscv-core/releases/tag/route-export-b11e56a)
(Spot job `rs-20261229T045941Z-b11e56ad-s00`, revision `b11e56a`; no ODB was
produced). Its URL, digests, tool versions and PDK pins are in
[`route-export.json`](../flow/core/records/2026-12-29/route-export.json).
From the repository root:

```sh
url=https://github.com/2AMLogic/asap7-riscv-core/releases/download/route-export-b11e56a
dir="$(mktemp -d)"
curl -fsSL -o "$dir/bundle.tar.gz" "$url/cve2-routed-export-b11e56a.tar.gz"
echo "614ecd67d6b84643429de9e36ba5037c00efa7226485429e3399f973596b8c3f  $dir/bundle.tar.gz" | sha256sum -c &&
  tar -xzf "$dir/bundle.tar.gz" -C "$dir" &&
  (cd "$dir/cve2-routed-export-b11e56a" && sha256sum -c SHA256SUMS)
```

## Reproduce the November DRC report

The November 24 run checked the committed GDS with the klt 0.9.0 deck from
decision 0012 (`sha256:14f146f0…e0f12d13`, 267 categories). It reported
**`status: violations`, 20,540 markers in 11 rule ids**. The November
analysis attributes every marker. [DRC report](../flow/core/records/2026-11-24/drc.json)
· [Marker analysis](../flow/core/analysis/2026-11-24-drc.md)

From the same repository root, run the driver in the November worktree with
standalone `klayout` on `PATH`. The report records version 0.30.14 of the
KLayout Python package. The standalone binary version is unknown. The driver
writes a fresh dated record in that worktree and queries `yosys -V` for
`tool-versions.txt`.

```sh
printf '%s\n' 'klayout==0.30.14' > ../asap7-core-november/drc-constraints.txt
UV_CONSTRAINT="$PWD/../asap7-core-november/drc-constraints.txt" ../asap7-core-november/flow/core/drc.sh
```

- **15,486 PDN-stack and router-fill markers** (`V4.M4.EN.1` 14,384,
  `V4.M5.EN.2` 232, `M3.S.2` 870; every `V4.*` bbox exactly 216 nm × 24 nm)
  and **2,741 router via-pad tips** (`M1.S.2`–`M1.S.5`) are router/PDN
  emissions of the 0.9.0 build. The power-stack and via-pad repairs shipped
  in 0.10.0 (klayout-tools #7084 and #7397). The November waivers apply to
  that core report. Issue #277 tracks their reassessment on the re-routed core.
  [November waivers](waivers/)
- **20 router-emitted M4 markers off the deck's track grid**
  (`M4.AUX.1/2`, `M4.W.3`) are waived in the November report. The M4
  repair for klayout-tools #7817 shipped in 0.10.0.
- **2,293 `SDT.ACTIVE.AUX.2` markers** are the pinned cell library's own
  shipped geometry (all inside `BUFx4`/`BUFx2`/`OAI22xp33` instances,
  0 outside): **disclosed, not waived**, by
  [decision 0021](../spec/decisions/0021-sdt-active-aux-2-shipped-cell-disclosure.md)
  per the klayout-tools #4530 ruling.

Deck coverage, quoted verbatim from the record's `coverage` block:
`layers_in_stream_without_rules: []`, `rules_skipped: []`,
`deck_scope: []`, `unchecked_rules: []`, plus 67 `unmodeled_rules` listed
in the record (the known decision-0005 unchecked classes — track/net/
corner/grid predicates, FEOL/MOL increments, PAD — are stated by the claim,
not hidden behind the counts). **T1 item 3 stays `unmet`** until a clean
report exists; the manifest cites this report so the verdict is graded
against committed evidence (`manifests/asap7-riscv-core.signoff.json`).

## Run the core flow at the 0.10.0 pin

In the current checkout, `flow/core/par.sh "$ASAP7_DIR"` routes the committed
netlist with klt 0.10.0 and writes a new GDS and dated P&R record. Its
`--check` and `--check --export` modes use that same release.
For the #277 re-route, commit the new GDS and P&R record together before
running `flow/core/drc.sh`. DRC reads the GDS at `HEAD` and verifies its
hash against the committed P&R record. Use a fresh `RECORD_DATE` for DRC
if the P&R record already occupies today's directory. The 0.10.0 driver
checks the decision 0022 deck (`sha256:82a03bff…dddd9f`, 272 categories).
The December replay at that pin covers the counter. [Decision 0022](../spec/decisions/0022-pin-klt-0-10-0-and-ratify-asap7-drc-deck.md)
