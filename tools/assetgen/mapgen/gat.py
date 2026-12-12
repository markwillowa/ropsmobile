"""GAT (ground altitude): per-cell corner heights and cell type.

Layout (roBrowserLegacy Loaders/Altitude.js): "GRAT", u8 major, u8 minor, u32 width, u32 height,
then width*height cells of 4 x f32 corner heights + u32 type. Heights grow downwards; dividing by 5
gives cell units (one GAT cell = 5 RO units). Corner order: 0 = (x, y), 1 = (x+1, y),
2 = (x, y+1), 3 = (x+1, y+1).

Cell types follow rAthena's map_gat2cell (src/map/map.cpp): 0, 2, 4, 6 walkable; 1 wall; 3 walkable
water; 5 not walkable but shootable (a gap). Anything else is treated as not walkable.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import List

from .binreader import FormatError, Reader, UnsupportedVersion

WALKABLE_TYPES = frozenset((0, 2, 3, 4, 6))
WATER_TYPES = frozenset((3,))


@dataclass
class Gat:
    version: float
    width: int
    height: int
    heights: List[float]  # 4 per cell, in cell units, growing downwards (as in the file / 5)
    types: List[int]

    def index(self, x: int, y: int) -> int:
        return x + y * self.width

    def walkable(self, x: int, y: int) -> bool:
        return 0 <= x < self.width and 0 <= y < self.height and self.types[self.index(x, y)] in WALKABLE_TYPES

    def counts(self):
        walk = sum(1 for t in self.types if t in WALKABLE_TYPES)
        water = sum(1 for t in self.types if t in WATER_TYPES)
        return walk, len(self.types) - walk, water


def parse_gat(data: bytes) -> Gat:
    r = Reader(data, "GAT")
    if r.bytes(4) != b"GRAT":
        raise FormatError("not a GAT file (missing 'GRAT')")
    major, minor = r.u8(), r.u8()
    if major != 1:
        raise UnsupportedVersion(f"GAT version {major}.{minor} is not supported (1.x only)")
    width, height = r.u32(), r.u32()
    if not (0 < width <= 2048 and 0 < height <= 2048):
        raise FormatError(f"GAT size {width}x{height} out of range")
    if r.remaining() < width * height * 20:
        raise FormatError(f"GAT truncated: {width}x{height} cells need {width * height * 20} bytes, have {r.remaining()}")
    heights: List[float] = []
    types: List[int] = []
    for _ in range(width * height):
        heights.extend(v * 0.2 for v in r.floats(4))
        types.append(r.u32())
    return Gat(major + minor / 10.0, width, height, heights, types)
