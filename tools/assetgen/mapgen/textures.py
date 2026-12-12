"""RO textures (BMP, TGA) to RGBA, for embedding as PNG.

BMP: uncompressed 8-bit (palette), 24-bit and 32-bit, bottom-up or top-down. Pure magenta
(255, 0, 255) and near-magenta (R and B >= 0xFE, G <= 3), which the RO client treats as
transparent, become alpha 0.
TGA: uncompressed (type 2) and RLE (type 10) true colour, 24 or 32 bit, either origin.
Anything else raises TextureError; the map builder then uses a grey placeholder and reports it.
"""

from __future__ import annotations

import struct
from typing import Tuple


class TextureError(Exception):
    pass


def _is_magenta(r: int, g: int, b: int) -> bool:
    return r >= 0xFE and b >= 0xFE and g <= 0x03


def decode_bmp(data: bytes) -> Tuple[int, int, bytes, bool]:
    """(width, height, top-down RGBA, has_transparency)."""
    if len(data) < 54 or data[:2] != b"BM":
        raise TextureError("not a BMP file")
    pix_off = struct.unpack_from("<I", data, 10)[0]
    hdr = struct.unpack_from("<I", data, 14)[0]
    if hdr < 40:
        raise TextureError(f"BMP header size {hdr} is not supported")
    w, h, planes, bpp, comp = struct.unpack_from("<iiHHI", data, 18)
    colors_used = struct.unpack_from("<I", data, 46)[0]
    if comp not in (0, 3) or bpp not in (8, 24, 32) or w <= 0 or h == 0 or w > 4096 or abs(h) > 4096:
        raise TextureError(f"BMP {w}x{h} {bpp}-bit compression {comp} is not supported")
    top_down = h < 0
    h = abs(h)
    palette = []
    if bpp == 8:
        n = colors_used or 256
        base = 14 + hdr
        if base + n * 4 > len(data):
            raise TextureError("BMP palette truncated")
        palette = [(data[base + i * 4 + 2], data[base + i * 4 + 1], data[base + i * 4]) for i in range(n)]
    stride = ((w * bpp + 31) // 32) * 4
    if pix_off + stride * h > len(data):
        raise TextureError("BMP pixel data truncated")
    out = bytearray(w * h * 4)
    transparent = False
    for row in range(h):
        src_row = row if top_down else h - 1 - row
        p = pix_off + src_row * stride
        o = row * w * 4
        for x in range(w):
            if bpp == 8:
                idx = data[p + x]
                r, g, b = palette[idx] if idx < len(palette) else (0, 0, 0)
            else:
                q = p + x * (bpp // 8)
                b, g, r = data[q], data[q + 1], data[q + 2]
            if _is_magenta(r, g, b):
                transparent = True
                out[o:o + 4] = b"\x00\x00\x00\x00"
            else:
                out[o:o + 4] = bytes((r, g, b, 255))
            o += 4
    return w, h, bytes(out), transparent


def decode_tga(data: bytes) -> Tuple[int, int, bytes, bool]:
    if len(data) < 18:
        raise TextureError("TGA too short")
    id_len, cmap_type, img_type = data[0], data[1], data[2]
    w, h = struct.unpack_from("<HH", data, 12)
    bpp, desc = data[16], data[17]
    if cmap_type != 0 or img_type not in (2, 10) or bpp not in (24, 32) or w == 0 or h == 0:
        raise TextureError(f"TGA type {img_type} {bpp}-bit is not supported")
    px = bpp // 8
    pos = 18 + id_len
    pixels = bytearray()
    total = w * h
    if img_type == 2:
        need = total * px
        if pos + need > len(data):
            raise TextureError("TGA pixel data truncated")
        pixels = data[pos:pos + need]
    else:
        out = bytearray()
        while len(out) < total * px:
            if pos >= len(data):
                raise TextureError("TGA RLE data truncated")
            head = data[pos]
            pos += 1
            n = (head & 0x7F) + 1
            if head & 0x80:
                out += data[pos:pos + px] * n
                pos += px
            else:
                out += data[pos:pos + px * n]
                pos += px * n
        pixels = bytes(out[:total * px])
    top_down = bool(desc & 0x20)
    out = bytearray(total * 4)
    transparent = False
    for row in range(h):
        src = row if top_down else h - 1 - row
        for x in range(w):
            q = (src * w + x) * px
            b, g, r = pixels[q], pixels[q + 1], pixels[q + 2]
            a = pixels[q + 3] if px == 4 else 255
            if a < 255:
                transparent = True
            o = (row * w + x) * 4
            out[o:o + 4] = bytes((r, g, b, a))
    return w, h, bytes(out), transparent


def decode(name: str, data: bytes) -> Tuple[int, int, bytes, bool]:
    lower = name.lower()
    if lower.endswith(".tga"):
        return decode_tga(data)
    if data[:2] == b"BM":
        return decode_bmp(data)
    raise TextureError(f"{name}: unsupported texture format")


def downscale(w: int, h: int, rgba: bytes, max_size: int) -> Tuple[int, int, bytes]:
    """Halves the image (2x2 average) until both sides are at most max_size."""
    while max_size > 0 and (w > max_size or h > max_size) and w >= 2 and h >= 2:
        nw, nh = w // 2, h // 2
        out = bytearray(nw * nh * 4)
        for y in range(nh):
            for x in range(nw):
                acc = [0, 0, 0, 0]
                for dy in (0, 1):
                    for dx in (0, 1):
                        i = ((2 * y + dy) * w + 2 * x + dx) * 4
                        for c in range(4):
                            acc[c] += rgba[i + c]
                o = (y * nw + x) * 4
                out[o:o + 4] = bytes(v // 4 for v in acc)
        w, h, rgba = nw, nh, bytes(out)
    return w, h, rgba
