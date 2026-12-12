"""RSW (world): the map's files, water, lighting and object placements.

Layout per roBrowserLegacy Loaders/World.js, versions 1.2 to 2.7. Positions and scales are / 5
(GAT cell units), relative to the map centre; rotations are degrees. Object types: 1 model,
2 light, 3 sound, 4 effect.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import List

from .binreader import FormatError, Reader, UnsupportedVersion


@dataclass
class RswModel:
    name: str
    anim_type: int
    anim_speed: float
    block_type: int
    filename: str
    nodename: str
    position: List[float]
    rotation: List[float]
    scale: List[float]


@dataclass
class Rsw:
    version: float
    ini: str
    gnd: str
    gat: str
    water: dict
    light: dict
    ground: dict
    models: List[RswModel] = field(default_factory=list)
    lights: List[dict] = field(default_factory=list)
    sounds: List[dict] = field(default_factory=list)
    effects: List[dict] = field(default_factory=list)


def parse_rsw(data: bytes) -> Rsw:
    r = Reader(data, "RSW")
    if r.bytes(4) != b"GRSW":
        raise FormatError("not an RSW file (missing 'GRSW')")
    major, minor = r.i8(), r.i8()
    version = major + minor / 10.0
    if not (1.2 <= version <= 2.7 + 1e-6):
        raise UnsupportedVersion(f"RSW version {major}.{minor} is not supported (1.2 to 2.7)")
    build = None
    if version >= 2.5:
        build = r.i32()
    if version >= 2.2:
        r.u8()  # render flag
    ini, gnd, gat = r.name(40), r.name(40), r.name(40)
    if version >= 1.4:
        r.name(40)  # src

    water = {"level": 0.0, "type": 0, "wave_height": 1.0, "wave_speed": 2.0, "wave_pitch": 50.0, "anim_speed": 3}
    if version < 2.6:
        if version >= 1.3:
            water["level"] = r.f32() / 5.0
        if version >= 1.8:
            water["type"] = r.i32()
            water["wave_height"] = r.f32() / 5.0
            water["wave_speed"] = r.f32()
            water["wave_pitch"] = r.f32()
        if version >= 1.9:
            water["anim_speed"] = r.i32()
    light = {"longitude": 45, "latitude": 45, "diffuse": [1.0, 1.0, 1.0], "ambient": [0.3, 0.3, 0.3], "opacity": 1.0}
    if version >= 1.5:
        light["longitude"] = r.i32()
        light["latitude"] = r.i32()
        light["diffuse"] = r.floats(3)
        light["ambient"] = r.floats(3)
        if version >= 1.7:
            light["opacity"] = r.f32()
    ground = {"top": -500, "bottom": 500, "left": -500, "right": 500}
    if version >= 1.6:
        ground = {"top": r.i32(), "bottom": r.i32(), "left": r.i32(), "right": r.i32()}
    if version >= 2.7 and (build or 0) >= 221:
        n = r.count(4)
        r.skip(4 * n)

    rsw = Rsw(version, ini, gnd, gat, water, light, ground)
    count = r.count(4, limit=200_000)
    for _ in range(count):
        kind = r.i32()
        if kind == 1:
            name = r.name(40) if version >= 1.3 else ""
            anim_type = r.i32() if version >= 1.3 else 0
            anim_speed = r.f32() if version >= 1.3 else 1.0
            block_type = r.i32() if version >= 1.3 else 0
            if version >= 2.6 and (build or 0) >= 186:
                r.u8()
            if version >= 2.7:
                r.i32()
            filename, nodename = r.name(80), r.name(80)
            pos = [v / 5.0 for v in r.floats(3)]
            rot = r.floats(3)
            scale = [v / 5.0 for v in r.floats(3)]
            rsw.models.append(RswModel(name, anim_type, anim_speed, block_type, filename, nodename, pos, rot, scale))
        elif kind == 2:
            rsw.lights.append({"name": r.name(80), "pos": [v / 5.0 for v in r.floats(3)],
                               "color": [r.i32(), r.i32(), r.i32()], "range": r.f32()})
        elif kind == 3:
            snd = {"name": r.name(80), "file": r.name(80), "pos": [v / 5.0 for v in r.floats(3)],
                   "vol": r.f32(), "width": r.i32(), "height": r.i32(), "range": r.f32()}
            snd["cycle"] = r.f32() if version >= 2.0 else 0.0
            rsw.sounds.append(snd)
        elif kind == 4:
            rsw.effects.append({"name": r.name(80), "pos": [v / 5.0 for v in r.floats(3)], "id": r.i32(),
                                "delay": r.f32() * 10.0, "param": r.floats(4)})
        else:
            raise FormatError(f"RSW object type {kind} is unknown (expected 1-4); the file may be a newer version")
    return rsw
