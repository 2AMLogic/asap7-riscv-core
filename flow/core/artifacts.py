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
    # 0.10.0 broker verify has no mode/root or per-entry local path. The
    # overall status (even exit 0) alone does not establish custody.
    expected = {key: entry[key] for key in ("name", "sha256", "size")}
    expected["status"] = "ok"
    require(report == {"schema_version": 1, "manifest": path, "status": "ok",
                       "entry_count": 1, "failed_count": 0, "entries": [expected]},
            f"{path}: expected broker verify ok for {entry['name']} sha256:{entry['sha256']}")


class Artifact:
    def __init__(self, rev, directory, name):
        self.path = f"{directory}/{MANIFEST}"
        self.data = blob(rev, self.path)
        manifest = json.loads(self.data)
        require(manifest["schema_version"] == 1 and len(manifest["entries"]) == 1,
                f"{self.path}: expected one entry for {name}")
        self.entry = entry = manifest["entries"][0]
        self.sha = entry["sha256"]
        producer = entry["producer"]
        require(set(entry) == {"name", "kind", "media_type", "sha256", "size", "uri", "producer"}
                and entry["name"] == name and entry["kind"] == "evidence"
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


def layout(rev, par, directories):
    directory = par.rsplit("/", 1)[0]
    if directory not in directories:
        return None
    artifact = Artifact(rev, directory, GDS)
    pin = json.loads(blob(rev, par))["core_flow"]["gds"]
    require(pin["path"] == GDS and artifact.sha == pin["sha256"],
            f"{par}: input pin mismatch with {artifact.path}")
    return artifact


def signoff_inputs(rev, par, files, directories, gds, args):
    # Validate retained store records too. Only the newest route and cited
    # DRC report are fetched. DRC owns a separate date from place-and-route.
    reports = {}
    for directory in sorted(directories):
        route = f"{directory}/par.json"
        if route in files:
            if route != par:
                layout(rev, route, directories)
        else:
            name = f"{directory}/drc.json"
            reports[name] = Artifact(rev, directory, name)

    require(gds or GDS in files, f"no Git layout or stored layout for {par}")
    evidence = json.loads(blob(rev, BLOCK))["evidence"]
    route_sha = json.loads(blob(rev, par))["core_flow"]["gds"]["sha256"]
    pin = "sha256:" + route_sha
    require(evidence["2"]["content_hash"] == pin, f"item 2 differs from {par}")
    item2 = json.loads(blob(rev, evidence["2"]["file"]))
    provenance = item2["provenance"]
    require(provenance["input"]["path"] == {"scope": "repo", "path": GDS}
            and provenance["input"]["content_hash"] == pin
            and provenance["regeneration"]["regenerated_hash"] == pin,
            f"item 2 provenance differs from {par}")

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
    root, *klt = args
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
            and report["core_flow"]["input_pin"]["record"] == par
            and report["provenance"]["input"]["content_hash"] == pin
            and report["status"] in ("clean", "violations"),
            f"{name} does not report on {par}")


def main():
    mode, rev, par, *args = sys.argv[1:]
    files = record_files(rev)
    directories = stored_directories(files)
    gds = layout(rev, par, directories)
    if mode == "gds":
        if gds:
            if args:
                gds.fetch(Path(args[0]), args[1:])
            print(gds.sha)
        return
    require(mode == "signoff", f"unexpected mode {mode}")
    signoff_inputs(rev, par, files, directories, gds, args)


if __name__ == "__main__":
    try:
        main()
    except (KeyError, TypeError, ValueError, IndexError, OSError, subprocess.CalledProcessError) as e:
        sys.exit(f"core artifacts: {e}")
