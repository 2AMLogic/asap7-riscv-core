# shellcheck shell=bash
# Exclusive publication for the core par, drc, lvs and sta drivers. Source
# after flow/lib.sh. Directory publication installs a complete stage with
# rename_noreplace. For per-file publication, rollback uses CREATED, the list
# of final pathnames this run's own links established: record_publish_begin
# starts the list and notes whether the record directory existed, and
# record_rollback removes the listed pathnames and the directory if this run
# created it.
#
# ASAP7 is a predictive PDK; nothing here is fabricated or measured.
#
# A record reaches its final pathname only once its bytes are complete. The
# copy is finished under a private name in the record directory -- the same
# directory, hence one filesystem, hence one hard link -- and only then
# linked to the final pathname without replacement. The link fails when
# anything, file or directory, already holds that name, and until it succeeds
# this run owns nothing at the final pathname. A copy that therefore fails
# partway leaves no truncated record behind to read as an existing one and
# refuse the same-date retry.
#
# Ownership follows the link, never the intent: the final pathname joins
# CREATED only after this run's own link established it, so a rollback
# removes what this run published and never a file another writer created
# after preflight. The private directory belongs to this helper alone: it
# removes it on success and on every failure and never lists it in CREATED,
# so a rollback cannot unlink a name another publisher has since reused.
#
# The copy is written by a plain redirect inside that private directory,
# which mktemp -d creates 0700 and which inherits the record directory's
# default ACL; the file is therefore created with the permissions the
# filesystem would give a plain redirect in the record directory (umask or
# default ACL), and no chmod is applied. The hard link shares that inode.
#
# Needs GNU coreutils: mktemp -d's template form and ln -T, which treats a
# directory at the final pathname as the collision it is instead of adding
# the link inside it (the flow's Linux host, like the --export rename).
#
# Provides:
#   rename_noreplace <stage-dir> <dest>  atomically publish a complete directory on the same
#                                        filesystem, failing if anything already occupies <dest>
#   record_publish_begin <record-dir>  start a publication: empty the rollback list and note
#                                        whether <record-dir> existed before this run
#   record_rollback                    remove every pathname in the rollback list, then the record
#                                        directory if this run created it; never fails
#   record_publish <stage-dir> <record-dir> <name>...
#                                        install <stage-dir>/<name> as <record-dir>/<name>, in order;
#                                        non-zero at the first name that cannot be installed
#   record_install <staged-file> <dest>  install one file exclusively: non-zero when the copy or
#                                        the link fails; <dest> joins CREATED once the link
#                                        succeeded; the private directory never does
#   record_date_gate <subdir> [<die-arg>...]
#                                        the append-only preflight shared by the dated-record drivers
#                                        (par.sh, drc.sh, lvs.sh): set RECORD_DATE (default: today,
#                                        UTC), DATE and OUT=flow/<subdir>/records/<DATE>, and, when
#                                        that directory already holds records, die with the <die-arg>s
#                                        appended to the diagnostic. flow/lib.sh's die prints every
#                                        argument and takes the exit status from the second, so the
#                                        refusal is exit 2 either way: `record_date_gate core 2`
#                                        (drc.sh, lvs.sh) prints the diagnostic and a literal
#                                        trailing ` 2`, as they always have; a bare `record_date_gate
#                                        core` (par.sh) prints the diagnostic alone, as it always has.
#                                        The directory is not created here but by the driver's
#                                        publication (record_publish_dir, or par.sh's own publish), so
#                                        a refused or failed run leaves no empty dated directory
#                                        behind (unlike flow/lib.sh's new_record_dir, which creates
#                                        it up front)
#   record_publish_dir <stage-dir> <record-dir> <name>...
#                                        a records-only publication: begin, create <record-dir>,
#                                        install the names in order, then leak-check the published
#                                        directory (flow/lib.sh's record_leak_guard, in a subshell);
#                                        on any failure roll back and exit 1, so the driver that
#                                        publishes nothing but its record needs no wrapper of its own

rename_noreplace() {
  # A pre-check followed by rename could replace a competing empty directory.
  python3 -I - "$1" "$2" <<'PY'
import ctypes, os, sys

libc = ctypes.CDLL(None, use_errno=True)
if not hasattr(libc, "renameat2"):
    sys.exit("directory publication requires renameat2(RENAME_NOREPLACE)")
AT_FDCWD, RENAME_NOREPLACE = -100, 1
stage, dest = map(os.fsencode, sys.argv[1:])
if libc.renameat2(AT_FDCWD, stage, AT_FDCWD, dest, RENAME_NOREPLACE) != 0:
    sys.exit(f"cannot publish {sys.argv[2]}: {os.strerror(ctypes.get_errno())}")
PY
}

record_publish_begin() {  # record-dir -- empty the rollback list; note whether the record directory existed
  CREATED=()
  RECORD_DIR="$1"
  RECORD_DIR_MADE=0
  [[ -d "$RECORD_DIR" ]] || RECORD_DIR_MADE=1
}

record_rollback() {  # remove every installed pathname, then the record directory if this run created it
  local f
  for f in ${CREATED[@]+"${CREATED[@]}"}; do rm -f "$f"; done
  if [[ ${RECORD_DIR_MADE:-0} == 1 ]]; then rmdir "$RECORD_DIR" 2>/dev/null || true; fi
  return 0
}

record_publish() {  # stage-dir record-dir name... -- install each, in order
  local stage="$1" dir="$2" name
  shift 2
  for name in "$@"; do
    record_install "$stage/$name" "$dir/$name" || return 1
  done
}

record_install() {  # staged-file dest-pathname -- install exclusively, owning dest once linked
  local src="$1" dest="$2" dir base tmpd tmp
  dir="$(dirname -- "$dest")"
  base="$(basename -- "$dest")"
  tmpd="$(mktemp -d -- "$dir/.$base.XXXXXX")" || return 1
  tmp="$tmpd/$base"
  if ! cat -- "$src" >"$tmp"; then rm -rf -- "$tmpd"; return 1; fi
  if ! ln -T -- "$tmp" "$dest"; then rm -rf -- "$tmpd"; return 1; fi
  CREATED+=("$dest")
  rm -rf -- "$tmpd" || return 1
}

record_date_gate() {  # <subdir> [<die-arg>...] -- set RECORD_DATE, DATE and OUT; die with the <die-arg>s when the dated directory already has records
  RECORD_DATE="${RECORD_DATE:-$(date -u +%Y-%m-%d)}"
  DATE="$RECORD_DATE"
  OUT="$REPO/flow/$1/records/$DATE"
  if compgen -G "$OUT/*.json" >/dev/null; then
    local message="records already exist in flow/$1/records/$DATE; set RECORD_DATE to a new label (records are append-only evidence)"
    die "$message" "${@:2}"
  fi
}

record_publish_dir() {  # stage-dir record-dir name... -- publish a records-only dated directory, or roll it back and exit 1
  local stage="$1" dir="$2"
  shift 2
  record_publish_begin "$dir"
  if ! { mkdir -p "$dir" && record_publish "$stage" "$dir" "$@" && ( record_leak_guard "$dir" ); }; then
    record_rollback
    die "publishing the record failed; nothing was left published, retry the run" 1
  fi
}
