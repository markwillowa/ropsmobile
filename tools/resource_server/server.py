#!/usr/bin/env python3
"""ROPS resource server: serves the generated assets in build/ to the app over HTTP(S).

Runs next to the rAthena servers on the EC2 instance (default TCP 7338). Python 3.8+ standard
library only, like tools/assetgen. It serves files read-only from an allow-list of category
folders under the resource root, so the repository, raw_assets/, the GRFs and any config file
are never reachable.

    GET /health                          {"status": "ok", ...}
    GET /status                          health plus counters
    GET /manifest.json                   index of the category manifests
    GET /<category>/manifest.json        e.g. /sprites/manifest.json
    GET /<category>/<name>.<ext>         e.g. /sprites/job0_m_hair1.png, /models/rsm_<id>.glb
    GET /maps/<map>/<name>.<ext>         e.g. /maps/prontera/terrain.glb (one folder per map)

Files can be fetched in parts with a Range header (one byte range), to resume a large download.

Examples:
    # production (HTTPS, public)
    python tools/resource_server/server.py --root build --tls-cert C:\\rops-tls\\fullchain.pem --tls-key C:\\rops-tls\\privkey.pem
    # local development (plain HTTP on this machine only)
    python tools/resource_server/server.py --root build --host 127.0.0.1 --allow-http
"""

from __future__ import annotations

import argparse
import email.utils
import errno
import json
import logging
import logging.handlers
import os
import re
import signal
import socket
import ssl
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Dict, Optional, Tuple
from urllib.parse import unquote, urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "assetgen"))

import manifest as manifest_mod  # noqa: E402

VERSION = "1.0.0"
DEFAULT_PORT = 7338
FORBIDDEN_PORTS = {3338}
CONTENT_TYPES = {
    ".png": "image/png",
    ".json": "application/json; charset=utf-8",
    ".glb": "model/gltf-binary",
    ".bin": "application/octet-stream",
}
# category -> extensions it may serve. Sprites are the only category generated today.
ALLOWED = {
    "sprites": {".png", ".json"},
    "maps": {".json", ".glb", ".png", ".bin"},
    "models": {".glb", ".json"},
    "textures": {".png", ".json"},
}
NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,96}\.[a-z0-9]{1,8}$")
MAP_RE = re.compile(r"^[a-z0-9_@-]{1,40}$")
RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")
MAX_URL = 512
CHUNK = 64 * 1024

log = logging.getLogger("ResourceServer")


class Config:
    def __init__(self, **kw):
        self.host: str = kw.get("host", "0.0.0.0")
        self.port: int = int(kw.get("port", DEFAULT_PORT))
        self.root: Path = Path(kw.get("root", "build")).resolve()
        self.tls_cert: Optional[str] = kw.get("tls_cert") or None
        self.tls_key: Optional[str] = kw.get("tls_key") or None
        self.allow_http: bool = bool(kw.get("allow_http", False))
        self.max_connections: int = int(kw.get("max_connections", 64))
        self.timeout: float = float(kw.get("timeout", 30))
        self.manifest_check_s: float = float(kw.get("manifest_check_s", 5))
        self.build_manifest: bool = bool(kw.get("build_manifest", True))
        self.log_file: Optional[str] = kw.get("log_file") or None
        self.stop_file: Optional[str] = kw.get("stop_file") or None
        self.pid_file: Optional[str] = kw.get("pid_file") or None


def _is_loopback(host: str) -> bool:
    return host in ("127.0.0.1", "::1", "localhost") or host.startswith("127.")


class ManifestStore:
    """Keeps the parsed manifests in memory and reloads one when its file changes on disk.

    Checksums come from the manifest written by assetgen, so no file is hashed per request.
    """

    def __init__(self, root: Path, check_every: float):
        self.root = root
        self.check_every = check_every
        self._lock = threading.Lock()
        self._mtimes: Dict[str, int] = {}
        self._etags: Dict[str, str] = {}   # "sprites/x.png" -> sha256
        self._index: dict = {}
        self._last_check = 0.0
        self.loaded_at = 0.0

    def _reload(self) -> None:
        etags: Dict[str, str] = {}
        mtimes: Dict[str, int] = {}
        index = {}
        index_path = self.root / manifest_mod.MANIFEST_NAME
        try:
            mtimes[str(index_path)] = index_path.stat().st_mtime_ns
            index = json.loads(index_path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            log.warning("manifest index unreadable (%s): %s", index_path, exc)
        for category in ALLOWED:
            path = self.root / category / manifest_mod.MANIFEST_NAME
            if not path.exists():
                continue
            try:
                mtimes[str(path)] = path.stat().st_mtime_ns
                data = json.loads(path.read_text(encoding="utf-8"))
                for res in data.get("resources", {}).values():
                    for f in res.get("files", []):
                        etags[str(f["path"])] = str(f["sha256"])
            except (OSError, ValueError, KeyError, TypeError) as exc:
                log.warning("manifest %s unreadable: %s", path, exc)
        self._etags, self._mtimes, self._index = etags, mtimes, index
        self.loaded_at = time.time()
        log.info("Manifest loaded: %d file(s) in %d categor(ies)", len(etags), len(index.get("categories", {})))

    def _changed(self) -> bool:
        paths = [self.root / manifest_mod.MANIFEST_NAME] + [self.root / c / manifest_mod.MANIFEST_NAME for c in ALLOWED]
        seen = {}
        for p in paths:
            try:
                seen[str(p)] = p.stat().st_mtime_ns
            except OSError:
                pass
        return seen != self._mtimes

    def check(self, force: bool = False) -> None:
        now = time.monotonic()
        with self._lock:
            if not force and now - self._last_check < self.check_every:
                return
            self._last_check = now
            if force or self._changed():
                self._reload()

    def etag(self, rel: str) -> Optional[str]:
        self.check()
        return self._etags.get(rel)

    def summary(self) -> dict:
        self.check()
        cats = self._index.get("categories", {})
        return {"files": len(self._etags), "categories": {k: v.get("count", 0) for k, v in cats.items()},
                "generated_at": self._index.get("generated_at")}


class ResourceServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = False  # never share 7338 with another process on Windows
    request_queue_size = 64

    def __init__(self, cfg: Config, store: ManifestStore):
        self.cfg = cfg
        self.store = store
        self.slots = threading.BoundedSemaphore(cfg.max_connections)
        self.started = time.time()
        self.counters = {"requests": 0, "bytes": 0, "errors": 0, "rejected": 0}
        self.counter_lock = threading.Lock()
        self.tls = None
        family = socket.AF_INET6 if ":" in cfg.host else socket.AF_INET
        self.address_family = family
        super().__init__((cfg.host, cfg.port), Handler)
        if cfg.tls_cert:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.minimum_version = ssl.TLSVersion.TLSv1_2
            ctx.load_cert_chain(cfg.tls_cert, cfg.tls_key)
            self.tls = ctx

    def get_request(self):
        sock, addr = super().get_request()
        sock.settimeout(self.cfg.timeout)
        if self.tls is not None:
            # The handshake runs in the handler thread (do_handshake_on_connect) so a slow
            # client cannot block the accept loop.
            sock = self.tls.wrap_socket(sock, server_side=True, do_handshake_on_connect=False)
        return sock, addr

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            with self.counter_lock:
                self.counters["rejected"] += 1
            try:
                if self.tls is None:
                    request.sendall(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\nRetry-After: 2\r\n\r\n")
            except OSError:
                pass
            self.shutdown_request(request)
            return
        super().process_request(request, client_address)

    def process_request_thread(self, request, client_address):
        try:
            if self.tls is not None:
                try:
                    request.do_handshake()
                except (ssl.SSLError, OSError) as exc:
                    log.info("TLS handshake failed from %s: %s", client_address[0], exc)
                    self.shutdown_request(request)
                    return
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def count(self, key: str, n: int = 1) -> None:
        with self.counter_lock:
            self.counters[key] += n


class Handler(BaseHTTPRequestHandler):
    server_version = "ROPSResource/" + VERSION
    sys_version = ""
    protocol_version = "HTTP/1.1"

    # Silence the default stderr line; access is logged in _done.
    def log_message(self, fmt, *args):  # noqa: N802
        pass

    def _done(self, status: int, size: int = 0) -> None:
        log.info('%s "%s %s" %d %d', self.client_address[0], self.command, self.path[:MAX_URL], status, size)
        self.server.count("requests")
        if status >= 400:
            self.server.count("errors")
        self.server.count("bytes", size)

    def _send_json(self, status: int, body: dict, head_only: bool = False) -> None:
        data = json.dumps(body).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if not head_only:
            self.wfile.write(data)
        self._done(status, len(data))

    def _error(self, status: int, message: str, head_only: bool = False) -> None:
        self.close_connection = True
        self._send_json(status, {"error": message}, head_only)

    def do_GET(self):  # noqa: N802
        self._handle(head_only=False)

    def do_HEAD(self):  # noqa: N802
        self._handle(head_only=True)

    def _method_not_allowed(self):
        self.close_connection = True
        self.send_response(HTTPStatus.METHOD_NOT_ALLOWED)
        self.send_header("Allow", "GET, HEAD")
        self.send_header("Content-Length", "0")
        self.end_headers()
        self._done(405)

    do_POST = do_PUT = do_DELETE = do_PATCH = do_OPTIONS = _method_not_allowed  # noqa: N815

    def _handle(self, head_only: bool) -> None:
        if len(self.path) > MAX_URL:
            return self._error(414, "url too long", head_only)
        path = urlsplit(self.path).path
        if path == "/health":
            return self._send_json(200, {"status": "ok", "version": VERSION,
                                         "uptime_s": int(time.time() - self.server.started),
                                         "tls": self.server.tls is not None,
                                         "manifest": self.server.store.summary()}, head_only)
        if path == "/status":
            with self.server.counter_lock:
                counters = dict(self.server.counters)
            return self._send_json(200, {"status": "ok", "version": VERSION,
                                         "uptime_s": int(time.time() - self.server.started),
                                         "counters": counters,
                                         "manifest": self.server.store.summary()}, head_only)
        resolved = self._resolve(path)
        if isinstance(resolved, tuple) and isinstance(resolved[0], int):
            return self._error(resolved[0], resolved[1], head_only)
        file_path, rel = resolved
        self._send_file(file_path, rel, head_only)

    def _resolve(self, url_path: str):
        """Maps /<category>/<name> onto a file inside root/<category>, or (status, reason)."""
        if "%" in url_path:
            decoded = unquote(url_path)
            if decoded != url_path:
                return 400, "encoded characters are not allowed"
        if "\\" in url_path or "\x00" in url_path or "//" in url_path:
            return 400, "malformed path"
        if url_path == "/manifest.json":
            rel = manifest_mod.MANIFEST_NAME
            return self._inside(self.server.cfg.root, rel, rel)
        parts = url_path.split("/")
        if len(parts) == 4 and parts[0] == "" and parts[1] == "maps":
            # /maps/<map>/<file>: one folder level, only under maps/
            map_name, name = parts[2], parts[3]
            if not MAP_RE.match(map_name) or not NAME_RE.match(name) or name.startswith("."):
                return 400, "bad resource name"
            if os.path.splitext(name)[1].lower() not in ALLOWED["maps"]:
                return 404, "not found"
            map_dir = self.server.cfg.root / "maps" / map_name
            try:
                if map_dir.resolve(strict=True).parent != (self.server.cfg.root / "maps").resolve(strict=True):
                    return 403, "forbidden"
            except (OSError, RuntimeError):
                return 404, "not found"
            return self._inside(map_dir, name, f"maps/{map_name}/{name}")
        if len(parts) != 3 or parts[0] != "":
            return 404, "not found"
        category, name = parts[1], parts[2]
        if category not in ALLOWED:
            return 404, "not found"
        if not NAME_RE.match(name) or name.startswith("."):
            return 400, "bad resource name"
        ext = os.path.splitext(name)[1].lower()
        if name != manifest_mod.MANIFEST_NAME and ext not in ALLOWED[category]:
            return 404, "not found"
        return self._inside(self.server.cfg.root / category, name, f"{category}/{name}")

    def _inside(self, folder: Path, name: str, rel: str):
        candidate = folder / name
        try:
            real = candidate.resolve(strict=True)
            base = folder.resolve(strict=True)
        except (OSError, RuntimeError):
            return 404, "not found"
        # Symlinks and junctions that lead outside the category folder are refused.
        if real.parent != base or not real.is_file():
            return 403, "forbidden"
        return real, rel

    def _send_file(self, path: Path, rel: str, head_only: bool) -> None:
        ext = path.suffix.lower()
        try:
            st = path.stat()
            fp = open(path, "rb")
        except OSError:
            return self._error(404, "not found", head_only)
        with fp:
            sha = None if rel.endswith(manifest_mod.MANIFEST_NAME) else self.server.store.etag(rel)
            etag = f'"{sha}"' if sha else f'"{st.st_size:x}-{st.st_mtime_ns:x}"'
            if self.headers.get("If-None-Match") == etag:
                self.send_response(304)
                self.send_header("ETag", etag)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return self._done(304)
            start, length, status = 0, st.st_size, 200
            rng = self.headers.get("Range")
            if rng and (self.headers.get("If-Range") in (None, etag)):
                m = RANGE_RE.match(rng.strip())
                if not m or (not m.group(1) and not m.group(2)):
                    return self._error(416, "bad range", head_only)
                if m.group(1):
                    start = int(m.group(1))
                    end = int(m.group(2)) if m.group(2) else st.st_size - 1
                else:  # suffix: the last N bytes
                    start = max(st.st_size - int(m.group(2)), 0)
                    end = st.st_size - 1
                end = min(end, st.st_size - 1)
                if start >= st.st_size or end < start:
                    self.close_connection = True
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{st.st_size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return self._done(416)
                length, status = end - start + 1, 206
                fp.seek(start)
            self.send_response(status)
            self.send_header("Content-Type", CONTENT_TYPES.get(ext, "application/octet-stream"))
            self.send_header("Content-Length", str(length))
            self.send_header("Accept-Ranges", "bytes")
            if status == 206:
                self.send_header("Content-Range", f"bytes {start}-{start + length - 1}/{st.st_size}")
            self.send_header("ETag", etag)
            if sha:
                self.send_header("X-Content-SHA256", sha)
            self.send_header("Last-Modified", email.utils.formatdate(st.st_mtime, usegmt=True))
            # Manifests change; sheets are checked against the manifest by the client anyway.
            self.send_header("Cache-Control", "no-cache" if rel.endswith(manifest_mod.MANIFEST_NAME) else "max-age=3600")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            sent = 0
            if not head_only:
                while sent < length:
                    chunk = fp.read(min(CHUNK, length - sent))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    sent += len(chunk)
            self._done(status, sent)


def _setup_logging(log_file: Optional[str]) -> None:
    fmt = logging.Formatter("%(asctime)s [%(name)s] %(levelname)s %(message)s")
    root = logging.getLogger()
    root.setLevel(logging.INFO)
    out = logging.StreamHandler(sys.stdout)
    out.setFormatter(fmt)
    root.addHandler(out)
    if log_file:
        Path(log_file).parent.mkdir(parents=True, exist_ok=True)
        fh = logging.handlers.RotatingFileHandler(log_file, maxBytes=5 * 1024 * 1024, backupCount=5, encoding="utf-8")
        fh.setFormatter(fmt)
        root.addHandler(fh)


def load_config(argv=None) -> Config:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", help="JSON file with any of the options below (see config.example.json)")
    ap.add_argument("--host", help="bind address (default 0.0.0.0, env RESOURCE_HOST)")
    ap.add_argument("--port", type=int, help=f"TCP port (default {DEFAULT_PORT}, env RESOURCE_PORT)")
    ap.add_argument("--root", help="resource root holding sprites/ (default build, env RESOURCE_ROOT)")
    ap.add_argument("--tls-cert", help="PEM certificate chain (fullchain)")
    ap.add_argument("--tls-key", help="PEM private key")
    ap.add_argument("--allow-http", action="store_true",
                    help="serve plain HTTP on a non-loopback address (development only)")
    ap.add_argument("--max-connections", type=int)
    ap.add_argument("--timeout", type=float, help="per-connection socket timeout in seconds")
    ap.add_argument("--no-build-manifest", action="store_true",
                    help="do not generate manifests at start-up when they are missing")
    ap.add_argument("--log-file")
    ap.add_argument("--stop-file", help="the server stops gracefully when this file appears (stop.ps1)")
    ap.add_argument("--pid-file")
    args = ap.parse_args(argv)

    values: dict = {}
    if args.config:
        values.update(json.loads(Path(args.config).read_text(encoding="utf-8")))
    env = {"host": "RESOURCE_HOST", "port": "RESOURCE_PORT", "root": "RESOURCE_ROOT"}
    for key, var in env.items():
        if os.environ.get(var):
            values[key] = os.environ[var]
    for key in ("host", "port", "root", "tls_cert", "tls_key", "max_connections", "timeout",
                "log_file", "stop_file", "pid_file"):
        v = getattr(args, key)
        if v is not None:
            values[key] = v
    if args.allow_http:
        values["allow_http"] = True
    if args.no_build_manifest:
        values["build_manifest"] = False
    return Config(**values)


def validate(cfg: Config) -> Optional[str]:
    if cfg.port in FORBIDDEN_PORTS:
        return f"port {cfg.port} is reserved; use another (default {DEFAULT_PORT})"
    if not (1 <= cfg.port <= 65535):
        return f"port {cfg.port} is out of range"
    if bool(cfg.tls_cert) != bool(cfg.tls_key):
        return "--tls-cert and --tls-key go together"
    for label, path in (("tls_cert", cfg.tls_cert), ("tls_key", cfg.tls_key)):
        if path and not Path(path).is_file():
            return (f"{label} file not found: {path} (get the certificate first, README 12.4, or for a "
                    f"plain-HTTP test set tls_cert and tls_key to \"\" and allow_http to true)")
    if not cfg.tls_cert and not cfg.allow_http and not _is_loopback(cfg.host):
        return ("refusing plain HTTP on a public address: pass --tls-cert/--tls-key, "
                "or --allow-http for a development test you control")
    if not cfg.root.is_dir():
        return f"resource root {cfg.root} does not exist (run assetgen first)"
    for forbidden in ("raw_assets", "rathena", "config", "tools", "scripts"):
        if cfg.root.name == forbidden:
            return f"resource root must be the generated build folder, not {forbidden}/"
    return None


def serve(cfg: Config, ready: Optional[threading.Event] = None) -> ResourceServer:
    """Starts the server in a background thread and returns it (used by tests and main)."""
    store = ManifestStore(cfg.root, cfg.manifest_check_s)
    index = cfg.root / manifest_mod.MANIFEST_NAME
    if cfg.build_manifest and not index.exists():
        log.info("No manifest yet, generating one")
        manifest_mod.refresh(cfg.root, log=log.info)
    store.check(force=True)
    httpd = ResourceServer(cfg, store)
    t = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.5}, daemon=True)
    t.start()
    if ready is not None:
        ready.set()
    return httpd


def main(argv=None) -> int:
    cfg = load_config(argv)
    _setup_logging(cfg.log_file)
    problem = validate(cfg)
    if problem:
        log.error(problem)
        return 2
    try:
        httpd = serve(cfg)
    except ssl.SSLError as exc:
        log.error("TLS certificate or key could not be loaded (wrong format, or the key does not match "
                  "the certificate): %s", exc)
        return 1
    except OSError as exc:
        if exc.errno in (errno.EADDRINUSE, 10048) or getattr(exc, "winerror", None) == 10048:
            log.error("cannot listen on %s:%d: the port is already in use (Get-NetTCPConnection -LocalPort %d)",
                      cfg.host, cfg.port, cfg.port)
        elif exc.errno in (errno.EACCES, 10013) or getattr(exc, "winerror", None) == 10013:
            log.error("cannot listen on %s:%d: access denied (port reserved by Windows or blocked)", cfg.host, cfg.port)
        elif exc.filename:
            log.error("file not found or unreadable: %s (%s)", exc.filename, exc.strerror)
        else:
            log.error("cannot start on %s:%d: %s", cfg.host, cfg.port, exc)
        return 1
    scheme = "https" if httpd.tls else "http"
    log.info("Listening on %s://%s:%d", scheme, cfg.host, cfg.port)
    log.info("Resource root: %s", cfg.root)
    if cfg.pid_file:
        Path(cfg.pid_file).write_text(str(os.getpid()), encoding="ascii")

    stop = threading.Event()

    def _on_signal(signum, _frame):
        log.info("Signal %s received, shutting down", signum)
        stop.set()

    for name in ("SIGINT", "SIGTERM", "SIGBREAK"):
        if hasattr(signal, name):
            signal.signal(getattr(signal, name), _on_signal)

    stop_file = Path(cfg.stop_file) if cfg.stop_file else None
    if stop_file is not None and stop_file.exists():
        stop_file.unlink()
    try:
        while not stop.wait(1.0):
            if stop_file is not None and stop_file.exists():
                log.info("Stop file found, shutting down")
                break
            httpd.store.check()
    finally:
        httpd.shutdown()
        httpd.server_close()
        if stop_file is not None and stop_file.exists():
            stop_file.unlink()
        if cfg.pid_file and Path(cfg.pid_file).exists():
            Path(cfg.pid_file).unlink()
        log.info("Stopped")
    return 0


if __name__ == "__main__":
    sys.exit(main())
