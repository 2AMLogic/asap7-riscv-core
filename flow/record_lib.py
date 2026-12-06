"""Record plumbing shared by the flow scripts (flow/smoke/run.sh,
flow/core/synth.sh, flow/core/ff_simple_check.sh, flow/core/par.sh,
flow/core/drc.sh, flow/core/lvs.sh).

Invoked by path, like flow/merge_lib.py; `python3 -I` does not put the script's
directory on sys.path, so this file is a command, never an import.

ASAP7 is a predictive PDK; nothing here is fabricated or measured.

usage: record_lib.py usable <json-file>
           Exit 0 when <json-file> is a JSON object with no top-level "error",
           1 otherwise (including unreadable or non-JSON). Prints nothing.
           This is what "the klt run worked" means for these flows: drc, lvs,
           erc and sta exit non-zero for violations or not_checked and still
           report.

       record_lib.py ran <json-file>
           Exit 0 when <json-file> is a step record whose smoke.run_state is
           "ran", 1 otherwise (including unreadable, non-JSON or malformed).
           Prints nothing, even for a malformed record; a not_run record is
           not an error, so callers that care about the difference say so at
           the call site.

       record_lib.py write <dest> --scratch <dir> [--asap7 <dir>] [--routed-export <dir>] --repo <dir> --home <dir>
           Read one assembled record as JSON on stdin, replace each supplied
           host root with its tag in the canonical order (<scratch>,
           <asap7-checkout>, <routed-export>, <repo>, <home>), rewrite the
           directory of every klayout_binary value to <klayout-bin-dir>, and
           write <dest> (indent=2, sorted keys, trailing newline). Absent or
           empty optional roots are omitted from the replacement loop. Every
           record writer assembles on stdout and writes through record_write()
           in flow/lib.sh, so no writer can emit a record without redacting it.
"""
import json
import posixpath
import sys

# Canonical path-to-tag order: more specific roots come before the roots that
# may contain them (an ASAP7 checkout under $HOME, a routed export under $REPO).
ROOT_SPECS = (
    ("--scratch", "<scratch>", True),
    ("--asap7", "<asap7-checkout>", False),
    ("--routed-export", "<routed-export>", False),
    ("--repo", "<repo>", True),
    ("--home", "<home>", True),
)
KNOWN_FLAGS = {flag for flag, _, _ in ROOT_SPECS}
REQUIRED_FLAGS = {flag for flag, _, required in ROOT_SPECS if required}

# The standalone KLayout application that ran an `--engine klayout` deck is
# recorded as environment.klayout_binary on every run since klayout-tools #5844
# (0.9.2 recorded it only for an explicit --klayout-binary override; 0.10.0 is
# the first release to record the PATH-resolved path, beside
# environment.klayout_binary_sha256). klt drc has no portable_paths at that
# pin (--portable-paths arrives after 0.10.0, klayout-tools #9008), so
# flow/smoke/run.sh's `klt env-provenance lint-envelope` fails the flow on the
# bare path (exit 3). Scrubbing the field before committing is the remedy the
# pinned release documents (docs/cli/drc.md, "Pinning the KLayout application").
# The directory is the host-specific part and becomes the tag; the basename and
# the digest beside it carry through unchanged.
TOOL_BINARY_KEY = "klayout_binary"
TOOL_BINARY_TAG = "<klayout-bin-dir>"


def scrub(obj, subs):
    """obj with every (host path, tag) in subs replaced throughout its strings."""
    if isinstance(obj, str):
        for path, tag in subs:
            obj = obj.replace(path, tag)
        return obj
    if isinstance(obj, list):
        return [scrub(x, subs) for x in obj]
    if isinstance(obj, dict):
        return {k: scrub(v, subs) for k, v in obj.items()}
    return obj


def scrub_tool_binary(obj):
    """obj with the directory of every path-valued TOOL_BINARY_KEY set to TOOL_BINARY_TAG.

    Runs after scrub(): a binary under a root already tagged there
    (<home>/.local/bin/klayout) takes the same tag as one under /usr/bin. A bare
    name (klayout, nothing on PATH resolved) has no directory and is left alone,
    as klt's own lint leaves it.
    """
    if isinstance(obj, list):
        return [scrub_tool_binary(x) for x in obj]
    if isinstance(obj, dict):
        out = {}
        for k, v in obj.items():
            if k == TOOL_BINARY_KEY and isinstance(v, str) and "/" in v:
                name = posixpath.basename(v.rstrip("/"))
                v = TOOL_BINARY_TAG + "/" + name if name else v
            out[k] = scrub_tool_binary(v)
        return out
    return obj


def parse_write_args(args):
    """Parse write CLI args into (dest, subs) in canonical ROOT_SPECS order."""
    if len(args) < 1 or (len(args) - 1) % 2 != 0:
        return None
    dest = args[0]
    if not dest:
        return None
    roots = {}
    it = iter(args[1:])
    for flag, value in zip(it, it):
        if flag not in KNOWN_FLAGS or flag in roots:
            return None
        roots[flag] = value
    if any(not roots.get(flag) for flag in REQUIRED_FLAGS):
        return None
    subs = [(roots[flag], tag) for flag, tag, _ in ROOT_SPECS if roots.get(flag)]
    return dest, subs


def usable(path):
    try:
        d = json.load(open(path, encoding="utf-8"))
    except Exception:
        return 1
    return 0 if isinstance(d, dict) and "error" not in d else 1


def ran(path):
    try:
        d = json.load(open(path, encoding="utf-8"))
        ran_now = d.get("smoke", {}).get("run_state") == "ran"
    except Exception:
        return 1
    return 0 if ran_now else 1


def write(dest, subs):
    rec = scrub_tool_binary(scrub(json.load(sys.stdin), subs))
    with open(dest, "w", encoding="utf-8") as f:
        json.dump(rec, f, indent=2, sort_keys=True)
        f.write("\n")
    return 0


def main(argv):
    if len(argv) == 3 and argv[1] == "usable":
        return usable(argv[2])
    if len(argv) == 3 and argv[1] == "ran":
        return ran(argv[2])
    if len(argv) >= 3 and argv[1] == "write":
        parsed = parse_write_args(argv[2:])
        if parsed is not None:
            dest, subs = parsed
            return write(dest, subs)
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
