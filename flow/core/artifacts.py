"""Resolve core outputs at one Git revision. See layout/README.md for the record format.

One dated record owns one output. Its three companion files opt it into the
store together. Never resolve a logical name by searching earlier manifests
or by testing whether a file happens to exist in the checkout.
"""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

GDS = "layout/cve2_top.gds"
RECORDS = "flow/core/records"
BLOCK = "manifests/asap7-riscv-core.json"
MANIFEST, SUMMARY, VERIFY = "artifacts.json", "artifact-summary.json", "artifact-verify.json"
COMPANIONS = {MANIFEST, SUMMARY, VERIFY}
# The two pre-policy blobs are retained, never a size exemption for a new revision.
NOVEMBER = {
    GDS: "39e34e85538031c446c2732c69e584fa5dd45c50",
    f"{RECORDS}/2026-11-24/drc.json": "acba36055a4234b5955f967143761101b22d4a7d",
}


def git(*args):
    return subprocess.check_output(["git", *args])


def blob(rev, path):
    return git("cat-file", "blob", f"{rev}:{path}")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def nonempty(value):
    return isinstance(value, str) and value.strip()


def check_report(report, path, entry):
    # Broker verify has no mode/root or per-entry local path. The
    # overall status (even exit 0) alone does not establish custody.
    expected = {key: entry[key] for key in ("name", "sha256", "size")}
    expected["status"] = "ok"
    require(report == {"schema_version": 1, "manifest": path, "status": "ok",
                       "entry_count": 1, "failed_count": 0, "entries": [expected]},
            f"{path}: expected broker verify ok for {entry['name']} sha256:{entry['sha256']}")


class Artifact:
    def __init__(self, rev, directory):
        self.path = f"{directory}/{MANIFEST}"
        self.data = blob(rev, self.path)
        manifest = json.loads(self.data)
        require(manifest["schema_version"] == 1 and len(manifest["entries"]) == 1,
                f"{self.path}: expected one evidence entry")
        self.entry = entry = manifest["entries"][0]
        name = entry["name"]
        self.sha = entry["sha256"]
        producer = entry["producer"]
        require(set(entry) == {"name", "kind", "media_type", "sha256", "size", "uri", "producer"}
                and name in (GDS, f"{directory}/drc.json") and entry["kind"] == "evidence"
                and nonempty(entry["media_type"])
                and type(entry["size"]) is int and entry["size"] > 0
                and re.fullmatch("[0-9a-f]{64}", self.sha)
                and re.fullmatch(r"artifact:[^/\s]\S*/" + self.sha, entry["uri"])
                and set(producer) == {"tool", "version", "loom.repo", "commit"}
                and all(nonempty(producer[k]) for k in ("tool", "version", "loom.repo"))
                and re.fullmatch("[0-9a-f]{40}", producer["commit"]),
                f"{self.path}: invalid evidence entry for {name}")

        summary = json.loads(blob(rev, f"{directory}/{SUMMARY}"))
        require(summary["revision"] == producer["commit"] and summary["sha256"] == self.sha
                and nonempty(summary["command"]) and nonempty(summary["checks"]),
                f"{directory}/{SUMMARY}: expected revision, digest, command and checks for {name}")
        for key in ("tools", "pdk"):
            pins = summary[key]
            require(isinstance(pins, dict) and pins
                    and all(nonempty(k) and nonempty(v) for k, v in pins.items()),
                    f"{directory}/{SUMMARY}: missing {key} pins")
        check_report(json.loads(blob(rev, f"{directory}/{VERIFY}")), self.path, entry)

    def fetch(self, destination, klt):
        # Give klt a pristine manifest and an unused destination. Keep the
        # original relative path so the live receipt binds the same name.
        with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
            root = Path(tmp)
            manifest = root / self.path
            manifest.parent.mkdir(parents=True)
            manifest.write_bytes(self.data)
            cmd = [*klt, "artifact"]
            report = subprocess.check_output(
                [*cmd, "verify", self.path, "--format", "json"], cwd=root)
            check_report(json.loads(report), self.path, self.entry)
            output = root / "download"
            subprocess.run([*cmd, "get", self.path, "-o", output], cwd=root,
                           stdout=sys.stderr, check=True)
            require(output.is_file() and not output.is_symlink()
                    and output.stat().st_size == self.entry["size"]
                    and digest(output) == self.sha,
                    f"{self.path}: downloaded {self.entry['name']} differs from manifest")
            output.replace(destination)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def record_files(rev):
    files = set()
    tree = git("ls-tree", "-rlz", rev, "--", RECORDS + "/", GDS)
    for row in tree.split(b"\0"):
        if not row:
            continue
        meta, path = os.fsdecode(row).split("\t", 1)
        if path != GDS and path.count("/") != 4:
            continue
        if path == GDS or path.endswith("/drc.json"):
            mode, kind, oid, size = meta.split()
            require(kind == "blob" and mode.startswith("100")
                    and (int(size) <= 5_000_000 or NOVEMBER.get(path) == oid),
                    f"{path}: expected a regular file within the 5 MB limit")
        files.add(path)
    return files


def stored_directories(files):
    return {path.rsplit("/", 1)[0] for path in files
            if path.rsplit("/", 1)[1] in COMPANIONS}


def stored_inputs(rev, par, files):
    # Classify by the manifest entry, even when no route was selected.
    # Only a DRC declaration can stand alone without its own par.json.
    gds = None
    reports = {}
    for directory in sorted(stored_directories(files)):
        artifact = Artifact(rev, directory)
        name = artifact.entry["name"]
        route = f"{directory}/par.json"
        if name == GDS:
            require(route in files, f"{artifact.path}: stored layout requires {route}")
            pin = json.loads(blob(rev, route))["core_flow"]["gds"]
            require(pin["path"] == GDS and artifact.sha == pin["sha256"],
                    f"{route}: input pin mismatch with {artifact.path}")
            if route == par:
                gds = artifact
        else:
            require(route not in files, f"{name} must have a separate directory from {route}")
            reports[name] = artifact
    return gds, reports


def check_drc(report, name, pin, deck, categories, *, recorded=False):
    """Check the layout and the spec's DRC acceptance criteria before publication or grading."""
    provenance = report["provenance"]
    layout = provenance["input"]["content_hash"]
    require(layout == pin,
            f"{name}: provenance.input.content_hash is {layout!r}, expected the checked GDS {pin}")
    status = report["status"]
    require(status in ("clean", "violations"), f"{name}: unknown DRC status {status!r}")
    # Historical violations (including November's earlier deck) remain
    # evidence of a failed check. Every new run must use the current deck.
    if recorded and status == "violations":
        return
    actual = provenance["deck"]["content_hash"]
    require(actual == deck,
            f"{name}: provenance.deck.content_hash is {actual!r}, expected the pinned deck {deck}")
    if status == "clean":
        require(report["engine"] == "klayout", f"{name}: clean DRC requires the klayout engine")
        require(type(report["violation_count"]) is int and report["violation_count"] == 0
                and report["violations"] == [] and report.get("rule_counts", {}) == {},
                f"{name}: clean DRC requires zero violations")
        coverage = report["coverage"]
        rules = coverage["rule_categories"]
        assertion = report.get("coverage_assertion")
        require(isinstance(rules, list) and all(nonempty(rule) for rule in rules)
                and len(rules) == len(set(rules)) == categories
                and coverage["known"] is True and coverage["nothing_checked"] is False
                and isinstance(assertion, dict) and assertion.get("kind") == "expected_rule_categories"
                and assertion.get("expected") == assertion.get("observed") == categories
                and assertion.get("satisfied") is True,
                f"{name}: clean DRC requires a satisfied assertion for {categories} rule categories")


def signoff_inputs(rev, par, files, gds, reports, args):
    require(gds or GDS in files, f"no Git layout or stored layout for {par}")
    evidence = json.loads(blob(rev, BLOCK))["evidence"]
    route_sha = json.loads(blob(rev, par))["core_flow"]["gds"]["sha256"]
    pin = "sha256:" + route_sha
    require(evidence["2"]["content_hash"] == pin, f"item 2 differs from {par}")
    item2 = json.loads(blob(rev, evidence["2"]["file"]))
    provenance = item2["provenance"]
    require(provenance["input"]["path"] == {"scope": "repo", "path": GDS}
            and provenance["input"]["content_hash"] == pin,
            f"item 2 provenance differs from {par}")
    # The claim is optional: it says a replay matched, so an unreplayed route
    # omits the key. Accept only the byte-hash form when it is present.
    if "regeneration" in provenance:
        claim = provenance["regeneration"]
        require(isinstance(claim, dict) and set(claim) == {"generator", "regenerated_hash"}
                and nonempty(claim["generator"]),
                "item 2 has a malformed regeneration claim")
        require(claim["regenerated_hash"] == pin, f"item 2 regeneration claim differs from {par}")

    name = evidence["3"]["file"]
    available = {p for p in files if p.endswith("/drc.json")} | reports.keys()
    require(available and name == max(available, key=os.fsencode),
            "item 3 must cite the newest committed core DRC record")
    drc = reports.get(name)
    if drc:
        require(name not in files, f"{name} is both stored and tracked")
        require(evidence["3"]["content_hash"] in (pin, "sha256:" + drc.sha),
                f"item 3 differs from {drc.path}")
    if not args:
        if not gds:
            require(hashlib.sha256(blob(rev, GDS)).hexdigest() == route_sha,
                    f"Git layout differs from {par} and no stored layout was declared")
        print("stored" if gds or drc else "tracked")
        return

    # Only write into the caller's disposable Git snapshot. The logical GDS
    # path there may be occupied by November's historical reference.
    root, deck, categories, *klt = args
    root = Path(root).resolve()
    for path, artifact in ((GDS, gds), (name, drc)):
        dest = root / path
        require(dest.resolve() == dest, f"unexpected symlink in {path}")
        if artifact:
            dest.parent.mkdir(parents=True, exist_ok=True)
            artifact.fetch(dest, klt)
    require(digest(root / GDS) == route_sha, f"layout differs from {par}")
    report = json.loads((root / name).read_bytes())
    # 0.8.0 compares a passing DRC citation to its layout input hash.
    # The November violations citation instead pins the report bytes.
    allowed = {pin}
    if report["status"] == "violations":
        allowed.add("sha256:" + (drc.sha if drc else digest(root / name)))
    require(evidence["3"]["content_hash"] in allowed, f"item 3 pin differs from {name}")
    require(report["core_flow"]["input_gds"]["path"] == GDS
            and report["core_flow"]["input_gds"]["sha256"] == route_sha
            and report["core_flow"]["input_pin"]["record"] == par,
            f"{name} does not report on {par}")
    check_drc(report, name, pin, deck, int(categories), recorded=True)


def main():
    mode, *args = sys.argv[1:]
    if mode == "drc":
        name, pin, deck, categories = args
        check_drc(json.loads(Path(name).read_bytes()), name, pin, deck, int(categories))
        return
    rev, par, *args = args
    files = record_files(rev)
    gds, reports = stored_inputs(rev, par, files)
    if mode == "gds":
        if gds:
            if args:
                gds.fetch(Path(args[0]), args[1:])
            print(gds.sha)
        return
    require(mode == "signoff", f"unexpected mode {mode}")
    signoff_inputs(rev, par, files, gds, reports, args)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, TypeError, ValueError, IndexError, OSError, subprocess.CalledProcessError) as e:
        sys.exit(f"core artifacts: {e}")
