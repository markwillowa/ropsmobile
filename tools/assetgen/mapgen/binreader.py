"""Little-endian reader with bounds checks: every read past the end raises FormatError."""

from __future__ import annotations

import struct


class FormatError(Exception):
    """A file is not the expected format, is truncated, or has inconsistent counts."""


class UnsupportedVersion(FormatError):
    """A known format, but a version this converter does not read."""


def decode_name(raw: bytes) -> str:
    """RO strings are NUL-terminated CP949 (Korean Windows); text after the first NUL is junk."""
    raw = raw.split(b"\x00", 1)[0]
    try:
        return raw.decode("cp949")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


class Reader:
    def __init__(self, data: bytes, what: str = "file"):
        self.data = data
        self.pos = 0
        self.what = what

    def remaining(self) -> int:
        return len(self.data) - self.pos

    def need(self, n: int) -> None:
        if n < 0 or self.pos + n > len(self.data):
            raise FormatError(f"{self.what}: truncated at byte {self.pos} (need {n} more)")

    def bytes(self, n: int) -> bytes:
        self.need(n)
        out = self.data[self.pos:self.pos + n]
        self.pos += n
        return out

    def skip(self, n: int) -> None:
        self.need(n)
        self.pos += n

    def _unpack(self, fmt: str, size: int):
        self.need(size)
        v = struct.unpack_from(fmt, self.data, self.pos)
        self.pos += size
        return v

    def u8(self) -> int:
        return self._unpack("<B", 1)[0]

    def i8(self) -> int:
        return self._unpack("<b", 1)[0]

    def u16(self) -> int:
        return self._unpack("<H", 2)[0]

    def i32(self) -> int:
        return self._unpack("<i", 4)[0]

    def u32(self) -> int:
        return self._unpack("<I", 4)[0]

    def f32(self) -> float:
        return self._unpack("<f", 4)[0]

    def floats(self, n: int):
        return list(self._unpack(f"<{n}f", 4 * n))

    def name(self, n: int) -> str:
        return decode_name(self.bytes(n))

    def lstring(self) -> str:
        """i32 length then that many bytes (RSM2 / newer RSW strings)."""
        n = self.i32()
        if n < 0 or n > 4096:
            raise FormatError(f"{self.what}: string length {n} out of range")
        return self.name(n)

    def count(self, item_size: int, limit: int = 10_000_000) -> int:
        """i32 element count, checked against the bytes that are left."""
        n = self.i32()
        if n < 0 or n > limit or (item_size and n * item_size > self.remaining()):
            raise FormatError(f"{self.what}: count {n} at byte {self.pos - 4} does not fit the file")
        return n
