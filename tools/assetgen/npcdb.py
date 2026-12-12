"""NPC sprite ids and names from rAthena's src/map/npc.hpp (enum e_job_types).

rAthena names every NPC look JT_<NAME> with its class id. The client draws that look from
data\\sprite\\npc\\<name lower case>.spr/.act: its jobname Lua table maps JT_4_F_KAFRA1 to
"4_F_KAFRA1", and the file is data\\sprite\\npc\\4_f_kafra1.spr. Reading the enum here means
the client's (often compiled) Lua files are not needed. The few looks whose file name differs
can be given with the same "id sprite_name" override file the mob command takes.

The enum counts up from the last explicit value, like C. Markers (NPC_RANGE*), the warp,
hidden and invisible looks have no sprite and are left out.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Dict

_ENUM_START = re.compile(r"^\s*enum\s+e_job_types\b")
_ITEM = re.compile(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*(?:=\s*(-?\d+))?\s*,?\s*(?://.*)?$")

# Ids the app draws without a sheet (warp portals) or not at all.
NO_SPRITE_NAMES = {"JT_WARPNPC", "JT_HIDDEN_NPC", "JT_HIDDEN_WARP_NPC", "JT_INVISIBLE", "JT_FAKENPC",
                   "JT_NEW_NPC_3RD_END"}


def read_npc_ids(npc_hpp: Path) -> Dict[int, str]:
    """Returns {class id: sprite name in lower case} for every JT_ entry with a sprite."""
    out: Dict[int, str] = {}
    inside = False
    value = -1
    for raw in Path(npc_hpp).read_text(encoding="utf-8", errors="replace").splitlines():
        if not inside:
            if _ENUM_START.match(raw):
                inside = True
            continue
        line = raw.strip()
        if line.startswith("};"):
            break
        if not line or line.startswith("{") or line.startswith("//") or line.startswith("#"):
            continue
        m = _ITEM.match(line)
        if not m:
            continue
        name, explicit = m.group(1), m.group(2)
        value = int(explicit) if explicit is not None else value + 1
        if not name.startswith("JT_") or name in NO_SPRITE_NAMES or value < 0:
            continue
        # A name repeated in the enum (JT_4_M_TELEPORTER) keeps its first id.
        if value not in out:
            out[value] = name[3:].lower()
    return out
