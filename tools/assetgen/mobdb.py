"""Reads monster ids and names from rAthena's mob_db.yml (no YAML library needed).

Only the three fields the sprite step needs are read from each `- Id:` entry in `Body:`:
Id, AegisName and Name. Later files override earlier ones by Id, like rAthena's db/import.

The client draws a monster from data\\sprite\\몬스터\\<sprite>.spr/.act. For most monsters
<sprite> is the AegisName in lower case (PORING -> poring). The few that differ can be given
with an override file of "id sprite_name" lines.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable

_ENTRY = re.compile(r"^\s*-\s+Id:\s*(\d+)\s*$")
_FIELD = re.compile(r"^\s+(AegisName|Name):\s*(.*?)\s*$")


@dataclass
class Mob:
    id: int
    aegis_name: str
    name: str

    @property
    def sprite_name(self) -> str:
        return self.aegis_name.lower()


def _unquote(value: str) -> str:
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


def read_mob_db(paths: Iterable[Path]) -> Dict[int, Mob]:
    mobs: Dict[int, Mob] = {}
    for path in paths:
        current = None
        for line in Path(path).read_text(encoding="utf-8", errors="replace").splitlines():
            if line.lstrip().startswith("#"):
                continue
            m = _ENTRY.match(line)
            if m:
                current = Mob(int(m.group(1)), "", "")
                mobs[current.id] = current
                continue
            if current is None:
                continue
            f = _FIELD.match(line)
            if f:
                if f.group(1) == "AegisName":
                    current.aegis_name = _unquote(f.group(2))
                else:
                    current.name = _unquote(f.group(2))
    return {k: v for k, v in mobs.items() if v.aegis_name}


def read_sprite_overrides(path: Path) -> Dict[int, str]:
    """'id sprite_name' per line; '#' starts a comment."""
    out: Dict[int, str] = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        mob_id, name = line.split(None, 1)
        out[int(mob_id)] = name.strip()
    return out
