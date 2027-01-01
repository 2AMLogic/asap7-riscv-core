# shellcheck shell=bash
# The committed-record lookup, the pin reader, the committed-GDS capture and
# the par.json pin check shared by the core drivers. Sourced, not executed,
# after flow/lib.sh.
# Its name deliberately does not end in _test.sh, so the CI step that runs
# every `git ls-files '*_test.sh'` skips it.
#
# flow/core/par.sh takes the lookup and the pin reader, for the netlist it
# routes, for the par.json its --check reads the input pin from and for that
# read itself; flow/core/drc.sh and flow/core/lvs.sh take the capture and the
# pin check, which use both. One lookup for every committed core record a
# driver reads is the point (issue #411): par.sh carried two copies of the
# same Git tree, path filter and bytewise sort and this file a third, so
# route replay could validate against one routing record while DRC or LVS
# bound their evidence to another. One reader for the pins is the same point
# one step on (issue #425): par.sh and this file each decoded the record
# and handed its pins to Bash, and the fix for tabs and newlines in a Git
# path (af5fef0) had to be made twice. The lookup selects and the reader
# decodes, nothing more; whether a missing record is par.sh's first replay
# or a checker's refusal, and which pins a driver needs, stay at each call
# site.
#
# Select the newest route at the captured commit. A stored route has its
# own custody records beside par.json. Its logical GDS path can still hold
# an older Git blob. Reproduction needs only the verified manifest digest,
# while DRC and LVS fetch and hash the exact bytes they will check.
#
# The record must bind to the GDS the committed place-and-route record pins
# in core_flow.gds.sha256, so a future re-route (a new par record and a new
# GDS) cannot leave a checker's record silently describing a superseded
# layout: rerun the checker after the new par record lands. Without this gate
# a moved input would record a verdict for bytes no par record claims.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured.
#
# Needs the caller's REPO, SCRATCH (flow/lib.sh's setup_scratch), TOP and
# GDS_PATH, flow/lib.sh's die and sha, and `set -o pipefail`: the pin read is
# a pipeline, and without pipefail a par.json the reader cannot parse would
# read as an empty pin instead of the broken record it is. The lookup alone
# needs only REPO and die; the pin reader needs REPO, SCRATCH and die.
#
# Provides:
#   committed_record_path <rev> <filename>
#       print the bytewise-last committed path flow/core/records/<dir>/<filename>
#       at <rev>, among the paths whose <filename> sits exactly one directory
#       below flow/core/records/ and is matched exactly; print nothing (exit 0)
#       when <rev> commits none, exit 2 unless both arguments are given. The
#       commit is the caller's captured one, never HEAD: every record a driver
#       reads then comes from the revision its other inputs came from, even if
#       the checkout advances mid-run. The working tree is never consulted.
#   read_committed_pins [--replay] <rev> <record-path> <var>=<section.key>...
#       read the committed record at <rev>:<record-path>, decode its pins and
#       hand them to the caller: each core_flow.<section>.<key> is set in the
#       shell variable <var>, as the string the record holds. Only the pins
#       asked for are required, so one record can serve a caller that needs
#       the GDS digest alone and one that needs the netlist pins as well. An
#       empty pin is read as an empty string; what that means is the caller's.
#       Return 1, setting nothing, when the blob is unreadable, is not JSON,
#       has no core_flow, lacks a requested pin or a requested pin holds a
#       NUL; exit 2 unless a pin is named. The caller turns that into its own
#       refusal and status. For P&R, --replay decodes JSON from the blob
#       bytes and reports the cause of an unreadable input-netlist pin.
#       Replay alone accepts gds.sha256? for historical netlist-only
#       records. DRC and LVS keep their quiet text-stream decoding.
#   select_gds_reference [output]
#       set PIN_PAR and STORED_GDS_SHA at INPUT_REV. For a stored layout
#       with an output path, fetch into scratch via the caller's KLT array.
#       An empty digest selects the existing Git-only path.
#   read_drc_pins
#       set PIN_DECK and EXPECT_CATEGORIES for core DRC and signoff from
#       the caller's copy of spec/core.md.
#   capture_committed_gds [--with-netlist]
#       resolve INPUT_REV from HEAD once (exit 2 when it cannot be), refuse
#       unless that commit identifies a layout, extract or fetch it to
#       $SCRATCH/work/$TOP.gds as GDS_IN (exit 1 when unreadable or empty) and
#       hash it as GDS_SHA; locate the newest committed
#       flow/core/records/<date>/par.json at INPUT_REV as PIN_PAR (exit 2 when
#       there is none); read core_flow.gds.sha256 from that record as
#       PIN_GDS_SHA, exit 1 when it is unreadable (a committed par.json
#       without it is a broken record), and exit 1 unless it equals GDS_SHA.
#       With --with-netlist the same single read of the record also yields
#       PIN_NL_PATH and PIN_NL_SHA from core_flow.input_netlist, exit 1 when
#       either is unreadable; without it a par.json that pins no input netlist
#       is accepted, so the GDS check alone stays possible on such records.

committed_record_path() {  # <rev> <filename> -- bytewise-last committed flow/core/records/<dir>/<filename> at <rev>; nothing when none
  [[ $# -eq 2 ]] || die "usage: committed_record_path <rev> <filename>" 2
  # Paths are read raw (-z): without it Git double-quotes and octal-escapes a
  # path holding non-ASCII bytes, and a name-based filter would silently drop
  # it. The filename is then compared literally, not as a pattern, and the
  # depth by counting slashes: a record is flow/core/records/<dir>/<filename>.
  # The comparison runs under LC_ALL=C, so which of two directories is
  # "newest" is bytewise and does not depend on the locale. Nothing found is
  # the caller's decision, not an error.
  local prefix=flow/core/records/ name="$2"
  git -C "$REPO" ls-tree -rz --name-only "$1" -- "$prefix" \
    | (
      export LC_ALL=C
      best=""
      while IFS= read -r -d '' path; do
        rest="${path#"$prefix"}"
        [[ "$rest" == */* && "${rest#*/}" == "$name" && "${rest%%/*}" != "" ]] || continue
        [[ -z "$best" || "$path" > "$best" ]] && best="$path"
      done
      [[ -z "$best" ]] || printf '%s\n' "$best"
    )
}

read_committed_pins() {
  local mode=signoff
  if [[ ${1:-} == --replay ]]; then mode=replay; shift; fi
  [[ $# -ge 3 ]] || die "usage: read_committed_pins [--replay] <rev> <record-path> <var>=<section.key>..." 2
  # Git paths can contain tabs and newlines, so the pins cross to Bash
  # NUL-delimited and are read with read -d '': a pin may hold any byte but
  # NUL, which the decoder refuses rather than hand over truncated. It is
  # encoded with os.fsencode because a Git path is a byte string, not text.
  # Assign the shell variables only after the whole pipeline succeeds.
  local pin_file="$SCRATCH/par-pins" pins_py='import json, os, sys
mode, path, *pins = sys.argv[1:]
try:
    stream = sys.stdin.buffer if mode == "replay" else sys.stdin
    core = json.load(stream)["core_flow"]
    fields = []
    for pin in pins:
        section, key = pin.split("=", 1)[1].split(".", 1)
        if mode == "replay" and (section, key) == ("gds", "sha256?"):
            digest = core["gds"]["sha256"] if "gds" in core else ""
            if "gds" in core and not digest:
                raise ValueError("empty GDS pin")
            fields.append(os.fsencode(digest))
        else:
            fields.append(os.fsencode(str(core[section][key])))
    if any(b"\0" in field for field in fields):
        raise ValueError("NUL in input netlist pin")
    sys.stdout.buffer.write(b"\0".join(fields) + b"\0")
except Exception as e:
    if mode == "replay":
        sys.exit(f"cannot read core_flow.input_netlist from {path}: {e}")
    sys.exit(1)'
  git -C "$REPO" cat-file blob "$1:$2" \
    | python3 -I -c "$pins_py" "$mode" "${@:2}" >"$pin_file" || return 1
  {
    local spec
    for spec in "${@:3}"; do
      IFS= read -r -d '' "${spec%%=*}" || return 1
    done
  } <"$pin_file"
}

select_gds_reference() {
  PIN_PAR="$(committed_record_path "$INPUT_REV" par.json)" || die "cannot select routing record at $INPUT_REV" 1
  # Even a first replay must reject a stored GDS missing its route.
  local args=()
  if (( $# )); then args=("$1" "${KLT[@]}"); fi
  STORED_GDS_SHA="$(cd "$REPO" && python3 -I flow/core/artifacts.py gds "$INPUT_REV" "$PIN_PAR" "${args[@]}")" \
    || die "cannot verify the layout at $INPUT_REV" 1
}

# shellcheck disable=SC2034  # PIN_DECK and EXPECT_CATEGORIES are used by both callers.
read_drc_pins() {
  local count
  PIN_DECK="$(spec_pin 'equal to the pinned hash' 'sha256:[0-9a-f]\{64\}' 1)" || return 1
  count="$(spec_pin 'equal to the pinned hash' '[0-9]\+ categories' 2)" || return 1
  EXPECT_CATEGORIES="${count%% *}"
}

capture_committed_gds() {  # [--with-netlist]
  [[ $# -eq 0 || ( $# -eq 1 && $1 == --with-netlist ) ]] \
    || die "usage: capture_committed_gds [--with-netlist]" 2
  local with_netlist=$# gds_ref
  local what="core_flow.gds.sha256" broken="without it"
  if ((with_netlist)); then
    what="core_flow.gds.sha256 and core_flow.input_netlist"; broken="without them"
  fi

  INPUT_REV="$(git -C "$REPO" rev-parse --verify 'HEAD^{commit}')" \
    || die "cannot resolve HEAD to select the committed GDS" 2
  W="$SCRATCH/work"; mkdir -p "$W"
  GDS_IN="$W/$TOP.gds"
  select_gds_reference "$GDS_IN"
  if [[ -z "$STORED_GDS_SHA" ]]; then
    gds_ref="$INPUT_REV:$GDS_PATH"
    git -C "$REPO" cat-file -e "$gds_ref" 2>/dev/null \
      || die "no committed HEAD:$GDS_PATH to check (T1 item 2 has not landed)" 2
    git -C "$REPO" cat-file blob "$gds_ref" >"$GDS_IN" \
      || die "cannot read $GDS_PATH at $INPUT_REV" 1
  fi
  [[ -s "$GDS_IN" ]] || die "committed $GDS_PATH is empty" 1
  GDS_SHA="$(sha "$GDS_IN")"

  [[ -n "$PIN_PAR" ]] || die "no committed flow/core/records/<date>/par.json at HEAD: nothing pins the GDS this run would check" 2
  # One read of the record through the shared pin reader: the GDS pin, and
  # with --with-netlist the netlist pins from the same blob. With it every
  # pin must have been read, an empty one being as broken as a missing one.
  # Without it an empty GDS pin is left to the mismatch below, which names
  # both digests, and a par.json that pins no input netlist is accepted, so
  # the GDS check alone stays possible on such records.
  local readable=1
  if ((with_netlist)); then
    read_committed_pins "$INPUT_REV" "$PIN_PAR" PIN_GDS_SHA=gds.sha256 \
      PIN_NL_PATH=input_netlist.path PIN_NL_SHA=input_netlist.sha256 \
      && [[ -n "$PIN_GDS_SHA" && -n "$PIN_NL_PATH" && -n "$PIN_NL_SHA" ]] \
      || readable=0
  else
    read_committed_pins "$INPUT_REV" "$PIN_PAR" PIN_GDS_SHA=gds.sha256 || readable=0
  fi
  ((readable)) \
    || die "cannot read $what from $PIN_PAR at ${INPUT_REV:0:12} (a committed par.json $broken is a broken record)" 1
  if [[ "$PIN_GDS_SHA" != "$GDS_SHA" ]]; then
    die "input pin mismatch: HEAD:$GDS_PATH is sha256:$GDS_SHA but the newest committed record $PIN_PAR pins sha256:$PIN_GDS_SHA; land the new par record first (run flow/core/par.sh), then rerun this script" 1
  fi
}
