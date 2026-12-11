"""One virtual file system over a RO client folder, resolved like the client does.

Lookup order for a path such as data\\sprite\\...\\foo.spr:
  1. the loose data/ folder next to data.ini (unless disabled), then
  2. each GRF listed in data.ini's [Data] section, lowest number first.

The first source that has the file wins. Paths are matched case-insensitively
with backslashes, as on Windows.

Loose file names copied from Windows may be stored on Linux as raw CP949 bytes;
they are decoded as CP949 so they match the GRF names.
"""

from __future__ import annotations

import configparser
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterator, List, Optional, Tuple

from grf import GrfArchive, GrfEntry, NAME_ENCODING, normalize_path


class ClientFsError(Exception):
    pass


def read_data_ini(path: Path) -> List[str]:
    """GRF file names from data.ini [Data], ordered by their numeric key."""
    raw = path.read_bytes()
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode(NAME_ENCODING, errors="replace")
    parser = configparser.ConfigParser(strict=False, interpolation=None)
    parser.optionxform = str  # keep key case
    parser.read_string(text)
    section = next((s for s in parser.sections() if s.lower() == "data"), None)
    if section is None:
        raise ClientFsError(f"{path}: no [Data] section")
    ordered: List[Tuple[int, str]] = []
    for key, value in parser.items(section):
        value = value.strip()
        if not value:
            continue
        try:
            ordered.append((int(key), value))
        except ValueError:
            continue  # not a numbered GRF line
    return [name for _, name in sorted(ordered)]


def _decode_os_name(name: str) -> str:
    """Re-decode a file name that Python could not read as UTF-8 (surrogateescape)."""
    try:
        name.encode("utf-8")
        return name
    except UnicodeEncodeError:
        return os.fsencode(name).decode(NAME_ENCODING, errors="replace")


def _find_case_insensitive(folder: Path, name: str) -> Optional[Path]:
    exact = folder / name
    if exact.exists():
        return exact
    for child in folder.iterdir():
        if child.name.lower() == name.lower():
            return child
    return None


@dataclass(frozen=True)
class Source:
    label: str                    # "data/" or the GRF file name
    loose: Optional[Path] = None  # set for a loose file
    grf: Optional[GrfArchive] = None
    entry: Optional[GrfEntry] = None


class ClientFS:
    def __init__(self, client_dir: Path, data_ini: str = "data.ini", use_data_folder: bool = True):
        self.client_dir = Path(client_dir)
        ini_path = _find_case_insensitive(self.client_dir, data_ini)
        if ini_path is None:
            raise ClientFsError(f"{data_ini} not found in {self.client_dir}")
        self.ini_path = ini_path
        self.grf_names = read_data_ini(ini_path)

        self.archives: List[GrfArchive] = []
        self.missing: List[str] = []
        for name in self.grf_names:
            path = _find_case_insensitive(self.client_dir, name)
            if path is None:
                self.missing.append(name)
                continue
            self.archives.append(GrfArchive(path))

        self.loose: Dict[str, Path] = {}
        data_dir = _find_case_insensitive(self.client_dir, "data") if use_data_folder else None
        if data_dir is not None and data_dir.is_dir():
            for root, _dirs, files in os.walk(data_dir):
                for f in files:
                    full = Path(root) / f
                    rel = os.path.relpath(full, self.client_dir)
                    self.loose[normalize_path(_decode_os_name(rel))] = full

    def close(self) -> None:
        for a in self.archives:
            a.close()

    def __enter__(self) -> "ClientFS":
        return self

    def __exit__(self, *exc) -> None:
        self.close()

    def resolve(self, name: str) -> Optional[Source]:
        key = normalize_path(name)
        if key in self.loose:
            return Source(label="data/", loose=self.loose[key])
        for archive in self.archives:
            entry = archive.entries.get(key)
            if entry is not None:
                return Source(label=archive.path.name, grf=archive, entry=entry)
        return None

    def read(self, name: str) -> bytes:
        src = self.resolve(name)
        if src is None:
            raise KeyError(name)
        if src.loose is not None:
            return src.loose.read_bytes()
        return src.grf.read_entry(src.entry)

    def iter_files(self) -> Iterator[Tuple[str, Source]]:
        """Every visible path once, with the source that wins for it."""
        seen = set()
        for key, path in self.loose.items():
            seen.add(key)
            yield key, Source(label="data/", loose=path)
        for archive in self.archives:
            for key, entry in archive.entries.items():
                if key in seen:
                    continue
                seen.add(key)
                yield key, Source(label=archive.path.name, grf=archive, entry=entry)
