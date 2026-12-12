"""Writes the synthetic test map used by the Godot tests (tests/fixtures/mapbuild): the same hand-made
GAT/GND/RSW/RSM/BMP files as test_mapgen.py, run through the real map builder. No Gravity data.

Run from the repo root after changing the map format:  python3 tools/assetgen/tests/make_map_fixture.py
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from test_assetgen import make_grf  # noqa: E402
from test_mapgen import make_bmp, make_gat, make_gnd, make_rsm, make_rsw  # noqa: E402

REPO = HERE.parent.parent.parent
OUT = REPO / "tests" / "fixtures" / "mapbuild"


def main() -> int:
    tmp = Path(tempfile.mkdtemp())
    try:
        rsw = make_rsw([("house.rsm", (0, 0, 0), (0, 45, 0), (5, 5, 5)), ("house.rsm", (2, 0, 2), (0, 0, 0), (5, 5, 5))])
        files = {"data\\test.gat": (make_gat(), 1), "data\\test.gnd": (make_gnd(), 1), "data\\test.rsw": (rsw, 1),
                 "data\\model\\house.rsm": (make_rsm(), 1), "data\\texture\\grass.bmp": (make_bmp(), 1),
                 "data\\texture\\wall.bmp": (make_bmp(), 1)}
        make_grf(tmp / "data.grf", files)
        (tmp / "data.ini").write_text("[Data]\n0=data.grf\n")
        if OUT.exists():
            shutil.rmtree(OUT)
        r = subprocess.run([sys.executable, str(REPO / "tools" / "assetgen" / "assetgen.py"), "map", "--client", str(tmp),
                            "--map", "test", "--out", str(OUT)], capture_output=True, text=True)
        print(r.stdout + r.stderr)
        for junk in OUT.glob(".manifest_cache.json"):
            junk.unlink()
        return r.returncode
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    sys.exit(main())
