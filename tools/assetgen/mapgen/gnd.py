"""GND (ground): textured terrain tiles, walls and lightmaps.

Layout (roBrowserLegacy Loaders/Ground.js): "GRGN", u8 major, u8 minor, u32 width, u32 height,
f32 zoom; textures (u32 count, u32 name length, names); lightmaps (i32 count, i32 per_cell_x,
i32 per_cell_y, i32 size_cell, then count * per_cell_x*per_cell_y*size_cell*4 bytes: an 8x8 shadow
then 8x8 RGB); tiles (u32 count, each 4 f32 u, 4 f32 v, u16 texture, u16 lightmap, 4 u8 colour BGRA);
surfaces (width*height, each 4 f32 heights, i32 tile_up, i32 tile_front, i32 tile_right); from 1.8
a water block, which this converter skips (water comes from the RSW).

One GND tile covers 2x2 GAT cells. Heights / 5 are in GAT cell units and grow downwards.
Supported versions: 1.5 to 1.9 (the layout above, as roBrowserLegacy reads it).
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import List

from .binreader import FormatError, Reader, UnsupportedVersion


@dataclass
class Tile:
    u: List[float]   # u1..u4
    v: List[float]   # v1..v4
    texture: int     # index into Gnd.textures (after de-duplication), -1 = none
    light: int
    color: tuple     # (r, g, b, a) 0-255


@dataclass
class Surface:
    heights: List[float]  # 4 corners, GAT cell units, growing downwards
    tile_up: int
    tile_front: int
    tile_right: int


@dataclass
class Gnd:
    version: float
    width: int
    height: int
    zoom: float
    textures: List[str]
    lightmap_count: int
    lightmap_per_cell: int
    lightmaps: bytes
    tiles: List[Tile]
    surfaces: List[Surface]

    def lightmap(self, index: int):
        """(shadow 64 bytes, colour 192 bytes) of one lightmap, or None."""
        if not (0 <= index < self.lightmap_count) or self.lightmap_per_cell != 64:
            return None
        base = index * self.lightmap_per_cell * 4
        return self.lightmaps[base:base + 64], self.lightmaps[base + 64:base + 256]


def parse_gnd(data: bytes) -> Gnd:
    r = Reader(data, "GND")
    if r.bytes(4) != b"GRGN":
        raise FormatError("not a GND file (missing 'GRGN')")
    major, minor = r.u8(), r.u8()
    version = major + minor / 10.0
    if major != 1 or not (5 <= minor <= 9):
        raise UnsupportedVersion(f"GND version {major}.{minor} is not supported (1.5 to 1.9)")
    width, height = r.u32(), r.u32()
    if not (0 < width <= 1024 and 0 < height <= 1024):
        raise FormatError(f"GND size {width}x{height} out of range")
    zoom = r.f32()

    tex_count, name_len = r.u32(), r.u32()
    if tex_count > 4096 or not (0 < name_len <= 256) or tex_count * name_len > r.remaining():
        raise FormatError(f"GND texture table ({tex_count} x {name_len}) does not fit the file")
    textures: List[str] = []
    index_map: List[int] = []
    for _ in range(tex_count):
        name = r.name(name_len)
        if name not in textures:
            textures.append(name)
        index_map.append(textures.index(name))

    lm_count = r.i32()
    px, py, size_cell = r.i32(), r.i32(), r.i32()
    per_cell = px * py * size_cell
    if lm_count < 0 or per_cell < 0 or lm_count * per_cell * 4 > r.remaining():
        raise FormatError(f"GND lightmaps ({lm_count} x {per_cell}) do not fit the file")
    lightmaps = r.bytes(lm_count * per_cell * 4)

    tile_count = r.count(40)
    tiles: List[Tile] = []
    for _ in range(tile_count):
        uv = r.floats(8)
        tex = r.u16()
        light = r.u16()
        b, g, rr, a = r.u8(), r.u8(), r.u8(), r.u8()
        tiles.append(Tile(uv[0:4], uv[4:8], index_map[tex] if tex < len(index_map) else -1, light, (rr, g, b, a)))

    if r.remaining() < width * height * 28:
        raise FormatError(f"GND surfaces truncated: need {width * height * 28} bytes, have {r.remaining()}")
    surfaces: List[Surface] = []
    for _ in range(width * height):
        hs = [h / 5.0 for h in r.floats(4)]
        up, front, right = r.i32(), r.i32(), r.i32()
        for t in (up, front, right):
            if t >= tile_count:
                raise FormatError(f"GND surface refers to tile {t}, but there are only {tile_count}")
        surfaces.append(Surface(hs, up, front, right))
    return Gnd(version, width, height, zoom, textures, lm_count, per_cell, lightmaps, tiles, surfaces)
