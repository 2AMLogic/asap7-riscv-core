# layout

The layout artifact of this block (T1 item 2). ASAP7 is a
predictive PDK: this is layout only, never fabricated, and no timing is
claimed here — STA is a separate flow, and DRC/LVS against the pinned deck
are recorded separately.

There are two layouts of the same netlist. The **current** one is the
January re-route at klt 0.10.0, kept in the artifact store (see
[the current layout](#the-current-layout-the-2027-01-01-re-route)). The file
in this directory is the November klt 0.9.0 layout, kept as the historical
reference:

- `cve2_top.gds` — routed GDS, top cell `cve2_rv32imc_wrapper` (the RV32IMC
  wrapper around the unmodified CVE2 core), placed and routed by
  `klt place-and-route` from the committed gate-level netlist
  (`flow/core/records/2026-11-20/netlist.v`, decision 0004 floorplan:
  60 % utilisation target, aspect 1.0, single block, no macro).
  sha256 `abaf794b569e5956e5f4340e1ffc5ae5e6395b087ef7cf91f83591d3cec407e1`.

## The current layout: the 2027-01-01 re-route

The re-route at the decision 0022 pin (issue #277) is one Spot run of
`flow/core/par.sh` in record mode at revision `6fe426b`: klt 0.10.0,
OpenROAD `26Q3-1510-g6cb3f2b704`, KLayout 0.30.14, seed 1, from the same
netlist. Its response reports `status: ok`, `stage_reached: route`,
`power.pdn: true` and `power.tapcell_master: TAPCELL_ASAP7_75t_R`.
**It has not been replayed**: no second run and no `--check` has regenerated
these bytes, so the item 2 envelope makes no regeneration claim. Predicted areas from that response: die 4763.62 µm², core
4465.56 µm², utilisation 69.96 %.
[Route record](../flow/core/records/2027-01-01/par.json) ·
[Recorded tool versions](../flow/core/records/2027-01-01/tool-versions.txt) ·
[Custody summary](../flow/core/records/2027-01-01/artifact-summary.json)

The GDS is 65,262,274 bytes, sha256
`ba06a504e9f0a27733cc9d3a32236e9d89cc1a8a056b79f1a70bbba60de2b6ee`, top cell
`cve2_rv32imc_wrapper`. It is over the 5 MB limit, so Git holds its
[manifest](../flow/core/records/2027-01-01/artifacts.json) and the broker's
[verify report](../flow/core/records/2027-01-01/artifact-verify.json), not
the bytes. A public copy is the `cve2_top.gds` asset of release
[`core-layout-2027-01-01`](https://github.com/2AMLogic/asap7-riscv-core/releases/tag/core-layout-2027-01-01).
From the repository root:

```sh
tag=core-layout-2027-01-01
record=flow/core/records/2027-01-01
url="https://github.com/2AMLogic/asap7-riscv-core/releases/download/$tag/cve2_top.gds"
dir="$(mktemp -d)"
curl -fsSL "$url" -o "$dir/cve2_top.gds"
sha="$(jq -er '.entries[] | select(.name == "layout/cve2_top.gds") | .sha256' "$record/artifacts.json")"
printf '%s  %s\n' "$sha" "$dir/cve2_top.gds" | sha256sum -c -
```

That download is a convenience copy. Only a broker-backed `klt artifact
verify` establishes custody, and the drivers fetch through the broker.

**DRC on this layout is not clean.** `flow/core/drc.sh` against the decision
0022 deck (`sha256:82a03bff…dddd9f`, 272 categories, standalone KLayout
0.30.12) reports **`status: violations`, 13,819 markers in 8 rule ids**.
[Marker analysis](../flow/core/analysis/2027-01-01-drc.md) ·
[Report summary and manifest](../flow/core/records/2027-01-01-drc/artifact-summary.json)

- **Gone since November**: `V4.M4.EN.1` 14,384, `V4.M5.EN.2` 232, `M3.S.2`
  870 and `M4.W.3` 8, all now 0.
- **7,075 `SDT.ACTIVE.AUX.2` markers** are the pinned cell library's shipped
  geometry, all inside `BUFx2`/`BUFx4`/`BUFx4f`/`OAI22xp33` instances:
  **disclosed, not waived**, by
  [decision 0025](../spec/decisions/0025-sdt-active-aux-2-disclosure-on-the-re-routed-core.md).
- **4,079 `V1.M1.EN.1` and 2,645 M1 tip markers** (`M1.S.2`–`M1.S.5`) sit at
  router V1 landings on library pins, and **20 `M4.AUX.1/2` markers** at
  three stacked V3/V4 landings. **None is waived.** The three November
  waivers are superseded and cover nothing in this report.

Deck coverage, quoted from the report's `coverage` block:
`layers_in_stream_without_rules: []`, `rules_skipped: []`, `deck_scope: []`,
`unchecked_rules: []`, plus 62 `unmodeled_rules` and 5
`isolation_only_rules`. PAD and the opt-in `FIN.GRID` / `GATE.GRID` checks
are also not checked. **T1 item 3 stays `unmet`**; the manifest cites this
report (`manifests/asap7-riscv-core.signoff.json`). No LVS or STA has been
run on this layout. The committed LVS and STA records describe the November
layout and its export.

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
  that core report and are superseded by the re-routed core's record
  ([the current layout](#the-current-layout-the-2027-01-01-re-route)).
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
not hidden behind the counts). The manifest cited this report until the
re-routed core's record replaced it.

## Run the core flow at the 0.10.18 pin

`flow/core/par.sh "$ASAP7_DIR"` routes the committed netlist with klt 0.10.18
and writes a new GDS and dated P&R record. Its `--check` and
`--check --export` modes use that same release. Replaying an earlier route
requires its original tool and inputs. The 2027-01-01 re-route used 0.10.0, so
replay it from revision `bc995f3`, which holds both its record and that pin.

Keep the November GDS in Git and store the new layout as described below.
Commit its dated route and custody files before running `flow/core/drc.sh`
with a fresh `RECORD_DATE`. The driver checks the
[decision 0026 deck](../spec/decisions/0026-pin-klt-0-10-18-and-asap7-drc-deck.md)
(`sha256:8f7edc4d…b6095d`, 272 categories). The
[January 2 replay](../flow/smoke/analysis/2027-01-02-klt-0-10-18-replay.md)
covers only the counter.

## Store a new core output

The per-file limit is **5 MB as produced**. Keep larger outputs out of Git,
including compressed copies, split files and LFS pointers. The November
GDS and DRC report retain their original paths and bytes. Each new P&R or
DRC run owns a fresh directory under `flow/core/records/`. Keep earlier
directories and manifests intact.

Run these steps from the repository root on a broker-connected host with
`KLT_ARTIFACT_BROKER` set. Use a disposable checkout for generation because
record mode writes the GDS at the historical path. Save the new bytes outside
the tree for publication and leave the original Git layout in the PR.

1. Set `record=flow/core/records/<new-label>` to the run's dated directory and
   `revision` to the full Git commit the worker ran. For P&R, use
   `name=layout/cve2_top.gds` and `media=application/octet-stream`. For a
   stored DRC report, use its own directory, `name="$record/drc.json"` and
   `media=application/json`. Set `output` to the actual file, which may be
   outside this checkout.
2. Store the original bytes. Use the relative manifest path exactly as below
   so the broker result identifies the committed file.

   ```bash
   set -euo pipefail
   client=(uvx --quiet --from klayout-tools==0.10.18 klt artifact)
   manifest="$record/artifacts.json"
   test ! -e "$manifest"
   "${client[@]}" put "$output" --repo 2AMLogic/asap7-riscv-core \
     --commit "$revision" --name "$name" --media-type "$media" --manifest "$manifest"
   "${client[@]}" verify "$manifest" --format json > "$record/artifact-verify.json"
   jq -e --slurpfile m "$manifest" '
     .status == "ok" and (has("mode") | not) and
     .entries == [$m[0].entries[0] | {name, sha256, size, status:"ok"}]
   ' "$record/artifact-verify.json"
   ```

3. Write `artifact-summary.json` beside the manifest. Use the following
   shape, replacing the placeholders with the recorded pins, actual command
   and results including any failures. `revision` and `sha256` must match
   the entry's `producer.commit` and `sha256`.

   ```json
   {
     "revision": "<40 hex characters>",
     "sha256": "<64 lowercase hex characters>",
     "tools": {"klt": "0.10.18", "OpenROAD": "<build>", "KLayout": "<version>"},
     "pdk": {"asap7": "<commit>", "asap7sc7p5t_28": "<commit>", "asap7_pdk_r1p7": "<commit>"},
     "command": "RECORD_DATE=<label> flow/core/par.sh <asap7-checkout>",
     "checks": "<route status, power grid, tapcell and reproduction result>"
   }
   ```

4. Commit these three JSON files and `tool-versions.txt` together. Include
   `par.json` for the layout. Its `core_flow.gds` names the logical GDS path
   and the same digest. For DRC, record the deck pin and actual marker counts
   in the summary. Keep the full report in the store when over the limit.
   Only broker-backed `verify` establishes custody. Local verification,
   regenerated files and public downloads cannot substitute for it.

### Replay a stored layout

The drivers select the newest committed `par.json` at one captured revision.
They check every directory containing a companion file for the complete
set of three. A GDS entry requires a matching `par.json` in that directory,
even if an older route and layout still match in Git. A stored DRC report
has its own directory without a route. For a route with no companions, the
Git layout must match the route pin when present.

- `flow/core/par.sh "$ASAP7_DIR" --check` validates the input netlist, then
  checks regenerated bytes against Git or their SHA-256 against the stored
  entry. No broker is needed. Add `--export <new-dir>` to publish the routed
  bundle only after a match.
- `flow/core/drc.sh` and `flow/core/lvs.sh "$ASAP7_DIR" <new-dir>` run live
  `klt artifact verify` and `klt artifact get` into scratch for a stored
  layout. Size, digest and route pins must agree before the deck runs. LVS
  also checks the export's layout, input netlist and routed netlist pins.
  Core ERC (#31) should use the same `capture_committed_gds` helper. The
  [counter ERC exercise](../flow/erc/README.md) uses its own smoke layout.
- Follow the [signoff procedure](../manifests/README.md#regenerate-the-record)
  to grade the new layout and its DRC report together.

### Public download and publication

The first PR storing a new layout must also publish the GDS as a GitHub
release asset. Use a versioned tag, upload the original file as
`cve2_top.gds`, then verify a fresh public download. Readers can run the
same check from a checkout containing that release's manifest. Set `tag`
to the published release tag and `record` to its P&R record directory.

```bash
set -euo pipefail
url="https://github.com/2AMLogic/asap7-riscv-core/releases/download/$tag/cve2_top.gds"
dir="$(mktemp -d)"
curl -fsSL "$url" -o "$dir/cve2_top.gds"
sha="$(jq -er '.entries[] | select(.name == "layout/cve2_top.gds") | .sha256' "$record/artifacts.json")"
printf '%s  %s\n' "$sha" "$dir/cve2_top.gds" | sha256sum -c -
```

For a gzip asset, download the `.gz` URL and decompress it before checking
the uncompressed digest. Publish that digest in the release notes, link the
top-level README's GDS directly to the asset and switch any layout previews
to the verified download in the same change. Re-attest item 10 after the
README edit. The November layout needs no new release. The 2027-01-01
re-route was published this way as release `core-layout-2027-01-01`.
