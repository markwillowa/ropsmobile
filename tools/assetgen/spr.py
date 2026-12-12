"""RO .spr reader: indexed (palette) and RGBA frames, decoded to RGBA bytes.

Layout, as roBrowserLegacy's src/Loaders/Sprite.js reads it (all little-endian):
  "SP", u8 minor, u8 major            version = major + minor / 10 (bytes 01 02 -> 2.1)
  u16 indexed_count
  u16 rgba_count                      only when version > 1.1
  indexed frames: u16 w, u16 h, then
      version < 2.1: w*h index bytes
      version >= 2.1: u16 encoded_len, RLE bytes (0x00 N = N zero bytes)
  rgba frames: i16 w, i16 h, w*h*4 bytes, pixel bytes A B G R, rows stored bottom-up
  palette: the last 1024 bytes (version > 1.0), 256 x (R, G, B, unused)

Index 0 is transparent, as is palette colour (255, 0, 255). Every frame comes out
as top-down RGBA rows; Frame.rgba is a bytes object of w*h*4.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass
from typing import List


class SprError(Exception):
    pass


@dataclass
class Frame:
    width: int
    height: int
    rgba: bytes


@dataclass
class Sprite:
    version: float
    indexed: List[Frame]
    rgba: List[Frame]

    def frame(self, index: int, spr_type: int) -> Frame | None:
        """Frame for an ACT layer: spr_type 1 means an index into the RGBA frames."""
        frames = self.rgba if spr_type == 1 else self.indexed
        if 0 <= index < len(frames):
            return frames[index]
        return None


def _rle_decode(data: bytes, size: int) -> bytes:
    out = bytearray()
    i = 0
    n = len(data)
    while i < n and len(out) < size:
        c = data[i]
        i += 1
        if c == 0:
            count = data[i] if i < n else 0
            i += 1
            out.extend(b"\x00" * (count if count else 2))
        else:
            out.append(c)
    if len(out) < size:
        out.extend(b"\x00" * (size - len(out)))
    return bytes(out[:size])


def parse_spr(data: bytes, palette_override: bytes | None = None) -> Sprite:
    """palette_override: a 1024-byte RO .pal (256 x R, G, B, unused) drawn instead of the
    sprite's own palette, e.g. a hair colour from data\\palette\\머리\\."""
    if len(data) < 6 or data[:2] != b"SP":
        raise SprError("not an SPR file (missing 'SP')")
    version = data[3] + data[2] / 10.0
    pos = 4
    (indexed_count,) = struct.unpack_from("<H", data, pos)
    pos += 2
    rgba_count = 0
    if version > 1.1:
        (rgba_count,) = struct.unpack_from("<H", data, pos)
        pos += 2

    palette = [(0, 0, 0)] * 256
    if version > 1.0:
        if len(data) < 1024:
            raise SprError("file too short for a palette")
        pal = data[-1024:]
        palette = [(pal[i * 4], pal[i * 4 + 1], pal[i * 4 + 2]) for i in range(256)]
    if palette_override is not None:
        if len(palette_override) < 1024:
            raise SprError("palette file too short (need 1024 bytes)")
        pal = palette_override[:1024]
        palette = [(pal[i * 4], pal[i * 4 + 1], pal[i * 4 + 2]) for i in range(256)]
    lut = []
    for i, (r, g, b) in enumerate(palette):
        lut.append(b"\x00\x00\x00\x00" if i == 0 or (r, g, b) == (255, 0, 255) else bytes((r, g, b, 255)))

    try:
        indexed: List[Frame] = []
        for _ in range(indexed_count):
            w, h = struct.unpack_from("<HH", data, pos)
            pos += 4
            if version >= 2.1:
                (enc_len,) = struct.unpack_from("<H", data, pos)
                pos += 2
                pixels = _rle_decode(data[pos:pos + enc_len], w * h)
                pos += enc_len
            else:
                pixels = data[pos:pos + w * h]
                pos += w * h
                if len(pixels) != w * h:
                    raise SprError("indexed frame runs past the end of the file")
            indexed.append(Frame(w, h, b"".join(lut[p] for p in pixels)))

        rgba: List[Frame] = []
        for _ in range(rgba_count):
            w, h = struct.unpack_from("<hh", data, pos)
            pos += 4
            w, h = max(w, 0), max(h, 0)
            raw = data[pos:pos + w * h * 4]
            pos += w * h * 4
            if len(raw) != w * h * 4:
                raise SprError("RGBA frame runs past the end of the file")
            out = bytearray(w * h * 4)
            for y in range(h):
                src_row = (h - 1 - y) * w * 4
                dst_row = y * w * 4
                for x in range(w):
                    s = src_row + x * 4
                    a = raw[s]
                    if a:
                        d = dst_row + x * 4
                        out[d] = raw[s + 3]
                        out[d + 1] = raw[s + 2]
                        out[d + 2] = raw[s + 1]
                        out[d + 3] = a
            rgba.append(Frame(w, h, bytes(out)))
    except struct.error as exc:
        raise SprError(f"truncated SPR: {exc}") from exc
    return Sprite(version, indexed, rgba)
