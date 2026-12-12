"""Resource server and manifest tests on generated fixtures (no Gravity data).

Run: python3 -m unittest discover -s tools/resource_server/tests -v
"""

from __future__ import annotations

import hashlib
import http.client
import json
import os
import shutil
import socket
import sys
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE.parent.parent / "assetgen"))

import manifest as manifest_mod  # noqa: E402
import server  # noqa: E402
from pngio import encode_png  # noqa: E402


def write_sheet(folder: Path, stem: str, color=(200, 10, 10)) -> None:
    w, h = 4, 2
    rgba = bytes(color + (255,)) * (w * h)
    (folder / f"{stem}.png").write_bytes(encode_png(w, h, rgba))
    meta = {"format": "rops-sprite-1", "cell": [2, 2], "origin": [1, 2], "columns": 2,
            "frame_count": 2, "actions": {"idle": {"delay_ms": 100, "dirs": [[0, 1]] * 8}}}
    (folder / f"{stem}.json").write_text(json.dumps(meta), encoding="utf-8")


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class ManifestTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.root = self.tmp / "build"
        (self.root / "sprites").mkdir(parents=True)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_lists_complete_pairs_with_checksums(self):
        write_sheet(self.root / "sprites", "job0_m_hair1")
        write_sheet(self.root / "sprites", "mob1002")
        (self.root / "sprites" / "job0_f_hair2.png").write_bytes(b"half a pair")
        manifest_mod.refresh(self.root, log=lambda *_: None)
        data = json.loads((self.root / "sprites" / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(sorted(data["resources"]), ["sprites/job0_m_hair1", "sprites/mob1002"])
        entry = data["resources"]["sprites/job0_m_hair1"]
        self.assertEqual(entry["type"], "character_sprite")
        self.assertEqual(data["resources"]["sprites/mob1002"]["type"], "monster_sprite")
        png = entry["files"][0]
        raw = (self.root / "sprites" / "job0_m_hair1.png").read_bytes()
        self.assertEqual(png["path"], "sprites/job0_m_hair1.png")
        self.assertEqual(png["size"], len(raw))
        self.assertEqual(png["sha256"], hashlib.sha256(raw).hexdigest())
        index = json.loads((self.root / "manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(index["categories"]["sprites"]["count"], 2)

    def test_version_changes_only_when_content_changes(self):
        write_sheet(self.root / "sprites", "job0_m_hair1")
        manifest_mod.refresh(self.root, log=lambda *_: None)
        v1 = json.loads((self.root / "sprites/manifest.json").read_text())["resources"]["sprites/job0_m_hair1"]["version"]
        manifest_mod.refresh(self.root, log=lambda *_: None)
        v2 = json.loads((self.root / "sprites/manifest.json").read_text())["resources"]["sprites/job0_m_hair1"]["version"]
        self.assertEqual(v1, v2)
        time.sleep(0.01)
        write_sheet(self.root / "sprites", "job0_m_hair1", color=(1, 2, 3))
        manifest_mod.refresh(self.root, log=lambda *_: None)
        v3 = json.loads((self.root / "sprites/manifest.json").read_text())["resources"]["sprites/job0_m_hair1"]["version"]
        self.assertNotEqual(v1, v3)

    def test_assetgen_manifest_command(self):
        write_sheet(self.root / "sprites", "job0_m_hair1")
        sys.path.insert(0, str(HERE.parent.parent / "assetgen"))
        import assetgen  # noqa: E402
        self.assertEqual(assetgen.main(["manifest", "--dir", str(self.root)]), 0)
        self.assertTrue((self.root / "manifest.json").exists())


class ServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import logging
        logging.getLogger().setLevel(logging.CRITICAL)
        cls.tmp = Path(tempfile.mkdtemp())
        cls.repo = cls.tmp / "repo"
        cls.root = cls.repo / "build"
        (cls.root / "sprites").mkdir(parents=True)
        write_sheet(cls.root / "sprites", "job0_m_hair1")
        write_sheet(cls.root / "sprites", "mob1002")
        (cls.repo / "secret.cfg").write_text("password = hunter2", encoding="utf-8")
        mdir = cls.root / "maps" / "prontera"
        mdir.mkdir(parents=True)
        cls.terrain = bytes(range(256)) * 40  # 10 KB
        (mdir / "terrain.glb").write_bytes(cls.terrain)
        (mdir / "walk.bin").write_bytes(b"RWLK" + bytes(16))
        (mdir / "map.json").write_text(json.dumps({"requires": ["models/rsm_abc"]}), encoding="utf-8")
        (cls.root / "models").mkdir()
        (cls.root / "models" / "rsm_abc.glb").write_bytes(b"glTF" + bytes(40))
        manifest_mod.refresh(cls.root, log=lambda *_: None)
        (cls.root / "sprites" / "notes.txt").write_text("not served", encoding="utf-8")
        cls.outside = cls.tmp / "outside.png"
        cls.outside.write_bytes(b"outside")
        try:
            os.symlink(cls.outside, cls.root / "sprites" / "escape.png")
            cls.has_symlink = True
        except (OSError, NotImplementedError):
            cls.has_symlink = False
        cls.port = free_port()
        cfg = server.Config(host="127.0.0.1", port=cls.port, root=str(cls.root), manifest_check_s=0,
                            max_connections=16, timeout=5)
        cls.httpd = server.serve(cfg)

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def get(self, path, headers=None, method="GET"):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.putrequest(method, path, skip_accept_encoding=True)
            for k, v in (headers or {}).items():
                conn.putheader(k, v)
            conn.endheaders()
            resp = conn.getresponse()
            return resp.status, dict(resp.getheaders()), resp.read()
        finally:
            conn.close()

    def test_health(self):
        status, headers, body = self.get("/health")
        self.assertEqual(status, 200)
        data = json.loads(body)
        self.assertEqual(data["status"], "ok")
        self.assertEqual(data["manifest"]["categories"]["sprites"], 2)

    def test_manifests(self):
        status, _, body = self.get("/manifest.json")
        self.assertEqual(status, 200)
        self.assertIn("sprites", json.loads(body)["categories"])
        status, headers, body = self.get("/sprites/manifest.json")
        self.assertEqual(status, 200)
        self.assertTrue(headers["Content-Type"].startswith("application/json"))
        self.assertIn("sprites/mob1002", json.loads(body)["resources"])

    def test_sprite_download_matches_checksum_and_etag(self):
        status, headers, body = self.get("/sprites/job0_m_hair1.png")
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "image/png")
        sha = hashlib.sha256(body).hexdigest()
        self.assertEqual(headers["X-Content-SHA256"], sha)
        status, _, body = self.get("/sprites/job0_m_hair1.png", {"If-None-Match": headers["ETag"]})
        self.assertEqual(status, 304)
        self.assertEqual(body, b"")
        status, headers, body = self.get("/sprites/job0_m_hair1.json", method="HEAD")
        self.assertEqual(status, 200)
        self.assertEqual(body, b"")
        self.assertGreater(int(headers["Content-Length"]), 0)

    def test_missing_resource(self):
        self.assertEqual(self.get("/sprites/job99_m_hair1.png")[0], 404)
        self.assertEqual(self.get("/maps/prontera.glb")[0], 404)

    def test_traversal_and_unapproved_files_are_refused(self):
        for path in ["/../secret.cfg", "/sprites/../../secret.cfg", "/sprites/%2e%2e%2fsecret.cfg",
                     "/sprites/..%5csecret.cfg", "/secret.cfg", "/build/sprites/mob1002.png",
                     "/sprites/notes.txt", "/sprites/.manifest_cache.json", "/.manifest_cache.json",
                     "/sprites//mob1002.png", "/sprites/a/b.png", "/raw_assets/data.grf",
                     "/sprites/mob1002.png%00.json", "/sprites/" + "a" * 600 + ".png"]:
            status, _, body = self.get(path)
            self.assertIn(status, (400, 403, 404, 414), path)
            self.assertNotIn(b"hunter2", body, path)

    @unittest.skipUnless(os.name != "nt", "symlink creation needs admin on Windows")
    def test_symlink_escape_is_refused(self):
        if not self.has_symlink:
            self.skipTest("no symlinks")
        self.assertEqual(self.get("/sprites/escape.png")[0], 403)

    def test_map_files_and_manifest(self):
        status, headers, body = self.get("/maps/prontera/terrain.glb")
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "model/gltf-binary")
        self.assertEqual(body, self.terrain)
        self.assertEqual(headers["X-Content-SHA256"], hashlib.sha256(self.terrain).hexdigest())
        man = json.loads(self.get("/maps/manifest.json")[2])
        entry = man["resources"]["maps/prontera"]
        self.assertEqual(entry["requires"], ["models/rsm_abc"])
        self.assertEqual(entry["bytes"], sum(f["size"] for f in entry["files"]))
        self.assertIn("models/rsm_abc", json.loads(self.get("/models/manifest.json")[2])["resources"])
        self.assertEqual(self.get("/models/rsm_abc.glb")[0], 200)
        self.assertEqual(self.get("/maps/prontera/walk.bin")[0], 200)

    def test_range_requests_resume_downloads(self):
        status, headers, body = self.get("/maps/prontera/terrain.glb", {"Range": "bytes=100-199"})
        self.assertEqual(status, 206)
        self.assertEqual(body, self.terrain[100:200])
        self.assertEqual(headers["Content-Range"], f"bytes 100-199/{len(self.terrain)}")
        status, _, body = self.get("/maps/prontera/terrain.glb", {"Range": "bytes=10000-"})
        self.assertEqual((status, body), (206, self.terrain[10000:]))
        status, _, body = self.get("/maps/prontera/terrain.glb", {"Range": "bytes=-5"})
        self.assertEqual((status, body), (206, self.terrain[-5:]))
        self.assertEqual(self.get("/maps/prontera/terrain.glb", {"Range": "bytes=99999-"})[0], 416)
        self.assertEqual(self.get("/maps/prontera/terrain.glb", {"Range": "items=1-2"})[0], 416)
        # a stale If-Range gets the whole file
        status, _, body = self.get("/maps/prontera/terrain.glb", {"Range": "bytes=0-9", "If-Range": '"old"'})
        self.assertEqual((status, len(body)), (200, len(self.terrain)))

    def test_map_paths_are_restricted(self):
        for path in ["/maps/prontera/../../secret.cfg", "/maps/../secret.cfg", "/maps/prontera/a/b.glb",
                     "/maps/Prontera/terrain.glb", "/maps/prontera/terrain.exe", "/maps/.hidden/terrain.glb",
                     "/models/sub/x.glb", "/sprites/prontera/x.png", "/maps/prontera/.terrain.glb"]:
            self.assertIn(self.get(path)[0], (400, 403, 404), path)

    @unittest.skipUnless(os.name != "nt", "symlink creation needs admin on Windows")
    def test_map_folder_symlink_escape_is_refused(self):
        outside = self.tmp / "outside_map"
        outside.mkdir(exist_ok=True)
        (outside / "terrain.glb").write_bytes(b"secret")
        link = self.root / "maps" / "evil"
        try:
            os.symlink(outside, link)
        except OSError:
            self.skipTest("no symlinks")
        try:
            self.assertEqual(self.get("/maps/evil/terrain.glb")[0], 403)
        finally:
            link.unlink()

    def test_only_get_and_head(self):
        self.assertEqual(self.get("/sprites/mob1002.png", method="POST")[0], 405)
        self.assertEqual(self.get("/sprites/mob1002.png", method="DELETE")[0], 405)

    def test_concurrent_requests(self):
        def fetch(_):
            return self.get("/sprites/mob1002.png")[0]
        with ThreadPoolExecutor(max_workers=12) as pool:
            results = list(pool.map(fetch, range(48)))
        self.assertTrue(all(r in (200, 503) for r in results))
        self.assertGreater(results.count(200), 24)

    def test_manifest_refresh_publishes_new_assets(self):
        write_sheet(self.root / "sprites", "job1_f_hair3")
        self.assertNotIn("sprites/job1_f_hair3",
                         json.loads(self.get("/sprites/manifest.json")[2])["resources"])
        manifest_mod.refresh(self.root, ["sprites"], log=lambda *_: None)
        self.httpd.store.check(force=True)
        body = json.loads(self.get("/sprites/manifest.json")[2])
        self.assertIn("sprites/job1_f_hair3", body["resources"])
        status, headers, data = self.get("/sprites/job1_f_hair3.png")
        self.assertEqual(status, 200)
        self.assertEqual(headers["X-Content-SHA256"], hashlib.sha256(data).hexdigest())


class ConfigTests(unittest.TestCase):
    def test_refuses_port_3338_and_public_http(self):
        tmp = Path(tempfile.mkdtemp())
        try:
            (tmp / "build").mkdir()
            self.assertIn("reserved", server.validate(server.Config(port=3338, root=str(tmp / "build"), host="127.0.0.1")))
            self.assertIn("plain HTTP", server.validate(server.Config(host="0.0.0.0", root=str(tmp / "build"))))
            self.assertIsNone(server.validate(server.Config(host="0.0.0.0", root=str(tmp / "build"), allow_http=True)))
            self.assertIsNone(server.validate(server.Config(host="127.0.0.1", root=str(tmp / "build"))))
            self.assertIn("go together", server.validate(server.Config(host="127.0.0.1", root=str(tmp / "build"), tls_cert="x")))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_missing_certificate_named_clearly(self):
        tmp = Path(tempfile.mkdtemp())
        try:
            (tmp / "build").mkdir()
            problem = server.validate(server.Config(host="0.0.0.0", root=str(tmp / "build"),
                                                    tls_cert=str(tmp / "nope-chain.pem"), tls_key=str(tmp / "nope-key.pem")))
            self.assertIn("tls_cert file not found", problem)
            self.assertIn("nope-chain.pem", problem)
            self.assertNotIn("port", problem)
            (tmp / "chain.pem").write_text("x", encoding="ascii")
            problem = server.validate(server.Config(host="0.0.0.0", root=str(tmp / "build"),
                                                    tls_cert=str(tmp / "chain.pem"), tls_key=str(tmp / "nope-key.pem")))
            self.assertIn("tls_key file not found", problem)
            # empty strings (the HTTP test setup in config.json) mean no TLS
            self.assertIsNone(server.validate(server.Config(host="0.0.0.0", root=str(tmp / "build"),
                                                            tls_cert="", tls_key="", allow_http=True)))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_port_in_use_reported_as_port_problem(self):
        tmp = Path(tempfile.mkdtemp())
        blocker = socket.socket()
        try:
            (tmp / "build" / "sprites").mkdir(parents=True)
            blocker.bind(("127.0.0.1", 0))
            blocker.listen(1)
            port = blocker.getsockname()[1]
            with self.assertLogs("ResourceServer", level="ERROR") as logs:
                code = server.main(["--root", str(tmp / "build"), "--host", "127.0.0.1", "--port", str(port)])
            self.assertEqual(code, 1)
            self.assertIn("already in use", "\n".join(logs.output))
        finally:
            blocker.close()
            shutil.rmtree(tmp, ignore_errors=True)

    def test_default_port_is_7338(self):
        self.assertEqual(server.load_config([]).port, 7338)


if __name__ == "__main__":
    unittest.main()
