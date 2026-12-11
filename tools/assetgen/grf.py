"""Read-only GRF archive reader (version 0x200), following rathena grfio.cpp.

Layout (all little-endian):
  header (0x2e bytes):
    0x00  16  "Master of Magic\\0"
    0x10  14  key (unused)
    0x1e  u32 file table offset, relative to 0x2e
    0x22  u32 seed
    0x26  u32 file count (+7 for 0x200)
    0x2a  u32 version (0x200)
  file table at 0x2e + offset:
    u32 compressed size, u32 uncompressed size, zlib data, which unpacks to entries:
      name (CP949, NUL-terminated), u32 srclen, u32 srclen_aligned,
      u32 declen, u8 flags, u32 offset (relative to 0x2e)

Other versions (0x1xx, 0x300) are reported with a clear error rather than
guessed at: run `assetgen.py info` on your GRFs to see which one you have.
"""

from __future__ import annotations

import struct
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import BinaryIO, Dict, Iterator, Optional

from grfcrypt import FLAG_FILE, decode

MAGIC = b"Master of Magic\x00"
HEADER_SIZE = 0x2E
NAME_ENCODING = "cp949"


class GrfError(Exception):
    pass


def normalize_path(name: str) -> str:
    """Client-style path key: backslashes, no leading slash, lower case."""
    return name.replace("/", "\\").lstrip("\\").lower()


@dataclass(frozen=True)
class GrfEntry:
    name: str            # as stored (decoded from CP949)
    srclen: int          # compressed size
    srclen_aligned: int  # compressed size padded to 8
    declen: int          # uncompressed size
    flags: int
    offset: int          # absolute offset in the file


@dataclass(frozen=True)
class GrfHeader:
    version: int
    file_count: int
    table_offset: int


def read_header(fp: BinaryIO) -> GrfHeader:
    raw = fp.read(HEADER_SIZE)
    if len(raw) != HEADER_SIZE or raw[:16] != MAGIC:
        raise GrfError("not a GRF file (missing 'Master of Magic' header)")
    table_offset, seed, count, version = struct.unpack_from("<IIII", raw, 0x1E)
    return GrfHeader(version=version, file_count=count - seed - 7, table_offset=table_offset)


class GrfArchive:
    def __init__(self, path: Path):
        self.path = Path(path)
        self._fp = open(self.path, "rb")
        try:
            self.header = read_header(self._fp)
            if self.header.version >> 8 != 0x02:
                raise GrfError(
                    f"{self.path.name}: GRF version 0x{self.header.version:x} is not supported yet "
                    "(only 0x200). Send this version number so support can be added."
                )
            self.entries: Dict[str, GrfEntry] = self._read_table()
        except Exception:
            self._fp.close()
            raise

    def close(self) -> None:
        self._fp.close()

    def __enter__(self) -> "GrfArchive":
        return self

    def __exit__(self, *exc) -> None:
        self.close()

    def _read_table(self) -> Dict[str, GrfEntry]:
        fp = self._fp
        fp.seek(HEADER_SIZE + self.header.table_offset)
        sizes = fp.read(8)
        if len(sizes) != 8:
            raise GrfError(f"{self.path.name}: truncated file table header")
        csize, usize = struct.unpack("<II", sizes)
        try:
            table = zlib.decompress(fp.read(csize))
        except zlib.error as exc:
            raise GrfError(f"{self.path.name}: file table does not decompress: {exc}") from exc
        if len(table) != usize:
            raise GrfError(f"{self.path.name}: file table size {len(table)} != expected {usize}")

        entries: Dict[str, GrfEntry] = {}
        pos = 0
        for _ in range(self.header.file_count):
            end = table.index(b"\x00", pos)
            raw_name = table[pos:end]
            srclen, aligned, declen, flags, offset = struct.unpack_from("<IIIBI", table, end + 1)
            pos = end + 1 + 17
            if not flags & FLAG_FILE:
                continue  # directory entry
            name = raw_name.decode(NAME_ENCODING, errors="replace")
            entries[normalize_path(name)] = GrfEntry(
                name=name, srclen=srclen, srclen_aligned=aligned, declen=declen,
                flags=flags, offset=offset + HEADER_SIZE,
            )
        return entries

    def __contains__(self, name: str) -> bool:
        return normalize_path(name) in self.entries

    def __iter__(self) -> Iterator[GrfEntry]:
        return iter(self.entries.values())

    def get(self, name: str) -> Optional[GrfEntry]:
        return self.entries.get(normalize_path(name))

    def read_entry(self, entry: GrfEntry) -> bytes:
        self._fp.seek(entry.offset)
        buf = bytearray(self._fp.read(entry.srclen_aligned))
        if len(buf) != entry.srclen_aligned:
            raise GrfError(f"{entry.name}: truncated data in {self.path.name}")
        decode(buf, entry.flags, entry.srclen)
        if entry.declen == entry.srclen and entry.declen == 0:
            return b""
        try:
            data = zlib.decompress(bytes(buf[:entry.srclen]))
        except zlib.error as exc:
            raise GrfError(f"{entry.name}: zlib error ({exc}), flags=0x{entry.flags:02x}") from exc
        if len(data) != entry.declen:
            raise GrfError(f"{entry.name}: size {len(data)} != expected {entry.declen}")
        return data

    def read(self, name: str) -> bytes:
        entry = self.get(name)
        if entry is None:
            raise KeyError(name)
        return self.read_entry(entry)
