# shellcheck shell=bash
# Shared plumbing for the flow scripts (flow/smoke/run.sh, flow/core/synth.sh).
# Sourced, not executed. The caller sets REPO (the repository root) first.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured.
#
# Every pin read here is anchored on a label and fails closed: it dies rather
# than returning an empty or position-dependent value, so a pin can never be
# silently wrong because a spec paragraph was reordered. Callers write
# `|| exit 1`, which holds whether or not errexit is set in the calling shell
# (die runs inside the caller's command substitution, so its exit leaves only
# that subshell) -- the same contract as verification/lib.sh's pin().
#
# flow/lib_test.sh checks those reads: the pins of record, that an unmatched
# label exits non-zero instead of yielding an empty pin, and that a reordered
# spec paragraph does not move a pin; that synth_netlist picks the newest
# synthesized netlist or nothing; that provenance_rows writes one klt row,
# keyed `klt:`, carrying the value of the `klt version` ask (tool asks
# stubbed); that newest_record_with selects by content, not directory sort
# order; and extract_rvt_liberty's counted fail-closed guard. It needs no PDK
# checkout, no klt and no network.
#
# Provides:
#   die <msg> [rc]                       message prefixed with the script name, exit rc (default 2)
#   spec_sha <row-label>                 first 40-hex sha on the pdk-bringup.md row starting "| <label>"
#   spec_pin <label> <regex> [after]     first <regex> match on the first spec/core.md line containing
#                                        the literal <label>, or within <after> lines below it
#   spec_klt_pin                         the flow's klt pin from spec/core.md (e.g. klayout-tools==0.10.0)
#   klt_cmd <klt-pin>                    sets the KLT array to the pinned klt, KLT_CMD overriding it
#   check_pin <dir> <want-sha> <label>   refuse a checkout that is not at the pin
#   setup_scratch <name>                 sets SCRATCH (mktemp) and removes it on exit unless KEEP_SCRATCH=1
#   new_record_dir <subdir>              sets DATE and OUT=flow/<subdir>/records/<date>; refuses an
#                                        existing record set (records are append-only evidence)
#   newest_record_with <root> <file>     newest directory under <root> holding <file> as a regular
#                                        file (trailing slash included); empty output, non-zero,
#                                        when none does
#   record_write <dest> --scratch <dir> [--asap7 <dir>] [--routed-export <dir>] --repo <dir> --home <dir>
#                                        redact host paths on stdin JSON in flow/record_lib.py's
#                                        canonical order, the tool-binary field included, and
#                                        write <dest>
#   record_leak_guard <record-dir>       die if any *.json in <dir> -- plus tool-versions.txt, when
#                                        present -- names a host path; fails closed on no *.json
#   openroad_version                     `openroad -version` stdout; dies unless it is one
#                                        version-shaped line
#   sha <file>                           first hex field of the file's sha256sum
#   synth_netlist <workdir> <toplevel>   newest <toplevel>_synth.v under <workdir>/.klt/synthesize,
#                                        or nothing
#   provenance_rows <script> <klt-ver>   the shared head rows of every flow/*/records
#                                        tool-versions.txt, on stdout (one klt row, keyed
#                                        `klt:`, value from `klt version`); a driver appends
#                                        its own rows after this block
#   extract_rvt_liberty <asap7> <dest> <corner>...
#                                        extract each requested corner's RVT Liberty archives from the
#                                        pinned checkout's LIB/NLDM into <dest>; dies with a counted
#                                        message unless every requested corner has exactly 5 archives
#   build_liberty_overlay <asap7> <root> <cell-lib> <corner>...
#                                        extract_rvt_liberty into <root>/lib/7z, then merge the RVT
#                                        Liberty for each corner under <root>/lib and write
#                                        <root>/klt-pdk.json
#   stage_lef_overlay <cells> <root> <cell-lib> [<rev>]
#                                        stage the cell and tech LEFs from the cell checkout or
#                                        directly from Git at <rev>; sets CELL_LEF_DST and TECH_LEF_DST.
#                                        For checkout copies, also sets CELL_LEF_SRC and TECH_SRC.
#   stage_physical_overlay <asap7> <root> <cell-lib>
#                                        copy the cell LEF, cell GDS and tech LEF from the pinned
#                                        checkout into <root>/libs and its DEF->GDS layer map to
#                                        <root>/klayout/tech/asap7.map; register that map in
#                                        <root>/klt-pdk.json (so it runs after build_liberty_overlay);
#                                        sets CELL_LEF_SRC, CELL_GDS_SRC, TECH_SRC and LAYERMAP_SRC
#   par_request <toplevel> <clock-port> <cell-lib>
#                                        the klt place-and-route request both flow drivers send (the
#                                        smoke flow's counter, the core wrapper), on stdout, with
#                                        <toplevel>_synth.v as its netlist
#   lvs_request <layout> <top> <netlist> [pin-order-cdl]
#                                        write the klt LVS request to stdout. A routed Verilog
#                                        netlist needs the cell CDL for pin order. A direct CDL
#                                        reference needs only the netlist and top.

die() { echo "$(basename "$0"): $*" >&2; exit "${2:-2}"; }

# stdout only: a containerised openroad on a cold image cache reports its pull
# on stderr, and that noise must never reach an append-only record.
openroad_version() {
  local v
  v="$(openroad -version 2>/dev/null)" || die "openroad -version failed" 1
  v="${v%"${v##*[![:space:]]}"}"  # openroad ends the line with a blank
  [[ "$v" =~ ^v?[0-9][0-9A-Za-z.+_-]*$ ]] || die "openroad -version did not print a version: ${v:0:200}" 1
  printf '%s\n' "$v"
}

spec_sha() {  # first 40-hex sha on the first row of pdk-bringup.md starting with "| $1"
  local v
  v="$(grep -m1 "^| $1" "$REPO/spec/pdk-bringup.md" 2>/dev/null | grep -o '[0-9a-f]\{40\}' | head -1 || true)"
  [[ -n "$v" ]] || die "spec/pdk-bringup.md: no 40-hex sha on a row starting \"| $1\"" 1
  printf '%s\n' "$v"
}

spec_pin() {  # label regex [lines-after]
  # Label-anchored read of spec/core.md: find the first line containing the
  # literal $1, then take the first $2 match on that line or within the next
  # ${3:-0} lines. Anchoring on a label rather than on document order is what
  # keeps a pin correct when the spec's prose is reflowed or reordered -- the
  # read either finds the pin next to its own label or dies.
  local v
  v="$(grep -F -m1 -A"${3:-0}" -e "$1" "$REPO/spec/core.md" 2>/dev/null \
       | grep -o -e "$2" | head -1 || true)"
  [[ -n "$v" ]] || die "spec/core.md: no match for /$2/ on or within ${3:-0} line(s) below \"$1\"" 1
  printf '%s\n' "$v"
}

spec_klt_pin() {
  # The one klt the flow runs. spec/core.md states it as the pinned release for
  # DRC, LVS and the smoke flow (decision 0022), and core synthesis runs that
  # same release. `klt signoff` is a separate pin (0.8.0, decision 0008), read
  # by .github/workflows/signoff.yml and never here -- the two sit two lines
  # apart in one spec paragraph, so this read must not depend on their order.
  spec_pin 'pinned release for DRC, LVS and the smoke flow' 'klayout-tools==[0-9][0-9.]*'
}

klt_cmd() {  # klt-pin -- sets the KLT array
  # --quiet suppresses uvx's own resolve/install chatter on stderr. It is load
  # bearing, not cosmetic: flow/smoke/run.sh reads `klt version` with 2>&1 into
  # the klt_build.version field of every record, so uvx noise on a cold cache
  # would be recorded as the klt version. The repo's other uvx calls already
  # pass it. KLT_CMD overrides the whole command (verification/fv.sh sets it).
  # shellcheck disable=SC2034  # KLT is set for the sourcing script, not used here
  read -r -a KLT <<<"${KLT_CMD:-uvx --quiet --from $1 klt}"
}

check_pin() {  # dir want label
  local got
  got="$(git -C "$1" rev-parse HEAD 2>/dev/null)" || die "$3: $1 is not a git checkout"
  [[ "$got" == "$2" ]] || die "$3 is at $got, spec/pdk-bringup.md pins $2"
}

setup_scratch() {  # name
  SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/asap7-$1.XXXXXX")"
  trap '[[ "${KEEP_SCRATCH:-0}" == 1 ]] || rm -rf "$SCRATCH"' EXIT
}

new_record_dir() {  # subdir (smoke|core)
  DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
  OUT="$REPO/flow/$1/records/$DATE"
  if compgen -G "$OUT/*.json" >/dev/null; then
    die "records already exist in flow/$1/records/$DATE; set RECORD_DATE to a new label (records are append-only evidence)"
  fi
  mkdir -p "$OUT"
}

newest_record_with() {  # records-root filename -- print the newest directory holding filename
  # Record roots are heterogeneous: flow/core/records/ is written by both
  # synth.sh (netlist.v, synth.json, tool-versions.txt) and ff_simple_check.sh
  # (ff-simple-check.json alone), so "newest directory" is not the same
  # question as "newest record of the kind being looked for". Walk the
  # date-named directories newest-first and print the first holding <filename>
  # as a regular file, trailing slash included -- the form synth.sh's
  # ${LATEST#"$REPO"/} messages concatenate into. Empty output and a non-zero
  # status when nothing qualifies (or the root does not exist), so a caller can
  # refuse "nothing to compare against" distinctly from a failed comparison.
  local root="$1" want="$2" d
  [[ -d "$root" ]] || return 1
  local -a dirs=()
  readarray -t dirs < <(ls -d "$root"/*/ 2>/dev/null | sort -r)
  for d in "${dirs[@]}"; do
    if [[ -f "$d$want" ]]; then
      printf '%s\n' "$d"
      return 0
    fi
  done
  return 1
}

record_write() {  # dest --scratch <dir> [--asap7 <dir>] [--routed-export <dir>] --repo <dir> --home <dir>
  # The one shared record writer: forward <dest> and each raw host root as
  # separately quoted arguments to flow/record_lib.py write, which owns the
  # path-to-tag pairing and canonical replacement order.
  python3 -I "$REPO/flow/record_lib.py" write "$@"
}

sha() {  # file -- first hex field of the file's sha256sum
  sha256sum "$1" | cut -d' ' -f1
}

synth_netlist() {  # workdir toplevel -- newest <toplevel>_synth.v under <workdir>/.klt/synthesize, or nothing
  ls -t "$1"/.klt/synthesize/*/"$2"_synth.v 2>/dev/null | head -1 || true
}

provenance_rows() {  # script klt-version -- the shared head rows of every flow/*/records tool-versions.txt
  # One provenance vocabulary for both flow drivers; each appends its own rows
  # after this block. The klt row is keyed `klt:` -- the generic form, like
  # every other tool row; there is one klt per run now that the comparison
  # build is gone -- and its value is whatever `klt version` printed, the same
  # ask that fills the smoke records' klt_build.version field. `klt --version`
  # is not a second spelling of that ask: do not re-fork this row.
  echo "# Tool and input versions for $1 (predictive PDK; nothing here is fabricated)"
  echo "klt:          $2  ($PIN_KLT)"
  echo "yosys:        $(yosys -V 2>&1 | head -1)"
  echo "python:       $(python3 --version 2>&1)"
  echo "uv:           $(uvx --version 2>&1 | head -1)"
  echo "py7zr:        $(uvx --quiet --from py7zr python -I -c 'import py7zr; print(py7zr.__version__)')"
  echo "asap7:        $PIN_UPSTREAM"
  echo "asap7sc7p5t_28: $PIN_CELLS"
}

extract_rvt_liberty() {  # asap7 dest corner...
  # The RVT Liberty of the pinned asap7sc7p5t_28 checkout ships as .7z only (no
  # 7z binary on the workers): extract each requested corner's archives into
  # <dest> with a throwaway py7zr env. Fail closed with a counted message when
  # a requested corner does not have exactly 5 archives -- the five
  # asap7sc7p5t_28 groups (AO, INVBUF, OA, SEQ, SIMPLE) -- because an empty or
  # partial glob must never fall through as an unexpanded pattern into whatever
  # consumes <dest>. The expectation is 5 per corner requested, so a
  # single-corner caller is not wrong by construction.
  local asap7="$1" dest="$2" c n want=5; shift 2
  local libdir="$asap7/asap7sc7p5t_28/LIB/NLDM"
  for c in "$@"; do
    n="$(compgen -G "$libdir/*_RVT_${c}_nldm_*.lib.7z" | wc -l)" || true
    [[ "$n" == "$want" ]] \
      || die "expected $want RVT Liberty archives for corner $c in $libdir, found $n" 1
  done
  mkdir -p "$dest"
  uvx --quiet --from py7zr python -I - "$libdir" "$dest" "$@" <<'PY'
import glob, sys, py7zr
src, dst, *corners = sys.argv[1:]
for corner in corners:
    for f in sorted(glob.glob(f"{src}/*_RVT_{corner}_nldm_*.lib.7z")):
        with py7zr.SevenZipFile(f) as z:
            z.extractall(dst)
PY
}

build_liberty_overlay() {  # asap7 root cell_lib corner...
  # extract_rvt_liberty into <root>/lib/7z, then merge each corner's groups
  # into one Liberty per corner and write the klt-pdk.json naming them.
  local asap7="$1" root="$2" cell_lib="$3" c sep=""; shift 3
  extract_rvt_liberty "$asap7" "$root/lib/7z" "$@"
  for c in "$@"; do
    python3 -I "$REPO/flow/merge_lib.py" "$root/lib/${cell_lib}_$c.lib" "${cell_lib}_$c" "$root"/lib/7z/*_RVT_"$c"_nldm_*.lib
  done
  {
    printf '{"schema_version":1,"variant":"asap7","assets":{"libs_ref":"libs"},\n "liberty":{"%s":{' "$cell_lib"
    for c in "$@"; do printf '%s"%s":"lib/%s_%s.lib"' "$sep" "$c" "$cell_lib" "$c"; sep=","; done
    printf '}}}\n'
  } >"$root/klt-pdk.json"
}

stage_lef_overlay() {  # cells root cell-lib [rev]
  # Both timing and routing use the same klt LEF layout (#301). Stage regular
  # files (OpenROAD rejects a symlinked LEF, ORD-0001). The pinned tech LEF
  # needs no edit since the negative M2 OFFSET fix in klayout-tools #4088.
  local cells="$1" root="$2" cell_lib="$3" rev="${4:-}"
  local cell_lef=LEF/asap7sc7p5t_28_R_1x_220121a.lef
  local tech_lef=techlef_misc/asap7_tech_1x_201209.lef
  CELL_LEF_DST="$root/libs/$cell_lib/lef/$cell_lib.lef"
  TECH_LEF_DST="$root/libs/$cell_lib/techlef/${cell_lib}__nom.tlef"
  mkdir -p "${CELL_LEF_DST%/*}" "${TECH_LEF_DST%/*}"
  if [[ -n "$rev" ]]; then
    git -C "$cells" cat-file blob "$rev:$cell_lef" >"$CELL_LEF_DST"
    git -C "$cells" cat-file blob "$rev:$tech_lef" >"$TECH_LEF_DST"
  else
    CELL_LEF_SRC="$cells/$cell_lef"
    TECH_SRC="$cells/$tech_lef"
    cp "$CELL_LEF_SRC" "$CELL_LEF_DST"
    cp "$TECH_SRC" "$TECH_LEF_DST"
  fi
}

stage_physical_overlay() {  # asap7 root cell-lib -- the physical half of the scratch PDK overlay
  # The physical half of the overlay both routing drivers build on top of
  # build_liberty_overlay: flow/smoke/run.sh for the counter, flow/core/par.sh
  # for the core wrapper. Stage the LEFs and the cell GDS from the pinned
  # checkout. The pinned PDK's own asap7_fromAPR.layermap is staged as
  # the KLayout layer map klt reads at <assets.klayout>/tech/<variant>.map for
  # the DEF->GDS merge. Without that map, routing shapes land on KLayout's
  # sequential default layers and overwrite device layers. The map is then
  # registered in <root>/klt-pdk.json, so this runs after
  # build_liberty_overlay, which writes that manifest, and leaves the Liberty
  # entries as it found them. One stager gives the source filenames and the
  # destinations their single edit site (#301).
  #
  # Sets CELL_LEF_SRC, CELL_GDS_SRC, TECH_SRC and LAYERMAP_SRC for the calling
  # driver: its tool-versions.txt provenance rows hash the staged sources by
  # these names.
  local asap7="$1" root="$2" cell_lib="$3"
  stage_lef_overlay "$asap7/asap7sc7p5t_28" "$root" "$cell_lib"
  mkdir -p "$root/libs/$cell_lib/gds" "$root/klayout/tech"
  CELL_GDS_SRC="$asap7/asap7sc7p5t_28/GDS/asap7sc7p5t_28_R_220121a.gds"
  cp "$CELL_GDS_SRC" "$root/libs/$cell_lib/gds/$cell_lib.gds"
  LAYERMAP_SRC="$asap7/asap7_pdk_r1p7/cdslib/asap7_TechLib_10/asap7_fromAPR.layermap"
  cp "$LAYERMAP_SRC" "$root/klayout/tech/asap7.map"
  python3 -I - "$root/klt-pdk.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["assets"]["klayout"] = "klayout"
json.dump(d, open(sys.argv[1], "w"), indent=1); open(sys.argv[1], "a").write("\n")
PY
}

record_leak_guard() {  # record-dir
  # The post-write check every core record directory must pass before the
  # script that wrote it exits: grep the *.json records -- plus
  # tool-versions.txt, when present -- for the four host-path roots and die
  # naming any file that matches. flow/smoke/run.sh runs the same four-root
  # grep inline, ahead of `klt env-provenance lint-envelope`; that inline copy
  # stays by choice -- the smoke flow is an attested path and folding it onto
  # this helper costs an item 9 re-attest -- so the duplication is deliberate,
  # not drift. Fails closed: a directory holding no *.json at all, or a grep
  # that errors (exit above 1), dies with its own reason instead of passing.
  local d="$1" f rc=0 leaks
  local -a jsons=() cands=()
  for f in "$d"/*.json; do [[ -f "$f" ]] && jsons+=("$f"); done
  if [[ ${#jsons[@]} -eq 0 ]]; then
    die "record_leak_guard: no *.json record in $d; refusing to pass an empty record set" 1
  fi
  cands=("${jsons[@]}")
  [[ -f "$d/tool-versions.txt" ]] && cands+=("$d/tool-versions.txt")
  leaks="$(grep -lE '(/home/|/tmp/|/Users/|/root/)' "${cands[@]}" 2>/dev/null)" || rc=$?
  if [[ $rc -gt 1 ]]; then
    die "record_leak_guard: grep failed over $d (exit $rc); failing closed" 1
  fi
  if [[ -n "$leaks" ]]; then
    printf '%s\n' "$leaks" >&2
    die "a record leaks an absolute host path" 1
  fi
}

par_request() {  # toplevel clock-port cell-lib -- the klt place-and-route request, on stdout
  # The one place-and-route request template: flow/smoke/run.sh sends it for
  # the counter DUT, flow/core/par.sh for the core wrapper, which inherits the
  # grid the verified smoke run established (PR #234's
  # flow/smoke/records/2026-11-21). One template keeps that inheritance true
  # when a track or a strap changes (#289) -- a value edited here moves both
  # designs, and for the core it is reproducibility input: par.sh --check
  # byte-compares the regenerated GDS with the committed layout.
  #
  # request.library values (klayout-tools #4086). Sources: cell names and pins
  # from the pinned cell LEF; route layers M2-M7 and the signal wire RC from
  # The-OpenROAD-Project/OpenROAD-flow-scripts
  # 11aa833a11488c3a540a1d8eb4caa23fd22df703 flow/platforms/asap7/{config.mk,setRC.tcl}
  # (the pinned ASAP7 checkout carries no RC table). The RC is 0.0265684
  # kohm/um and 0.16579 fF/um in the Liberty units; klt emits the numbers
  # unconverted under set_cmd_units -capacitance pF, so capacitance is given
  # in pF/um (1.6579e-4) and resistance in the Liberty resistance unit (kohm),
  # not ohm as the field is named. ASAP7 ships no antenna diode cell, hence
  # null. The power grid is the ORFS M1/M2 followpin scheme plus M5/M6 straps
  # rebuilt on the deck's grids (klayout-tools #4494's recipe, carried as
  # explicit straps rather than power.preset). At the 0.9.0 pin the choice
  # was forced: the asap7sc7p5t preset was gated to the unflavoured
  # cell-library key asap7sc7p5t_28 and rejected this flow's RVT overlay key
  # asap7sc7p5t_28_R (klayout-tools #7001, fixed in 0.10.0). At 0.10.0 both
  # recipes build a PDN, and the explicit straps are kept on measured DRC:
  # the same released deck reports 8 markers on the explicit-strap counter
  # and 20 on the preset counter: 8 M5.AUX.1 strap-edge markers and 4 more at
  # via landings (decision 0022,
  # flow/smoke/analysis/2026-12-06-klt-0-10-0-replay.md). M5
  # is 0.216 um wide so the tech LEF's wide-V4 bar (VIARULE M5_M4widePWR0p864)
  # applies and the V4 cut is exactly as wide as the strap (V4.M5.AUX.2);
  # pitches are multiples of 0.048 (M5) / 0.064 (M6) so every strap of a net
  # sits on the same grid residue; offsets put strap centres at x = 12 nm mod
  # 24 (M5) and y = 16 nm mod 32 (M6) measured from the core origin, so both
  # edges of every strap are on the deck's edge grid (M5.AUX.1 / M6.AUX.1);
  # connects[].ongrid snaps the M3/M4 via stubs onto the tracks (the M4 pad
  # markers of flow/smoke/analysis/2026-11-05-drc.md). Strap geometry vs the
  # deck predicates is verified by the records the drivers write, not by this
  # comment.
  # library.dont_use and library.cts_buffer (decision 0027,
  # flow/smoke/analysis/2027-01-02-via-in-pin-bufx5.md): the pinned klt lists
  # ten shipped masters whose own geometry fires SDT.ACTIVE.AUX.2
  # (asap7_rules.SHIPPED_CELL_DEVIATIONS; here with the RVT suffix).
  # dont_use names all ten in full, so OpenROAD inserts none of them in
  # placement, clock-tree synthesis or repair. klt adds the list to its own
  # default (HB*xp*_ASAP7*). It prevents new insertions only: an instance
  # already in the input netlist is not remapped and still reaches the
  # layout. klt rejects an exclusion that covers the active clock buffer, and
  # its ASAP7 default is BUFx4, one of the ten, so the buffer is named: BUFx5,
  # the smallest RVT buffer off the list that keeps BUFx4's Liberty
  # max_capacitance (BUFx3 halves it).
  # route_pin_access: with the M1-M2 via-in-pin range the router discards a
  # V1 whose M1 enclosure overhangs the pin it lands on. Those are the
  # landings the merge-time repair left as V1.M1.EN.1 / M1.S.4 pairs. Both
  # bounds are required together.
  # floorplan.tracks (klayout-tools #4088): the tech LEF gives M2 OFFSET
  # -0.27, which OpenROAD's automatic make_tracks rejects. Each entry is the
  # LEF pitch and the LEF OFFSET reduced modulo that pitch to be >= 0 (M2: x
  # -0.27 mod 0.045 = 0.0, y -0.27 mod 0.036 = 0.018); the track grid is the
  # same. M4-M7 offsets sit at the deck's grid origin (klayout-tools #4493;
  # flow/smoke/analysis/2026-11-05-drc.md, "Request fields that would
  # change"): a minimum-width wire centred on a track has both edges on the
  # deck's AUX grid only when the centre is at 12 nm mod 24 (M4/M5, 24 nm
  # wires on a 48 nm pitch) or 16 nm mod 32 (M6/M7, 32 nm wires on 64 nm). 0.0
  # or the LEF residue leaves the edges off-grid and M4.AUX.1/M4.AUX.2 fire on
  # every signal wire.
  # output_dbu_um 0.00025: the ASAP7 deck measures FinFET geometry at 0.25
  # nm; the merged GDS defaults to 1 nm and klt lvs refuses it (klayout-tools
  # #4482 added the knob).
  # seed is fixed at 1: the core flow's reproducibility claim (byte-identical
  # GDS on re-run, verified by flow/core/par.sh --check) rests on it.
  local top="$1" clock_port="$2" cell_lib="$3"
  cat <<EOF
{"schema":"klt.place_and_route.request/1","engine":"openroad","netlist":"${top}_synth.v","hdl_toplevel":"$top",
 "pdk":{"cell_library":"$cell_lib","corner":"SS"},
 "floorplan":{"method":"utilization","utilization_pct":60,"aspect_ratio":1.0,"core_margin_um":1.0,"site":"asap7sc7p5t",
   "tracks":[
   {"layer":"M1","x_offset_um":0.0,"x_pitch_um":0.036,"y_offset_um":0.0,"y_pitch_um":0.036},
   {"layer":"M2","x_offset_um":0.0,"x_pitch_um":0.045,"y_offset_um":0.018,"y_pitch_um":0.036},
   {"layer":"M3","x_offset_um":0.0,"x_pitch_um":0.036,"y_offset_um":0.0,"y_pitch_um":0.036},
   {"layer":"M4","x_offset_um":0.012,"x_pitch_um":0.048,"y_offset_um":0.012,"y_pitch_um":0.048},
   {"layer":"M5","x_offset_um":0.012,"x_pitch_um":0.048,"y_offset_um":0.012,"y_pitch_um":0.048},
   {"layer":"M6","x_offset_um":0.016,"x_pitch_um":0.064,"y_offset_um":0.016,"y_pitch_um":0.064},
   {"layer":"M7","x_offset_um":0.016,"x_pitch_um":0.064,"y_offset_um":0.016,"y_pitch_um":0.064}]},
 "library":{"cts_buffer":"BUFx5_ASAP7_75t_R",
   "dont_use":["AO33x2_ASAP7_75t_R","BUFx2_ASAP7_75t_R","BUFx4_ASAP7_75t_R","BUFx4f_ASAP7_75t_R",
     "CKINVDCx9p33_ASAP7_75t_R","ICGx2p67DC_ASAP7_75t_R","ICGx4DC_ASAP7_75t_R","ICGx5p33DC_ASAP7_75t_R",
     "ICGx6p67DC_ASAP7_75t_R","OAI22xp33_ASAP7_75t_R"],
   "power_pins":[{"net_role":"power","pattern":"VDD","primary":true},{"net_role":"ground","pattern":"VSS","primary":true}],
   "wire_rc":{"resistance_ohm_per_um":2.65684E-02,"capacitance_pf_per_um":1.65790E-04},
   "route_layers":{"low":"M2","high":"M7"},
   "antenna_diode":null,
   "tapcell":{"master":"TAPCELL_ASAP7_75t_R","endcap":"TAPCELL_ASAP7_75t_R","distance_um":25},
   "filler":["FILLERxp5_ASAP7_75t_R","FILLER_ASAP7_75t_R"]},
 "io":{"layer_h":"M4","layer_v":"M5"},
 "power":{"power_net":"VDD","ground_net":"VSS",
   "straps":[
   {"layer":"M1","width_um":0.018,"pitch_um":0.54,"followpins":true},
   {"layer":"M2","width_um":0.018,"pitch_um":0.54,"followpins":true},
   {"layer":"M5","width_um":0.216,"pitch_um":1.152,"offset_um":0.474},
   {"layer":"M6","width_um":0.288,"pitch_um":1.152,"offset_um":0.152}],
   "connects":[
   {"layers":["M2","M5"],"max_columns":1,"ongrid":["M3","M4"]},
   {"layers":["M5","M6"],"max_columns":1}]},
 "route_pin_access":{"via_in_pin_bottom_layer":"M1","via_in_pin_top_layer":"M2"},
 "constraints":{"clock_port":"$clock_port","clock_period_ns":1.0},
 "output_dbu_um":0.00025,
 "seed":1,"target_stage":"route"}
EOF
}

lvs_request() {
  python3 -I - "$1" "$2" "$3" "${4:-}" <<'PY'
import json
import sys

layout, top, netlist, pin_order_cdl = sys.argv[1:]
reference = {"netlist": netlist, "top": top}
if pin_order_cdl:
    reference["form"] = "gate-level-verilog"
    reference["pin_order_files"] = [pin_order_cdl]

request = {
    "schema": "klt.lvs.request/1",
    "engine": "klayout",
    "layout": {"file": layout, "deck": "asap7", "top": top},
    "reference": reference,
    "options": {"finfet_bulk": {"nmos": "VSS", "pmos": "VDD"}, "flatten_layout": True},
}
print(json.dumps(request))
PY
}
