"""Resource manifests for the files the app downloads from tools/resource_server.

Python 3.8+ standard library only (same as the rest of assetgen).

Layout under the resource root (normally build/):

    build/manifest.json            index: one line per category, with its manifest's checksum
    build/sprites/manifest.json    every complete sprite pair (PNG + JSON) with size and SHA-256

A sheet is listed only when both its .png and its .json exist, so a half-written pair is never
published. Checksums are cached in build/.manifest_cache.json by (size, mtime), so a refresh only
hashes files that changed. Every manifest is written to a temporary file and moved into place
with os.replace, so a reader (the resource server or a client) never sees a half-written one.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import time
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

SCHEMA_VERSION = 1
MANIFEST_NAME = "manifest.json"
CACHE_NAME = ".manifest_cache.json"

# Categories the server may publish. Only sprites have a generator today; the others are
# reserved so maps, models and textures can be added without changing the protocol.
CATEGORIES = ("sprites", "maps", "models", "textures")
PAIR_CATEGORIES = {"sprites": (".png", ".json")}

# One safe file name: letters, digits, _ and -, then one extension. No dots elsewhere, no folders.
STEM_RE = re.compile(r"^[A-Za-z0-9_-]{1,96}$")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fp:
        for chunk in iter(lambda: fp.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def sprite_type(stem: str) -> str:
    if stem.startswith("job"):
        return "character_sprite"
    if stem.startswith("mob"):
        return "monster_sprite"
    if stem.startswith("npc"):
        return "npc_sprite"
    return "sprite"


def atomic_write_json(path: Path, data) -> None:
    """Writes JSON next to path and renames it over path (atomic on NTFS and POSIX)."""
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True), encoding="utf-8")
    os.replace(tmp, path)


class _HashCache:
    def __init__(self, root: Path):
        self.path = root / CACHE_NAME
        self.entries: Dict[str, list] = {}
        self.hashed = 0
        try:
            loaded = json.loads(self.path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                self.entries = loaded
        except (OSError, ValueError):
            pass

    def digest(self, rel: str, path: Path) -> Tuple[int, str]:
        st = path.stat()
        hit = self.entries.get(rel)
        if isinstance(hit, list) and len(hit) == 3 and hit[0] == st.st_size and hit[1] == st.st_mtime_ns:
            return st.st_size, hit[2]
        digest = sha256_file(path)
        self.hashed += 1
        self.entries[rel] = [st.st_size, st.st_mtime_ns, digest]
        return st.st_size, digest

    def save(self, keep: Iterable[str]) -> None:
        keep = set(keep)
        self.entries = {k: v for k, v in self.entries.items() if k in keep}
        atomic_write_json(self.path, self.entries)


def _build_maps(root: Path, cache: _HashCache) -> Tuple[dict, List[str]]:
    """maps/<name>/ folders: one resource per complete map (it has map.json), with every file in it
    and the shared models it needs ("requires", from map.json)."""
    folder = root / "maps"
    resources: Dict[str, dict] = {}
    incomplete: List[str] = []
    for sub in sorted(folder.iterdir()):
        if not sub.is_dir() or sub.is_symlink() or sub.name.startswith(".") or not STEM_RE.match(sub.name):
            continue
        meta_path = sub / "map.json"
        if not meta_path.is_file():
            incomplete.append(sub.name)
            continue
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            incomplete.append(sub.name)
            continue
        listed = []
        combined = hashlib.sha256()
        total = 0
        for f in sorted(sub.iterdir()):
            stem, ext = os.path.splitext(f.name)
            if not f.is_file() or f.is_symlink() or f.name.startswith(".") or not STEM_RE.match(stem):
                continue
            rel = f"maps/{sub.name}/{f.name}"
            size, digest = cache.digest(rel, f)
            listed.append({"path": rel, "size": size, "sha256": digest})
            combined.update(digest.encode("ascii"))
            total += size
        resources[f"maps/{sub.name}"] = {
            "type": "map", "version": combined.hexdigest()[:16], "files": listed, "bytes": total,
            "requires": [str(r) for r in meta.get("requires", [])],
            "coord_version": meta.get("coord_version"), "walk_version": meta.get("walk_version"),
        }
    return {"schema_version": SCHEMA_VERSION, "category": "maps", "resources": resources}, incomplete


def build_category(root: Path, category: str, cache: _HashCache) -> Tuple[dict, List[str]]:
    """Manifest dict for one category folder, plus the stems skipped as incomplete."""
    folder = root / category
    resources: Dict[str, dict] = {}
    incomplete: List[str] = []
    if not folder.is_dir():
        return {"schema_version": SCHEMA_VERSION, "category": category, "resources": resources}, incomplete
    if category == "maps":
        return _build_maps(root, cache)
    exts = PAIR_CATEGORIES.get(category)
    by_stem: Dict[str, Dict[str, Path]] = {}
    for entry in folder.iterdir():
        if not entry.is_file() or entry.is_symlink() or entry.name.startswith("."):
            continue
        stem, ext = os.path.splitext(entry.name)
        if entry.name == MANIFEST_NAME or not STEM_RE.match(stem):
            continue
        if exts is not None and ext.lower() not in exts:
            continue
        by_stem.setdefault(stem, {})[ext.lower()] = entry
    for stem in sorted(by_stem):
        files = by_stem[stem]
        if exts is not None and any(e not in files for e in exts):
            incomplete.append(stem)
            continue
        listed = []
        combined = hashlib.sha256()
        for ext in (exts or sorted(files)):
            rel = f"{category}/{files[ext].name}"
            size, digest = cache.digest(rel, files[ext])
            listed.append({"path": rel, "size": size, "sha256": digest})
            combined.update(digest.encode("ascii"))
        resources[f"{category}/{stem}"] = {
            "type": sprite_type(stem) if category == "sprites" else category.rstrip("s"),
            "bytes": sum(f["size"] for f in listed),
            "version": combined.hexdigest()[:16],
            "files": listed,
        }
    return {"schema_version": SCHEMA_VERSION, "category": category, "resources": resources}, incomplete


def refresh(root: Path, categories: Optional[Iterable[str]] = None, log=print) -> dict:
    """Rebuilds the category manifests and the root index under root. Returns the index."""
    root = Path(root)
    root.mkdir(parents=True, exist_ok=True)
    cats = [c for c in (categories or CATEGORIES) if c in CATEGORIES]
    cache = _HashCache(root)
    index = {"schema_version": SCHEMA_VERSION, "generated_at": int(time.time()), "categories": {}}
    for category in cats:
        folder = root / category
        if not folder.is_dir():
            continue
        data, incomplete = build_category(root, category, cache)
        path = folder / MANIFEST_NAME
        atomic_write_json(path, data)
        index["categories"][category] = {
            "manifest": f"{category}/{MANIFEST_NAME}",
            "sha256": sha256_file(path),
            "count": len(data["resources"]),
        }
        if incomplete:
            log(f"manifest: {len(incomplete)} incomplete pair(s) in {category}/ left out: "
                + ", ".join(incomplete[:10]) + (" ..." if len(incomplete) > 10 else ""))
        log(f"manifest: {category}/{MANIFEST_NAME} lists {len(data['resources'])} resource(s)")
    keep = [f["path"] for c in cats if (root / c / MANIFEST_NAME).exists()
            for r in json.loads((root / c / MANIFEST_NAME).read_text(encoding="utf-8"))["resources"].values()
            for f in r["files"]]
    cache.save(keep)
    atomic_write_json(root / MANIFEST_NAME, index)
    log(f"manifest: {root / MANIFEST_NAME} written ({cache.hashed} file(s) hashed)")
    return index
