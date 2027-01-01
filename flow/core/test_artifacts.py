"""Exercise both pinned klt releases with synthetic bytes and a loopback broker.

No fleet access or PDK. Run python3 -I flow/core/test_artifacts.py from the
repository root. KLT_CMD and SIGNOFF_CMD have the same meaning as in signoff.sh.
"""

import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

GDS = "layout/cve2_top.gds"
PAR = "flow/core/records/2027-01-01"
DRC = "flow/core/records/2027-01-02"
BLOCK = "manifests/asap7-riscv-core.json"
CLIENT = os.environ.get("KLT_CMD", "uvx --quiet --from klayout-tools==0.10.0 klt").split()


class Broker(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, data):
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        sha = request["sha256"]
        key = f"evidence/test__core/{sha[:2]}/{sha}"
        data = self.server.objects.get(sha)
        response = {"key": key, "exists": data is not None}
        if data is not None:
            response["size"] = len(data)
        if self.path == "/v1/get":
            response["url"] = self.server.url + "/" + sha
        elif self.path != "/v1/stat":
            self.send_error(400)
            return
        self.reply(json.dumps(response).encode())

    def do_GET(self):
        self.reply(self.server.objects[self.path[1:]])


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data) + "\n", encoding="utf-8")


class Signoff(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.repo = Path(temp.name)
        cls.broker = HTTPServer(("127.0.0.1", 0), Broker)
        cls.broker.objects = {}
        cls.broker.url = f"http://127.0.0.1:{cls.broker.server_port}"
        threading.Thread(target=cls.broker.serve_forever, daemon=True).start()
        cls.addClassCleanup(cls.broker.server_close)
        cls.addClassCleanup(cls.broker.shutdown)
        cls.env = dict(os.environ, KLT_ARTIFACT_BROKER=cls.broker.url)
        for path in ("flow/lib.sh", "flow/core/committed_gds.sh", "flow/core/artifacts.py",
                     "flow/core/signoff.sh", "spec/core.md"):
            (cls.repo / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(path, cls.repo / path)
        subprocess.run(["git", "init", "-q"], cwd=cls.repo, check=True)
        # The tracked layout is deliberately stale. No file backs item 3.
        (cls.repo / "layout").mkdir()
        (cls.repo / GDS).write_bytes(b"old layout")
        cls.gds = cls.store(PAR, GDS, b"new layout")
        pin = "sha256:" + cls.gds
        write(cls.repo / PAR / "par.json", {"core_flow": {
            "gds": {"path": GDS, "sha256": cls.gds}}})
        item2 = {"schema_version": 1, "kind": "generic", "t1_item": 2,
                 "summary": "Synthetic layout fixture", "status": "pass", "source": "fixture",
                 "provenance": {"input": {"content_hash": pin, "path": {"path": GDS, "scope": "repo"}},
                                "regeneration": {"generator": "fixture", "regenerated_hash": pin}}}
        write(cls.repo / "evidence/item2.json", item2)
        report = {"schema_version": 3, "status": "violations", "engine": "klayout",
                  "deck": "fixture.drc", "file": {"scope": "external", "path": None},
                  "violation_count": 1, "violations": [{"rule": "fixture"}],
                  "coverage": {"schema_version": 1, "known": True, "nothing_checked": False, "nothing_checked_reasons": [],
                               "checked": ["fixture"], "rules_checked": ["fixture"],
                               "rule_categories": ["fixture"], "inapplicable": [], "skipped": [],
                               "unknown": [], "rules_skipped": [], "deck_scope": [],
                               "layers_in_stream_without_rules": []},
                  "core_flow": {"input_gds": {"path": GDS, "sha256": cls.gds},
                                "input_pin": {"record": PAR + "/par.json"}},
                  "provenance": {"input": {"role": "layout", "content_hash": pin},
                                 "deck": {"content_hash": "sha256:" + "d"*64}}}
        cls.drc = cls.store(DRC, DRC + "/drc.json", json.dumps(report).encode())
        write(cls.repo / BLOCK, {"block": "asap7-riscv-core", "kind": "digital", "evidence": {
            "2": {"file": "evidence/item2.json", "content_hash": pin},
            "3": {"file": DRC + "/drc.json", "content_hash": "sha256:" + cls.drc}}})
        cls.commit()

    @classmethod
    def store(cls, directory, name, data):
        sha = hashlib.sha256(data).hexdigest()
        cls.broker.objects[sha] = data
        entry = {"kind": "evidence", "name": name, "sha256": sha, "size": len(data),
                 "uri": f"artifact:evidence/test__core/{sha[:2]}/{sha}",
                 "producer": {"loom.repo": "test/core", "tool": "klt",
                              "commit": "a"*40, "version": "0.10.0"},
                 "media_type": "application/json" if name.endswith(".json") else "application/octet-stream"}
        manifest = directory + "/artifacts.json"
        write(cls.repo / manifest, {"schema_version": 1, "entries": [entry]})
        write(cls.repo / directory / "artifact-summary.json", {
            "revision": "a"*40, "sha256": sha, "command": "fixture", "checks": "fixture",
            "tools": {"klt": "0.10.0"}, "pdk": {"asap7": "b"*40}})
        receipt = subprocess.check_output([*CLIENT, "artifact", "verify", manifest, "--format", "json"],
                                          cwd=cls.repo, env=cls.env)
        (cls.repo / directory / "artifact-verify.json").write_bytes(receipt)
        return sha

    @classmethod
    def commit(cls):
        subprocess.run(["git", "add", "-A"], cwd=cls.repo, check=True)
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "fixture"],
                       cwd=cls.repo, check=True)

    def grade(self, rc, offline=False):
        cmd = ["flow/core/signoff.sh"]
        env = self.env.copy()
        if offline:
            cmd.append("--manifests-only")
            del env["KLT_ARTIFACT_BROKER"]
        result = subprocess.run(cmd, check=False, cwd=self.repo, env=env, capture_output=True)
        self.assertEqual(result.returncode, rc, result.stderr.decode())
        if rc == 1:
            self.assertEqual(result.stdout, b"")
        return result.stdout

    def test_grading(self):
        self.assertEqual(self.grade(0, offline=True), b"stored\n")
        items = {item["id"]: item for item in json.loads(self.grade(3))["items"]}
        self.assertEqual(items[2]["status"], "met", items[2])
        self.assertTrue(items[2]["citation"]["input_verified"])
        self.assertEqual((items[3]["status"], items[3]["reason"]), ("unmet", "check_failed"), items[3])
        self.assertEqual((self.repo / GDS).read_bytes(), b"old layout")
        self.assertFalse((self.repo / DRC / "drc.json").exists())
        self.assertFalse(subprocess.check_output(["git", "status", "--porcelain"], cwd=self.repo))

    def test_clean_report_without_tracked_layout(self):
        # Use an independent revision and no retained blob, then restore
        # the original fixture for the other tests.
        paths = [self.repo / GDS, self.repo / BLOCK, *(self.repo / DRC).glob("*.json")]
        original = {p: p.read_bytes() for p in paths}
        try:
            (self.repo / GDS).unlink()
            doc = json.loads(original[self.repo / BLOCK])
            doc["evidence"]["3"]["content_hash"] = "sha256:" + self.gds
            write(self.repo / BLOCK, doc)
            clean = json.loads(self.broker.objects[self.drc])
            clean.update(status="clean", violation_count=0, violations=[])
            self.store(DRC, DRC + "/drc.json", json.dumps(clean).encode())
            self.commit()
            items = {item["id"]: item for item in json.loads(self.grade(3))["items"]}
            self.assertEqual(items[2]["status"], "met", items[2])
            self.assertEqual(items[3]["status"], "met", items[3])
        finally:
            for path, data in original.items():
                path.write_bytes(data)
            self.commit()

    def test_no_custody_cannot_select_stale_blob(self):
        saved = {p: p.read_bytes() for p in (self.repo / PAR).glob("artifact*.json")}
        try:
            for path in saved:
                path.unlink()
            self.commit()
            self.grade(1, offline=True)
            self.grade(1)
        finally:
            for path, data in saved.items():
                path.write_bytes(data)
            self.commit()

    def test_new_oversize_blob(self):
        path = self.repo / GDS
        original = path.read_bytes()
        try:
            path.write_bytes(b"x" * 5_000_001)
            self.commit()
            self.grade(1, offline=True)
        finally:
            path.write_bytes(original)
            self.commit()

    def test_missing_and_corrupt(self):
        for sha in (self.gds, self.drc):
            data = self.broker.objects.pop(sha)
            try:
                self.grade(1)
                self.broker.objects[sha] = data[:-1] + b"!"
                self.grade(1)
            finally:
                self.broker.objects[sha] = data

    def test_custody(self):
        for directory in (PAR, DRC):
            for file, change in (
                ("artifact-verify.json", lambda r: r.update(mode="local")),
                ("artifact-verify.json", lambda r: r.update(entries=[])),
                ("artifact-verify.json", lambda r: r["entries"][0].update(status="absent")),
                ("artifact-verify.json", lambda r: r["entries"][0].update(name="other")),
                ("artifact-verify.json", lambda r: r["entries"][0].update(sha256="0"*64)),
                ("artifacts.json", lambda r: r["entries"][0].pop("media_type")),
                ("artifact-summary.json", lambda r: r.update(pdk={})),
                ("artifact-verify.json", None), ("artifacts.json", None), ("artifact-summary.json", None),
            ):
                path = self.repo / directory / file
                original = path.read_bytes()
                with self.subTest(directory=directory, file=file, change=change):
                    try:
                        if change:
                            doc = json.loads(original)
                            change(doc)
                            write(path, doc)
                        else:
                            path.unlink()
                        self.commit()
                        path.write_bytes(original)  # dirty repair must not rescue a broken commit
                        self.grade(1, offline=True)
                    finally:
                        path.write_bytes(original)
                        self.commit()


if __name__ == "__main__":
    unittest.main(verbosity=2)
