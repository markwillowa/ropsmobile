"""Builds one map for the app from the RO client:

    <out>/maps/<map>/terrain.glb      textured ground, cliffs and walls (lighting baked into colours)
    <out>/maps/<map>/walk.bin         GAT cells: type + 4 corner heights (Godot units, up)
    <out>/maps/<map>/objects.json     model instances: shared model id + Godot transform
    <out>/maps/<map>/environment.json lighting, water, ground bounds, RSW lights/sounds/effects
    <out>/maps/<map>/minimap.png      walkability picture (north up)
    <out>/maps/<map>/map.json         summary: sizes, versions, required models, what was missing
    <out>/models/<id>.glb             one per RSM model, shared by every map that uses it

A map is written into maps/.<map>.building and swapped in only when complete, so the resource
server never publishes a half-built map.
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import struct
import sys
import time
from pathlib import Path
from typing import Dict, List, Optional

from . import coords
from .binreader import FormatError, UnsupportedVersion
from .gat import WALKABLE_TYPES, WATER_TYPES, Gat, parse_gat
from .glb import GlbBuilder
from .gnd import Gnd, parse_gnd
from .rsm import bake, parse_rsm
from .rsw import Rsw, parse_rsw
from .textures import TextureError, decode, downscale

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from pngio import encode_png  # noqa: E402

WALK_MAGIC = b"RWLK"
WALK_VERSION = 1
LIGHT_SAMPLES = (9, 13, 41, 45)  # lightmap pixels near corners 0..3 (roBrowser Ground.js)


def safe_map_name(name: str) -> str:
    name = name.strip().lower()
    if name.endswith((".gat", ".rsw", ".gnd")):
        name = name[:-4]
    if not name or len(name) > 40 or any(not (c.isalnum() or c in "_-@") for c in name) or name.startswith("."):
        raise ValueError(f"bad map name {name!r}")
    return name


def model_id(filename: str) -> str:
    key = filename.replace("/", "\\").lower().encode("utf-8")
    return "rsm_" + hashlib.sha1(key).hexdigest()[:16]


class Textures:
    """Decodes each client texture once per run; PNG bytes + whether it has transparency."""

    def __init__(self, fs, max_size: int):
        self.fs = fs
        self.max_size = max_size
        self.cache: Dict[str, Optional[tuple]] = {}
        self.missing: List[str] = []

    def get(self, name: str) -> Optional[tuple]:
        key = name.replace("/", "\\").lower()
        if key in self.cache:
            return self.cache[key]
        result = None
        try:
            data = self.fs.read("data\\texture\\" + name)
            w, h, rgba, transparent = decode(name, data)
            w, h, rgba = downscale(w, h, rgba, self.max_size)
            result = (encode_png(w, h, rgba), transparent)
        except KeyError:
            self.missing.append(f"data\\texture\\{name} (not in the client)")
        except TextureError as exc:
            self.missing.append(f"data\\texture\\{name} ({exc})")
        self.cache[key] = result
        return result


def _material(glb: GlbBuilder, textures: Textures, name: str, unlit: bool, alpha: float = 1.0) -> int:
    tex = textures.get(name) if name else None
    if tex is None:
        return glb.add_material(f"missing:{name}", None, "OPAQUE", True, unlit, alpha)
    png, transparent = tex
    mode = "BLEND" if alpha < 0.999 else ("MASK" if transparent else "OPAQUE")
    return glb.add_material(name, glb.add_image_png(png), mode, True, unlit, alpha)


def _light_color(gnd: Gnd, tile, corner: Optional[int]) -> tuple:
    """Baked light for a vertex: lightmap shadow + colour (roBrowser createLightingData's formula)
    times the tile colour. corner None = the average of the four samples (walls)."""
    lm = gnd.lightmap(tile.light)
    if lm is None:
        rgb = [1.0, 1.0, 1.0]
    else:
        shadow, color = lm
        picks = LIGHT_SAMPLES if corner is None else (LIGHT_SAMPLES[corner],)
        s = sum(shadow[p] for p in picks) / len(picks) / 255.0
        rgb = [sum(color[p * 3 + c] for p in picks) / len(picks) * 0.0078125 + s for c in range(3)]
        top = max(rgb)
        if top > 1.0:
            rgb = [v / top for v in rgb]
    tr, tg, tb, _ = tile.color
    return (rgb[0] * tr / 255.0, rgb[1] * tg / 255.0, rgb[2] * tb / 255.0, 1.0)


def build_terrain(gnd: Gnd, textures: Textures) -> GlbBuilder:
    groups: Dict[int, dict] = {}

    def add(tex: int, verts, uvs, cols):
        g = groups.setdefault(tex, {"positions": [], "uvs": [], "colors": []})
        g["positions"].extend(coords.to_godot(v) for v in verts)
        g["uvs"].extend(uvs)
        g["colors"].extend(cols)

    w, h = gnd.width, gnd.height
    for y in range(h):
        for x in range(w):
            cell = gnd.surfaces[x + y * w]
            ha = cell.heights
            if cell.tile_up > -1:
                t = gnd.tiles[cell.tile_up]
                c = [(x * 2, ha[0], y * 2), ((x + 1) * 2, ha[1], y * 2), (x * 2, ha[2], (y + 1) * 2), ((x + 1) * 2, ha[3], (y + 1) * 2)]
                uv = [(t.u[0], t.v[0]), (t.u[1], t.v[1]), (t.u[2], t.v[2]), (t.u[3], t.v[3])]
                col = [_light_color(gnd, t, k) for k in range(4)]
                order = (0, 1, 3, 3, 2, 0)
                add(t.texture, [c[i] for i in order], [uv[i] for i in order], [col[i] for i in order])
            if cell.tile_front > -1 and y + 1 < h:
                t = gnd.tiles[cell.tile_front]
                hb = gnd.surfaces[x + (y + 1) * w].heights
                v = [(x * 2, hb[0], (y + 1) * 2), ((x + 1) * 2, ha[3], (y + 1) * 2), ((x + 1) * 2, hb[1], (y + 1) * 2),
                     (x * 2, hb[0], (y + 1) * 2), ((x + 1) * 2, ha[3], (y + 1) * 2), (x * 2, ha[2], (y + 1) * 2)]
                uv = [(t.u[2], t.v[2]), (t.u[1], t.v[1]), (t.u[3], t.v[3]), (t.u[2], t.v[2]), (t.u[1], t.v[1]), (t.u[0], t.v[0])]
                col = _light_color(gnd, t, None)
                add(t.texture, v, uv, [col] * 6)
            if cell.tile_right > -1 and x + 1 < w:
                t = gnd.tiles[cell.tile_right]
                hb = gnd.surfaces[x + 1 + y * w].heights
                v = [((x + 1) * 2, ha[1], y * 2), ((x + 1) * 2, ha[3], (y + 1) * 2), ((x + 1) * 2, hb[0], y * 2),
                     ((x + 1) * 2, hb[0], y * 2), ((x + 1) * 2, hb[2], (y + 1) * 2), ((x + 1) * 2, ha[3], (y + 1) * 2)]
                uv = [(t.u[1], t.v[1]), (t.u[0], t.v[0]), (t.u[3], t.v[3]), (t.u[3], t.v[3]), (t.u[2], t.v[2]), (t.u[0], t.v[0])]
                col = _light_color(gnd, t, None)
                add(t.texture, v, uv, [col] * 6)

    glb = GlbBuilder()
    prims = []
    for tex in sorted(groups):
        name = gnd.textures[tex] if 0 <= tex < len(gnd.textures) else ""
        g = groups[tex]
        g["material"] = _material(glb, textures, name, unlit=True)
        prims.append(g)
    glb.add_node("terrain", glb.add_mesh("terrain", prims))
    return glb


def build_model(rsm, textures: Textures) -> GlbBuilder:
    glb = GlbBuilder()
    prims = []
    for tex, g in sorted(bake(rsm).items()):
        prims.append({"positions": [coords.model_to_godot(p) for p in g["positions"]], "uvs": g["uvs"],
                      "colors": g["colors"] if rsm.alpha < 0.999 else None,
                      "material": _material(glb, textures, rsm.textures[tex], unlit=False, alpha=rsm.alpha)})
    glb.add_node("model", glb.add_mesh("model", prims))
    return glb


def walk_bin(gat: Gat) -> bytes:
    out = bytearray(WALK_MAGIC + struct.pack("<HHIIf", WALK_VERSION, coords.COORD_VERSION, gat.width, gat.height, coords.CELL_SIZE))
    for i in range(gat.width * gat.height):
        t = gat.types[i]
        out.append(t if 0 <= t <= 254 else 255)
        out += struct.pack("<4f", *(-hh * coords.CELL_SIZE for hh in gat.heights[i * 4:i * 4 + 4]))
    return bytes(out)


def minimap_png(gat: Gat) -> bytes:
    w, h = gat.width, gat.height
    out = bytearray(w * h * 4)
    for row in range(h):
        gy = h - 1 - row  # north (high y) at the top
        for gx in range(w):
            t = gat.types[gx + gy * w]
            col = (60, 110, 170, 255) if t in WATER_TYPES else ((222, 206, 168, 255) if t in WALKABLE_TYPES else (60, 52, 44, 255))
            out[(row * w + gx) * 4:(row * w + gx) * 4 + 4] = bytes(col)
    return encode_png(w, h, bytes(out))


def _load(fs, name: str):
    base = f"data\\{name}"
    found = {}
    for ext in ("gat", "gnd", "rsw"):
        try:
            found[ext] = fs.read(f"{base}.{ext}")
        except KeyError:
            found[ext] = None
    missing = [f"{base}.{e}" for e, v in found.items() if v is None]
    if missing:
        raise FileNotFoundError("not in the client: " + ", ".join(missing))
    return parse_gat(found["gat"]), parse_gnd(found["gnd"]), parse_rsw(found["rsw"])


def inspect(fs, name: str) -> dict:
    """Everything map-info prints, without writing anything."""
    name = safe_map_name(name)
    gat, gnd, rsw = _load(fs, name)
    walk, blocked, water = gat.counts()
    models: Dict[str, dict] = {}
    for m in rsw.models:
        key = m.filename.replace("/", "\\").lower()
        entry = models.setdefault(key, {"file": m.filename, "instances": 0, "status": None})
        entry["instances"] += 1
    textures = set(gnd.textures)
    for entry in models.values():
        try:
            rsm = parse_rsm(fs.read("data\\model\\" + entry["file"]))
            entry["status"] = f"RSM {rsm.version:.1f}"
            textures.update(rsm.textures)
        except KeyError:
            entry["status"] = "MISSING"
        except UnsupportedVersion as exc:
            entry["status"] = f"UNSUPPORTED ({exc})"
        except FormatError as exc:
            entry["status"] = f"BROKEN ({exc})"
    missing_tex = sorted(t for t in textures if fs.resolve("data\\texture\\" + t) is None)
    return {"map": name, "gat": {"version": gat.version, "width": gat.width, "height": gat.height,
                                 "walkable": walk, "blocked": blocked, "water": water},
            "gnd": {"version": gnd.version, "width": gnd.width, "height": gnd.height, "textures": len(gnd.textures),
                    "lightmaps": gnd.lightmap_count},
            "rsw": {"version": rsw.version, "models": len(rsw.models), "lights": len(rsw.lights),
                    "sounds": len(rsw.sounds), "effects": len(rsw.effects), "water_level": rsw.water["level"]},
            "models": models, "textures": len(textures), "missing_textures": missing_tex}


def _atomic_write(path: Path, data: bytes) -> None:
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def build(fs, name: str, out_root: Path, max_texture: int = 512, force_models: bool = False, log=print) -> dict:
    start = time.time()
    name = safe_map_name(name)
    gat, gnd, rsw = _load(fs, name)
    if gnd.width * 2 != gat.width or gnd.height * 2 != gat.height:
        log(f"warning: {name}: GND {gnd.width}x{gnd.height} is not half of GAT {gat.width}x{gat.height}; "
            "terrain and cells are still placed from the same origin")
    out_root = Path(out_root)
    maps_dir = out_root / "maps"
    models_dir = out_root / "models"
    maps_dir.mkdir(parents=True, exist_ok=True)
    models_dir.mkdir(parents=True, exist_ok=True)
    stage = maps_dir / f".{name}.building"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir()
    textures = Textures(fs, max_texture)

    terrain = build_terrain(gnd, textures)
    (stage / "terrain.glb").write_bytes(terrain.to_bytes())

    # Shared models: one GLB per RSM file, reused by every map.
    model_report: Dict[str, dict] = {}
    instances = []
    for m in rsw.models:
        mid = model_id(m.filename)
        rep = model_report.get(mid)
        if rep is None:
            rep = model_report[mid] = {"file": m.filename, "instances": 0, "status": "ok", "triangles": 0}
            target = models_dir / f"{mid}.glb"
            try:
                if target.exists() and not force_models:
                    rep["status"] = "ok (already built)"
                else:
                    rsm = parse_rsm(fs.read("data\\model\\" + m.filename))
                    glb = build_model(rsm, textures)
                    rep["triangles"] = glb.triangles
                    _atomic_write(target, glb.to_bytes())
            except KeyError:
                rep["status"] = "missing"
            except UnsupportedVersion as exc:
                rep["status"] = f"unsupported: {exc}"
            except FormatError as exc:
                rep["status"] = f"broken: {exc}"
        rep["instances"] += 1
        if rep["status"].startswith("ok"):
            instances.append({"model": mid, "xform": [round(v, 5) for v in coords.instance_xform_godot(
                m.position, m.rotation, m.scale, gnd.width, gnd.height)], "name": m.name})

    used = sorted({i["model"] for i in instances})
    objects = {"coord_version": coords.COORD_VERSION, "models": used, "instances": instances}
    (stage / "objects.json").write_text(json.dumps(objects, ensure_ascii=False), encoding="utf-8")

    env = {"coord_version": coords.COORD_VERSION,
           "light": {"diffuse": rsw.light["diffuse"], "ambient": rsw.light["ambient"], "opacity": rsw.light["opacity"],
                     "longitude": rsw.light["longitude"], "latitude": rsw.light["latitude"],
                     "direction": coords.light_direction(rsw.light["longitude"], rsw.light["latitude"])},
           "water": dict(rsw.water, height=-rsw.water["level"] * coords.CELL_SIZE,
                         has_water=any(t in WATER_TYPES for t in gat.types)),
           "ground": rsw.ground,
           "lights": [dict(l, pos=coords.to_godot([l["pos"][0] + gnd.width, l["pos"][1], l["pos"][2] + gnd.height])) for l in rsw.lights],
           "sounds": rsw.sounds, "effects": rsw.effects}
    (stage / "environment.json").write_text(json.dumps(env, ensure_ascii=False), encoding="utf-8")
    (stage / "walk.bin").write_bytes(walk_bin(gat))
    (stage / "minimap.png").write_bytes(minimap_png(gat))

    walk, blocked, water = gat.counts()
    info = {"map": name, "coord_version": coords.COORD_VERSION, "walk_version": WALK_VERSION,
            "width": gat.width, "height": gat.height, "cell_size": coords.CELL_SIZE,
            "versions": {"gat": gat.version, "gnd": gnd.version, "rsw": rsw.version},
            "requires": [f"models/{mid}" for mid in used],
            "stats": {"terrain_triangles": terrain.triangles, "walkable": walk, "blocked": blocked, "water": water,
                      "instances": len(instances), "unique_models": len(used),
                      "model_triangles": sum(r["triangles"] for r in model_report.values())},
            "problems": {"models": {mid: r for mid, r in model_report.items() if not r["status"].startswith("ok")},
                         "textures": textures.missing}}
    (stage / "map.json").write_text(json.dumps(info, ensure_ascii=False, indent=1), encoding="utf-8")

    final = maps_dir / name
    old = maps_dir / f".{name}.old"
    if old.exists():
        shutil.rmtree(old)
    if final.exists():
        os.replace(final, old)
    os.replace(stage, final)
    if old.exists():
        shutil.rmtree(old)
    info["seconds"] = round(time.time() - start, 1)
    info["bytes"] = sum(p.stat().st_size for p in final.iterdir()) + sum(
        (models_dir / f"{mid}.glb").stat().st_size for mid in used)
    return info
