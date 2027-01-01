# Work Log

Chronological record of merged PRs and closed issues, maintained by the Guide
triage role. Newest first.

## Archives

- [2026-11](work_log/WORK_LOG_2026-11.md)
- [2026-10](work_log/WORK_LOG_2026-10.md)

## Entries

### 2026-12-31

- **PR #480**: Module equivalence with a stated register map: blockers identified (#478)
- **Issue #478** (closed): Settle the three inconclusive module equivalence checks with a stated register map (klt equiv, klayout-tools#12169)

### 2026-12-30

- **PR #476**: Stage only the PDK files that post-route STA reads
- **PR #474**: fix(flow): load the historical Liberty merger only for replay
- **PR #475**: fix(verification): publish the arch-test and Sail pins setup prepared from
- **PR #472**: Predicted post-route STA of the routed core at SS/TT/FF; setup fails, item 5 stays unmet (#32)
- **PR #470**: fix: equiv.sh --raw-liberty never reports a pass
- **PR #466**: verify(core): module-by-module RTL-to-netlist equivalence (3 proven, 3 inconclusive)
- **Issue #473** (closed): Stage only the PDK files that post-route STA reads
- **Issue #462** (closed): Drop the historical Liberty merger dependency from named-netlist timing
- **Issue #453** (closed): Publish the arch-test and Sail pins already used by verification setup
- **Issue #469** (closed): equiv.sh --raw-liberty can report a pass although documented as never passing
- **Issue #461** (closed): Prove the accepted core netlist matches its RTL, module by module

### 2026-12-29

- **PR #465**: docs: record the published routed export of the committed core layout
- **PR #464**: Measure the router's via-in-pin setting on the smoke counter
- **PR #463**: chore(loom): resync installed Loom to v0.20.203
- **PR #459**: Compare adder structures and flattened mapping at predicted pre-route timing (#458)
- **PR #456**: Compare load-driven and unconstrained ABC mapping before the next route (#454)
- **PR #455**: chore(loom): resync installed Loom to v0.20.200
- **PR #452**: feat(flow): predicted pre-route timing of the core with the corrected Liberty merge
- **PR #451**: chore(loom): resync installed Loom to v0.20.199
- **Issue #284** (closed): Run the pinned core route on Spot and publish the verified STA inputs
- **Issue #460** (closed): Try the router's via-in-pin setting on the smoke counter before the next core route
- **Issue #458** (closed): Try faster adder structures in core synthesis and compare predicted timing
- **Issue #454** (closed): Re-synthesize the core with driving-cell and load constraints and compare pre-route timing before the long route
- **Issue #450** (closed): Place the core again with the corrected timing library and report predicted timing before the long route

### 2026-12-28

- **PR #448**: chore(loom): resync installed Loom to v0.20.196

### 2026-12-27

- **PR #445**: chore(loom): resync installed Loom to v0.20.192
- **Issue #443** (closed): Reuse the validated OpenROAD version reader in the core P&R record writer
- **PR #444**: fix(flow): read the core P&R record's OpenROAD version through the shared reader

### 2026-12-26

- **PR #441**: chore(loom): resync installed Loom to v0.20.187
- **PR #413**: perf(flow): hash only merged Liberty files for smoke records
- **PR #439**: chore(loom): resync installed Loom to v0.20.186
- **Issue #256** (closed): Remove discarded per-file Liberty hashes from smoke record generation

### 2026-12-25

- **PR #243**: fix(flow): union Liberty header template groups across merged inputs
- **PR #438**: chore(loom): resync installed Loom to v0.20.184
- **Issue #241** (closed): flow/merge_lib.py drops appended groups' table templates: merged Liberty loses SEQ delay tables, sta reports incomplete constraints

### 2026-12-24

- **PR #435**: Bump Repo Skills 0.29.20 -> 0.29.29
- **PR #436**: chore(loom): resync installed Loom to v0.20.176

### 2026-12-22

- **PR #433**: chore(loom): resync installed Loom to v0.20.165
- **PR #432**: chore(loom): resync installed Loom to v0.20.164

### 2026-12-21

- **PR #430**: feat(verification): skip the ASAP7 cell models on RTL cold starts
- **Issue #200** (closed): Fetch ASAP7 cell models only when preparing gate-level tests
- **Issue #122** (closed): Commit the latch-mapped core netlist and re-attest T1 item 1 for layout #28

### 2026-12-19

- **PR #427**: refactor: share one par.json pin reader across the core drivers
- **PR #426**: docs(spec): record ratification of the klt 0.9.0 pin and deck follow-ups
- **PR #424**: refactor(flow): share the physical overlay staging between drivers
- **Issue #425** (closed): Share the committed routing pin decoder across replay and signoff
- **Issue #174** (closed): Decisions 0012 (klt 0.9.0 pin) and 0013 still read "proposed" while spec/core.md already carries their pins
- **Issue #301** (closed): Stage the physical ASAP7 overlay once for both routing drivers

### 2026-12-17

- **PR #422**: Bump Repo Skills 0.26.1 -> 0.29.20

### 2026-12-16

- **PR #421**: chore(loom): resync installed Loom to v0.20.144
- **PR #419**: chore(loom): resync installed Loom to v0.20.136

### 2026-12-13

- **PR #418**: chore(loom): resync installed Loom to v0.20.125

### 2026-12-10

- **PR #405**: feat(flow): pin klt 0.10.0 and replay the counter smoke flow
- **Issue #246** (closed): Bump the klt flow pin to 0.10.0 and re-verify the counter smoke flow

### 2026-12-08

- **PR #416**: chore(loom): resync installed Loom to v0.20.112
- **PR #415**: chore(loom): resync installed Loom to v0.20.108

### 2026-12-07

- **PR #414**: chore(loom): resync installed Loom to v0.20.103
- **PR #412**: refactor(flow): share the committed record lookup across core drivers
- **Issue #411** (closed): Share committed core record selection across P&R, DRC and LVS
- **PR #410**: refactor(flow): assemble each smoke record in one Python process
- **PR #408**: chore(loom): resync installed Loom to v0.20.101
- **Issue #407** (closed): Assemble smoke step metadata in one Python process

### 2026-12-06

- **PR #403**: feat(flow/erc): replay the counter supply ERC on released klt 0.10.0
- **Issue #226** (closed): Write the klt erc supply spec for VDD/VSS and exercise it on the routed counter before the core

### 2026-12-05

- **PR #401**: chore(loom): resync installed Loom to v0.20.92

### 2026-12-04

- **PR #399**: chore(loom): resync installed Loom to v0.20.87
- **PR #395**: chore(loom): resync installed Loom to v0.20.84

### 2026-12-03

- **PR #391**: chore(loom): resync installed Loom to v0.20.78

### 2026-12-02

- **PR #387**: refactor(test): share expect_run/dir_entries and bind run_par
- **Issue #385** (closed): Share expect_run and dir_entries in core_test_lib.sh and fold par_test.sh invocation boilerplate
- **PR #382**: test: verify the gate DUT against both archived run records
- **Issue #298** (closed): Item 9 inventory says item 1 covers the committed netlist, but the harness DUT (2026-11-14) is not the netlist item 1 attests (2026-11-20)
- **PR #386**: fix(flow): encode core and smoke LVS requests as JSON
- **Issue #384** (closed): Encode quoted checkout paths in LVS request JSON
- **PR #383**: fix(flow): pass record redaction roots as direct arguments
- **Issue #265** (closed): Remove the scratch file that misencodes record redaction paths
- **PR #378**: refactor(verification): share the venv setup between harness launchers
- **Issue #376** (closed): Share the verification virtual environment setup between run.sh and lockstep.sh
- **PR #381**: refactor: share test_summary and fold shell self-test boilerplate
- **Issue #377** (closed): Share test_summary in test_result.sh and consolidate assertion boilerplate in flow/lib_test.sh and flow/core/fetch_test.sh
- **PR #375**: refactor(flow): share par.sh's date gate, drop lvs.sh's JSON unpack
- **Issue #373** (closed): Use record_date_gate in flow/core/par.sh and drop redundant Python JSON unpack calls in flow/core/lvs.sh
- **PR #370**: refactor: extract shared core self-test helpers into core_test_lib.sh
- **Issue #365** (closed): Share duplicated fixture setup, refusal, and JSON helpers across par_test.sh, drc_test.sh, and lvs_test.sh
- **PR #369**: refactor(flow): share SIMPLE FF record writer between driver and test
- **Issue #367** (closed): Exercise the production SIMPLE FF provenance writer in the offline test
- **PR #363**: refactor: share self-test result helpers, fold lockstep replay loops
- **Issue #362** (closed): Share Python self-test result helpers and fold replay boilerplate in test_lockstep_compare.py
- **PR #361**: refactor(flow): share ok_if, fold refusal boilerplate in shell self-tests
- **Issue #359** (closed): Share ok_if in test_result.sh and consolidate refusal boilerplate in drc_test.sh and lvs_test.sh
- **PR #358**: refactor(flow): fold par_test.sh rejection blocks into three helpers
- **Issue #357** (closed): Consolidate repeated rejection and path-check boilerplate in flow/core/par_test.sh
- **PR #356**: refactor(flow): share GDS capture, date gate, publish across drc/lvs
- **Issue #355** (closed): Share committed-GDS capture, date preflight, and record publication across drc.sh and lvs.sh

### 2026-12-01

- **Issue #352** (closed): Guide docs tick hand-rendered the WORK_PLAN plan body instead of running the renderer, so the PR carries no render-hash

### 2026-11-30

- **PR #348**: refactor(test): share ok/no/eq result helpers across 10 self-tests
- **Issue #345** (closed): Share the ok/no/eq test-result helpers across 10 self-test scripts
- **PR #347**: refactor(lvs): use record_publish_begin/record_rollback in lvs.sh
- **Issue #342** (closed): Adopt record_publish_begin / record_rollback in flow/core/lvs.sh
- **PR #343**: refactor(flow): share record rollback and publication fault-injection tests
- **Issue #337** (closed): Consolidate duplicated record-publication rollback and fault-injection tests across par and drc
- **PR #340**: refactor(test): consolidate the shell self-test runners and drop dead test helpers
- **Issue #339** (closed): Consolidate duplicated shell self-test runners and remove dead test helpers
- **PR #338**: refactor(verification): drop dead lockstep-lane state, unused bindings and duplicate checks
- **Issue #336** (closed): Remove dead observation tracking, unused bindings, and duplicate checks in the lockstep lane
- **PR #335**: test(flow): assert the asap7 pin values reach tool-versions.txt
- **Issue #334** (closed): drc_test.sh declares fixture asap7/asap7sc7p5t_28 pins but never asserts they reach the published record
- **PR #333**: refactor(flow): drop the unused PIN_PDK read from drc.sh and the 3-repo git fixture from drc_test.sh
- **Issue #332** (closed): Remove unused PIN_PDK read from flow/core/drc.sh and unused ASAP7 git fixture from drc_test.sh
- **PR #322**: feat(flow): add the core LVS step against the routed netlist, with the blockers to a match attributed
- **Issue #321** (closed): Ruling: how T1 item 4 (LVS clean) can be met while the core places 11 ASAP7 masters that klt lvs lists as unsupported (follows #30)
- **PR #315**: docs: point the CLAUDE.md Loom link at 2AMLogic/loom
- **Issue #313** (closed): CLAUDE.md still points Loom at rjwalters/loom after the resync source moved to 2AMLogic/loom
- **PR #312**: chore: resync installed Loom surfaces

### 2026-11-29

- **PR #331**: test: pin a compressed add row in disasm's mixed-width fixture
- **Issue #329** (closed): Pin the compressed add row (4-hex encoding) in disasm's regression fixture
- **PR #328**: fix: bound disasm's encoding field so the add mnemonic survives
- **Issue #327** (closed): Preserve the add mnemonic in lockstep disassembly and mismatch messages
- **PR #326**: refactor(verification): share the ELF toolchain helpers via spike_trace
- **Issue #325** (closed): Consolidate duplicated ELF toolchain and paths helpers across spike_trace, lockstep, and test_spike_trace

### 2026-11-28

- **PR #324**: refactor(verification): lockstep-prog runs from its run directory
- **Issue #323** (closed): Run the lockstep longer program from its run directory
- **PR #318**: docs: point the AGENTS.md Loom link at 2AMLogic/loom
- **Issue #314** (closed): AGENTS.md still points Loom at rjwalters/loom (same drift as CLAUDE.md, fixed in #313)
- **Issue #319** (closed): Loom config resolver passes an oversized defaults.json to jq as one argument, aborting create-pr.sh (exit 126) on fleet workers
- **Issue #317** (closed): WORK_PLAN snapshot omits #313 from Proposed while identically-labelled #241 is listed; Curated count reads 8 where the section rule yields 9

### 2026-11-26

- **PR #310**: fix(flow): read the DRC input GDS from the captured commit
- **Issue #309** (closed): Use the captured commit for both DRC layout reads
- **PR #308**: test: verify the klt DRC invocation in the fixture
- **Issue #307** (closed): Check DRC arguments in the fixture and remove source greps
- **PR #304**: fix(verification): enforce the testbench RAM limit on both hex writers
- **Issue #300** (closed): Share the testbench hex writer and enforce the RAM limit in lockstep
- **PR #305**: perf(verification): prepare lockstep references once per invocation
- **Issue #302** (closed): Generate the longer program’s Spike trace once per lockstep invocation
- **PR #299**: perf(verification): build one arch test for the negative controls
- **Issue #297** (closed): Build only the first eligible arch test for the signature negative control
- **PR #295**: refactor(flow): fold repeated par_test.sh assertions into one helper
- **Issue #293** (closed): Consolidate repeated command assertions in the place-and-route self-test
- **PR #294**: docs: replace the item 9 sweep-worktree ban with a worker check
- **Issue #290** (closed): CLAUDE.md: the item 9 re-attest can run on a sweep worker that carries the pinned tools
- **PR #291**: refactor(flow): write both place-and-route requests from one template
- **Issue #289** (closed): Share the ASAP7 place-and-route request between counter and core
- **PR #287**: fix: link dated records into place only once their copy is complete
- **Issue #286** (closed): Share dated record publication so partial writes can be retried
- **PR #285**: feat: export the routed DEF and netlist via par.sh --check --export
- **Issue #283** (closed): Export the routed core DEF and matching netlist from flow/core/par.sh

### 2026-11-24

- **PR #278**: feat(flow/core): record the first core DRC run on the routed GDS, waive router/PDN markers and disclose the SDT shipped-cell deviation
- **PR #275**: docs: drop the hand-typed _Generated: stamp from WORK_PLAN.md
- **Issue #274** (closed): WORK_PLAN.md's _Generated: stamp is hand-typed, not captured: #272's value postdates its own commit by 14 minutes
- **PR #273**: fix: refuse par.sh --check when the selected netlist differs from the par.json input pin
- **Issue #266** (closed): par.sh --check routes the newest netlist at HEAD, not the one item 2's evidence pins
- **PR #238**: feat(flow): add core place-and-route flow and routed cve2_top GDS
- **Issue #28** (closed): T1 item 2 (layout): committed P&R flow and routed cve2_top GDS on ASAP7

### 2026-11-23

- **PR #270**: refactor: import scrub from fv in lockstep instead of duplicating it
- **Issue #269** (closed): Consolidate duplicated scrub/sha256 helpers in verification/core
- **PR #263**: feat(flow/erc): re-run the supply probe on the grid-fixed counter GDS
- **PR #261**: fix: ignore .loom/account-ranking.codex in the Loom-managed block
- **PR #255**: feat: probe the unreleased native-substrate ERC fix on the counter
- **Issue #258** (closed): .gitignore does not cover .loom/account-ranking.codex, so every host reads as a contaminated main checkout
- **PR #257**: docs: qualify bare klayout-tools issue refs in flow/erc/README.md
- **Issue #253** (closed): flow/erc/README.md: bare #NNNN upstream refs render as links to nonexistent local issues
- **PR #237**: feat: probe counter supply ERC on released klt 0.9.2

- **Issue #111** (closed): Remove the vendored design-evidence-tiers.md: 1053 lines identical to the pinned klt's shipped copy, unchecked
- **PR #251**: docs: drop the vendored design-evidence-tiers.md and its tiers-doc override
- **Issue #250** (closed): flow/merge_lib.py keeps only the first header, so the SEQ group's delay_template_7x7 is undefined and OpenSTA discards every sequential cell's CLK-to-Q model
- **Issue #245** (closed): Smoke-record residuals: two cited klayout-tools issues closed after PR #234 was authored; re-check the gaps and refresh the status text
- **PR #247**: docs: recheck the closed #4508/#7001 upstream dispositions against the pinned 0.9.0 smoke results
- **PR #234**: fix(flow): put the smoke flow's tracks, PDN straps and LVS compare on the deck's grid
- **Issue #225** (closed): Smoke flow: apply the classified flow-setting fixes (track offsets, on-grid PDN, LVS flatten recipe) and commit a new counter record
- **Issue #230** (closed): Run the offline lockstep comparator self-test in harness CI
- **PR #233**: ci: run the offline lockstep comparator self-test in the harness job

### 2026-11-22

- **PR #236**: feat: add klt erc VDD/VSS supply spec with counter evidence run

### 2026-11-21

- **Issue #223** (closed): Lockstep comparator: store-side checks skip multi-store records and never cross-check mem_wmask width
- **PR #229**: fix: pin the lockstep store mask to the decoded width and reject multi-store records

### 2026-11-20

- **Issue #222** (closed): Item 9 re-attest guidance still names Verilator as a host prerequisite
- **PR #228**: docs: drop Verilator from item 9 re-attest host prerequisites
- **Issue #219** (closed): Require Verilator only for smoke lint in verification/run.sh
- **PR #221**: fix(verification): require Verilator only for the smoke lint path
- **Issue #204** (closed): Lockstep check against Spike: compare every retired instruction in cocotb
- **PR #218**: feat(verification): compare every CVE2 retirement with Spike in cocotb
- **Issue #206** (closed): Compare CVE2 RVFI retirements with Spike in the cocotb core suite
- **PR #215**: fix(verification): pin fv.sh's negative control to the injected mismatch
- **Issue #213** (closed): fv.sh's negative control accepts any genuine test failure, not the injected mismatch
- **PR #212**: fix(verification): require JUnit evidence for negative-control exits
- **Issue #208** (closed): Remove duplicate negative-control checks that accept runner startup failures
- **PR #210**: feat(verification): generate a pinned Spike retirement trace for the core test ELFs
- **Issue #205** (closed): Generate a pinned Spike retirement trace for the CVE2 test ELFs
- **PR #203**: fix(flow): compare parsed SIMPLE FF and TT cell dictionaries directly
- **Issue #202** (closed): Compare parsed SIMPLE FF and TT timing tables directly
- **PR #201**: fix(flow): allocate every self-test fixture under a parent-owned scratch root
- **Issue #199** (closed): Remove ineffective fixture tracking from the sv2v and flow library self-tests
- **PR #190**: docs: propose attestation-retention decision and align item 10 recipe
- **Issue #89** (closed): Record when an attestation envelope may be regenerated in place
- **PR #197**: feat(flow): publish the latch-mapped 2026-11-20 core netlist and re-attest item 1

### 2026-11-19

- **PR #192**: docs: correct shared-archtest 0012 citation claim in spec/README.md
- **Issue #191** (closed): Correct the shared-archtest 0012 citation guidance in spec/README.md

### 2026-11-18

- **PR #187**: ci: add merge_group triggers to harness and signoff workflows
- **Issue #186** (closed): Merge queue: add the merge_group trigger to the required-check workflow(s)

### 2026-11-17

- **PR #128**: fix(signoff): label non-path attestation check rows by check kind in the drift map
- **Issue #117** (closed): Attestation-gate drift messages print "command " with an empty name for the non-path check rows
- **PR #182**: chore(loom): resync installed Loom to v0.19.1306
- **PR #179**: chore(evidence): item 9 attests subprocess-reached harness inputs
- **Issue #178** (closed): attest/item9.json's closure walk is source/import-only: four subprocess-reached repo inputs are still unattested
- **PR #154**: feat(attest): item 9 attests the harness's sourced inputs; decision 0015
- **Issue #145** (closed): item 9's attestation inventory omits five inputs its attested harness cannot run without

### 2026-11-16

- **PR #167**: chore(loom): resync installed Loom to v0.19.1302
- **PR #173**: docs: drop hand-kept queue sections from ROADMAP.md, point at WORK_PLAN.md and #6
- **Issue #165** (closed): Retire the hand-kept queue state in ROADMAP.md: it restates WORK_PLAN.md and is already stale
- **Issue #148** (closed): A signoff verdict is only valid for the merge ref it ran against: a stale green check turned main red for seven runs
- **PR #169**: docs: cite run.sh constructs, not line ranges, in smoke analysis notes
- **Issue #160** (closed): flow/smoke/analysis line citations into run.sh are stale: 3 of 4 in the LVS analysis point at the wrong code
- **PR #166**: config: record branchProtection block mirroring live required-checks ruleset
- **PR #147**: flow: guard core records for host-path leaks, redact ff_simple_check through record_lib.py
- **Issue #106** (closed): Core records are never checked for host-path leaks, and flow/core/ff_simple_check.sh redacts nothing at all
- **PR #137**: refactor(verification): one source of truth for the ASAP7 cell-group set
- **Issue #100** (closed): One source of truth for the ASAP7 cell-group set: it is restated in setup.sh and archtest_common.py
- **PR #127**: refactor(flow): one record-state predicate, one deck-hash gate
- **Issue #115** (closed): Three duplicated record-state reads in the smoke flow, and two unreachable-false guards
- **Issue #141** (closed): CLAUDE.md documents the re-attest obligation for item 10 only; item 9's attested testbench paths get no warning
- **PR #161**: docs: cover item 9 re-attest obligation and manifest inventory-hash binding
- **Issue #163** (closed): rtl/README.md cites archtest_common.py's CELL_GROUPS, a constant #137 deletes
- **PR #164**: docs: point rtl README's cell-group set reference at tool-versions.txt pins
- **Issue #158** (closed): README status paragraph still names the 2026-11-03 netlist as the arch-test DUT after #157 re-pointed it
- **PR #162**: docs: point README arch-test status at the 2026-11-14 netlist and its 2026-11-15 record
- **Issue #112** (closed): Test the shared fetch_checked download contract — CI never executes it today
- **PR #156**: test(flow): cover the CVE2 fetch contract's three outcomes and its staging
- **Issue #149** (closed): flow/lib_test.sh: the FAKES cleanup trap is dead code — every scratch dir survives the run
- **PR #155**: test: fix lib_test.sh's dead cleanup trap and vacuous negative refusals
- **Issue #107** (closed): The flow-record regeneration check that every flow proposal names as its acceptance criterion cannot run in a sweep worktree
- **PR #129**: docs(spec): ratify flow-record regeneration venue and citation form as decision 0015
- **Issue #118** (closed): verification/core/fv.py records absolute host paths: a fourth record writer with no redaction
- **PR #144**: fix(verification): redact host paths in klt-fv records, guard fv.sh against leaks
- **Issue #120** (closed): One flow-lib home for the record provenance rows: two drivers hand-roll tool-versions.txt and disagree on the klt row
- **PR #136**: refactor(flow): one flow-lib home for the record provenance rows
- **Issue #159** (closed): attest/item9.json omits flow/lib.sh, which flow/smoke/run.sh sources and cannot run without

### 2026-11-15

- **Issue #98** (closed): Explain the LVS mismatch on the counter smoke layout (19 topology errors)
- **PR #123**: docs: classify the 19 LVS topology errors on the 2026-11-05 counter smoke record
- **PR #157**: verify(core): simulate the 2026-11-14 netlist, re-attest item 9, defer the item-1 tail with cause
- **Issue #130** (closed): spec/README.md's enumerated bare-`decision 0012` citation inventory is already stale against main
- **PR #153**: docs(spec): replace rotting bare-citation inventory with invariant + on-demand grep
- **Issue #133** (closed): Run the all-ran output-equality check for #91: the yosys/ABC hang clears with a short TMPDIR
- **PR #151**: feat(flow): append the all-ran 2026-11-15 smoke record set and output-equality analysis
- **Issue #126** (closed): flow/core/sv2v.sh still reads its pins with head -1, and its non-empty guard cannot run
- **PR #142**: fix: read the sv2v pin label-scoped and fail closed naming the pin
- **Issue #96** (closed): Account for the one unmapped $_DLATCH_N_ instance in the core netlist
- **PR #138**: fix(synth): map the cve2_clock_gate latch onto DLLx1_ASAP7_75t_R via klt latch_map
- **Issue #102** (closed): README's Reproduce table cites the superseded 2026-10-23 smoke record and says par is not_run
- **PR #143**: docs: cite the records of record in README status and Reproduce table
- **Issue #105** (closed): flow/core/synth.sh --check picks the newest record directory and cannot compare when it holds no netlist.v
- **PR #140**: fix(synth): pick --check's comparison target by content, not directory order
- **Issue #91** (closed): Narrow the mkrecord.py interface in flow/smoke/run.sh: single-build residue from #87
- **PR #134**: refactor(smoke): derive klt_build in mkrecord.py, add record_ran/deck_hash helpers
- **Issue #152** (closed): flow/lib_test.sh: the fail-closed negative cases pass when the helper is absent, not only when it refuses
- **Issue #125** (closed): No CI step runs any shell self-test: flow/lib_test.sh is committed but never executed
- **PR #150**: ci: run the repo's shell self-tests in the harness job
- **Issue #113** (closed): Split the .7z Liberty extractor out of build_liberty_overlay: flow/core/ff_simple_check.sh is a third copy
- **PR #146**: refactor: split extract_rvt_liberty with a counted fail-closed guard out of build_liberty_overlay
- **Issue #131** (closed): 3 of 5 `manifests/asap7-riscv-core.json` content_hash pins do not match their evidence file's bytes
- **Issue #124** (closed): signoff is red on main: evidence/item9.json pins a flow/smoke/run.sh hash that no longer matches
- **Issue #135** (closed): Decision needed: P&R-time handling of the clock-gate latch (committed netlist is unplaceable; pinned ASAP7 library has no latch cell)
- **PR #139**: chore(evidence): re-attest item 9 envelope over run.sh and setup.sh drift
- **Issue #116** (closed): spec/README.md still describes decisions/ as "(0001-0009)"; the directory holds 0001-0014
- **Issue #90** (closed): Two decision records share number 0012, making bare "decision 0012" citations ambiguous
- **PR #121**: docs: link the ambiguous `decision 0012` citations and guard duplicate decision numbers
- **PR #94**: docs: roadmap as of 2026-11-13

### 2026-11-14

- **PR #119**: fix(synth): name the cell_library asap7sc7p5t_28_R so klt maps tie cells
- **PR #114**: refactor(flow): label-anchored, fail-closed pin reads in one flow-lib home
- **PR #110**: ci: gate T1 item 9's attestation envelope with klt --check, and re-attest it
- **PR #108**: refactor(flow): one shared record redactor and writer for both flow record writers
- **PR #104**: docs(smoke): classify the 549 DRC violations on the 2026-11-05 counter layout
- **PR #109**: refactor: one hash-checked download primitive shared by flow/ and verification/
- **PR #92**: ci: make item-10 attestation drift self-explanatory and state the rule
- **Issue #101** (closed): One flow-lib home for the klt pin read and the report-usability check, and two spec reads that depend on document position
- **Issue #99** (closed): Consolidate the duplicated record host-path redactor in flow/smoke/run.sh and flow/core/synth.sh
- **Issue #97** (closed): Classify the 549 DRC violations on the counter smoke layout by rule and cause
- **Issue #95** (closed): Re-run core synthesis on the pinned klt 0.9.0 with a cell_library key that gets tie cells
- **Issue #93** (closed): Three hash-checked downloaders with three contracts: consolidate fetch_checked, fetch.sh and sv2v.sh
- **Issue #88** (closed): evidence/item9.json records stale content hashes for 5 of 11 attested testbenches, and nothing re-checks it
- **Issue #83** (closed): Guide docs pass reds the item-10 signoff gate whenever it edits README.md
- **PR #87**: refactor(smoke): drop the 0.8.0 comparison-build fallback from the smoke flow
- **Issue #85** (closed): Remove the 0.8.0 comparison-build fallback from flow/smoke/run.sh: the pin now does every step
- **PR #86**: refactor(verification): one sourced lib for die/pin/check_version
- **Issue #84** (closed): Consolidate duplicated verification/ shell helpers and drop a dead function in flow/smoke/run.sh

### 2026-11-12

- **PR #78**: Bump Repo Skills 0.25.10 -> 0.26.1

### 2026-11-07

- **PR #75**: Bump Repo Skills 0.25.1 -> 0.25.10

### 2026-11-06

- **PR #73**: feat(verification): run arch tests on the gate-level netlist (--core --gate)
- **Issue #70** (closed): verification: run the riscv-arch-test suite on the committed ASAP7 gate-level netlist
- **PR #72**: docs: record deck follow-ups and pin the LVS deck hash
- **Issue #71** (closed): Decision 0012 follow-ups: DRC record released flag, stale dev-build line, PAD coverage claim, LVS deck pin
- **PR #66**: feat(flow): re-run smoke flow on klt 0.9.0 with par ok and counter-layout checks
- **Issue #17** (closed): Follow-on from PR #16: place-and-route on the counter smoke DUT (par.json is not_run)
- **PR #68**: refactor(verification): share arch-test driver setup and drop debug hooks
- **Issue #65** (closed): Consolidate duplicate arch-test drivers: runner.py vs fv.py

### 2026-11-05

- The klt 0.9.0 smoke run for #17 produced DEF and GDS for the counter (`par` reported `ok`). With the re-pinned DRC deck (decision 0012, `sha256:14f146f0…`, 267 categories), DRC reported 549 violations across seven rule categories. LVS reported `mismatch` with 19 topology errors. ERC reported `not_checked`. STA remains predicted. [Smoke run records](flow/smoke/records/2026-11-05/)
- **PR #63**: feat: run core arch-test suite through klt functional-verification
- **Issue #59** (closed): Run the riscv-arch-test core suite through klt functional-verification and commit the report
- **PR #61**: feat: add SIMPLE RVT FF Liberty comparison script and record
- **Issue #60** (closed): Gather evidence on whether the SIMPLE RVT FF Liberty is characterised at 0.77 V / 0 °C

### 2026-11-03

- **PR #56**: refactor: share PDK pin and Liberty-merge helpers between flow scripts
- **PR #55**: refactor: share sv2v pin/fetch and CVE2 conversion across synth, setup and runner
- **Issue #53** (closed): Consolidate duplicated sv2v pin/fetch and CVE2 conversion closure (synth.sh, setup.sh, runner.py)
- **Issue #46** (closed): Dedupe shared PDK/pin helpers between flow/smoke/run.sh and flow/core/synth.sh
- **PR #52**: test: pin clang for I-jalr-01, diagnose C-cebreak-01, re-attest item 9
- **Issue #50** (closed): Diagnose C-cebreak-01 hang on cve2_rv32imc_wrapper in the arch-test core bench
- **PR #49**: test: run riscv-arch-test I/M/C on the RV32IMC core and attest T1 item 9
- **Issue #27** (closed): T1 item 9 (testbenches shipped): core-level RV32IMC test suite with cold-start invocation and --attest 9 inventory
- **PR #45**: feat(flow): synthesize unmodified CVE2 RV32IMC and attest design sources
- **Issue #25** (closed): T1 item 1 (design sources): fetch the pinned CVE2 RTL and synthesize cve2_top to a committed ASAP7 gate-level netlist

