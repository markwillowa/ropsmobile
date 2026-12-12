"""Map generator tests on hand-built GAT/GND/RSW/RSM/BMP files (no Gravity data).

Run: python3 -m unittest discover -s tools/assetgen/tests -v
"""

from __future__ import annotations

import json
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
sys.path.insert(0, str(TOOL))
sys.path.insert(0, str(HERE))

from mapgen import coords  # noqa: E402
from mapgen.binreader import FormatError, UnsupportedVersion  # noqa: E402
from mapgen.gat import parse_gat  # noqa: E402
from mapgen.glb import read_glb_json  # noqa: E402
from mapgen.gnd import parse_gnd  # noqa: E402
from mapgen.rsm import bake, parse_rsm  # noqa: E402
from mapgen.rsw import parse_rsw  # noqa: E402
from mapgen.textures import decode_bmp  # noqa: E402
from test_assetgen import make_grf  # noqa: E402


def name(s: str, n: int) -> bytes:
    raw = s.encode("cp949")
    return raw + b"\x00" * (n - len(raw))


def make_gat(w=4, h=4, version=(1, 2)):
    out = bytearray(b"GRAT" + bytes(version) + struct.pack("<II", w, h))
    for y in range(h):
        for x in range(w):
            raised = -5.0 * 2 if (x, y) == (2, 1) else 0.0  # cell (2, 1) is 2 cells higher (negative = up)
            out += struct.pack("<4f", raised, raised, raised, raised)
            out += struct.pack("<I", 1 if (x, y) == (3, 3) else (3 if (x, y) == (0, 3) else 0))
    return bytes(out)


def make_gnd(version=(1, 7)):
    w, h = 2, 2
    out = bytearray(b"GRGN" + bytes(version) + struct.pack("<IIf", w, h, 10.0))
    out += struct.pack("<II", 2, 80) + name("grass.bmp", 80) + name("grass.bmp", 80)  # duplicate name
    out += struct.pack("<iiii", 1, 8, 8, 1) + bytes([200] * 64) + bytes([0] * 192)
    out += struct.pack("<i", 1)
    out += struct.pack("<8f", 0, 1, 0, 1, 0, 0, 1, 1) + struct.pack("<HH", 1, 0) + bytes((255, 255, 255, 255))
    for y in range(h):
        for x in range(w):
            hh = -10.0 if (x, y) == (1, 0) else 0.0
            out += struct.pack("<4f", hh, hh, hh, hh)
            out += struct.pack("<iii", 0, 0 if (x, y) == (1, 0) and False else -1, 0 if (x, y) == (0, 0) else -1)
    return bytes(out)


def make_rsm(version=(1, 4)):
    out = bytearray(b"GRSM" + bytes(version) + struct.pack("<ii", 0, 0) + bytes([255]) + bytes(16))
    out += struct.pack("<i", 1) + name("wall.bmp", 40) + name("main", 40) + struct.pack("<i", 1)
    out += name("main", 40) + name("", 40) + struct.pack("<ii", 1, 0)
    out += struct.pack("<9f", 1, 0, 0, 0, 1, 0, 0, 0, 1) + struct.pack("<3f", 0, 0, 0) + struct.pack("<3f", 0, 0, 0)
    out += struct.pack("<f3f3f", 0, 0, 0, 0, 1, 1, 1)
    verts = [(-5, 0, -5), (5, 0, -5), (5, -10, -5), (-5, -10, -5)]  # a 10x10 wall, up = negative y
    out += struct.pack("<i", 4) + b"".join(struct.pack("<3f", *v) for v in verts)
    out += struct.pack("<i", 4) + b"".join(bytes(4) + struct.pack("<2f", u, v) for u, v in ((0, 1), (1, 1), (1, 0), (0, 0)))
    out += struct.pack("<i", 2)
    for a, b, c in ((0, 1, 2), (0, 2, 3)):
        out += struct.pack("<6HHHii", a, b, c, a, b, c, 0, 0, 0, 0)
    out += struct.pack("<i", 0)  # rotation keyframes
    out += struct.pack("<i", 0)  # position keyframes (below 1.6)
    out += struct.pack("<i", 0)  # volume boxes
    return bytes(out)


def make_rsw(models):
    out = bytearray(b"GRSW" + bytes((1, 9)))
    out += name("", 40) + name("test.gnd", 40) + name("test.gat", 40) + name("", 40)
    out += struct.pack("<f", -5.0)  # water level (/5 = -1)
    out += struct.pack("<ifff", 0, 1.0, 2.0, 50.0) + struct.pack("<i", 3)
    out += struct.pack("<ii", 45, 45) + struct.pack("<3f3ff", 1, 1, 1, 0.3, 0.3, 0.3, 1.0)
    out += struct.pack("<4i", -500, 500, -500, 500)
    out += struct.pack("<i", len(models) + 1)
    for fname, pos, rot, scale in models:
        out += struct.pack("<i", 1) + name("obj", 40) + struct.pack("<ifi", 0, 1.0, 0)
        out += name(fname, 80) + name("", 80) + struct.pack("<3f3f3f", *pos, *rot, *scale)
    out += struct.pack("<i", 2) + name("lamp", 80) + struct.pack("<3f", 0, -10, 0) + struct.pack("<3if", 255, 200, 100, 30.0)
    return bytes(out)


def make_bmp(w=4, h=4):
    stride = ((w * 24 + 31) // 32) * 4
    pix = bytearray()
    for y in range(h):
        row = bytearray()
        for x in range(w):
            row += bytes((255, 0, 255)) if (x, y) == (0, 0) else bytes((30, 160, 60))  # BGR; one magenta pixel
        pix += row + bytes(stride - len(row))
    hdr = struct.pack("<2sIHHI", b"BM", 54 + len(pix), 0, 0, 54)
    info = struct.pack("<IiiHHIIiiII", 40, w, h, 1, 24, 0, len(pix), 2835, 2835, 0, 0)
    return hdr + info + bytes(pix)


class Readers(unittest.TestCase):
    def test_gat(self):
        g = parse_gat(make_gat())
        self.assertEqual((g.width, g.height), (4, 4))
        self.assertAlmostEqual(g.heights[(2 + 1 * 4) * 4], -2.0)  # -10 / 5
        self.assertTrue(g.walkable(0, 0))
        self.assertFalse(g.walkable(3, 3))
        self.assertTrue(g.walkable(0, 3))  # type 3 = walkable water
        self.assertEqual(g.counts(), (15, 1, 1))

    def test_gnd(self):
        g = parse_gnd(make_gnd())
        self.assertEqual(g.textures, ["grass.bmp"])  # duplicate names merged
        self.assertEqual(g.tiles[0].texture, 0)
        self.assertEqual(g.tiles[0].color, (255, 255, 255, 255))
        self.assertAlmostEqual(g.surfaces[1].heights[0], -2.0)
        self.assertEqual(g.surfaces[0].tile_right, 0)

    def test_rsw(self):
        r = parse_rsw(make_rsw([("a.rsm", (1, 0, 2), (0, 90, 0), (5, 5, 5))]))
        self.assertEqual(len(r.models), 1)
        self.assertEqual(r.models[0].position, [0.2, 0.0, 0.4])
        self.assertEqual(r.models[0].scale, [1.0, 1.0, 1.0])
        self.assertAlmostEqual(r.water["level"], -1.0)
        self.assertEqual(len(r.lights), 1)

    def test_rsm_bake_centres_and_tops(self):
        m = parse_rsm(make_rsm())
        groups = bake(m)
        pos = groups[0]["positions"]
        self.assertEqual(len(pos), 6)
        self.assertAlmostEqual(max(p[1] for p in pos), 0.0)    # bottom (largest y, y grows down) on the ground
        self.assertAlmostEqual(min(p[1] for p in pos), -10.0)  # top 10 units up
        self.assertAlmostEqual(min(p[0] for p in pos), -5.0)   # centred on x

    def test_bad_files_are_rejected(self):
        with self.assertRaises(FormatError):
            parse_gat(b"NOPE" + bytes(20))
        with self.assertRaises(FormatError):
            parse_gat(make_gat()[:-10])                       # truncated
        with self.assertRaises(UnsupportedVersion):
            parse_gat(make_gat(version=(2, 0)))
        with self.assertRaises(UnsupportedVersion):
            parse_gnd(make_gnd(version=(2, 0)))
        with self.assertRaises(UnsupportedVersion):
            parse_rsm(make_rsm(version=(2, 2)))
        with self.assertRaises(FormatError):
            parse_rsm(make_rsm()[:60])

    def test_bmp_magenta_is_transparent(self):
        w, h, rgba, transparent = decode_bmp(make_bmp())
        self.assertTrue(transparent)
        # (0, 0) in the file is the bottom-left; top-down row 3
        self.assertEqual(rgba[(3 * 4 + 0) * 4 + 3], 0)
        self.assertEqual(tuple(rgba[0:4]), (60, 160, 30, 255))


class Coordinates(unittest.TestCase):
    def test_cell_centre_matches_gridcoords(self):
        self.assertEqual(coords.cell_center(0, 0), [0.5, 0.0, -0.5])
        self.assertEqual(coords.cell_center(155, 190, 2.0), [155.5, 2.0, -190.5])

    def test_ro_to_godot_flips_height_and_north(self):
        self.assertEqual(coords.to_godot([3.0, -2.0, 4.0]), [3.0, 2.0, -4.0])

    def test_instance_origin_is_map_centre_plus_offset(self):
        x = coords.instance_xform_godot([1.0, -2.0, 3.0], [0, 0, 0], [1, 1, 1], 10, 20)
        self.assertEqual([round(v, 5) for v in x[9:]], [11.0, 2.0, -23.0])
        self.assertEqual([round(v, 5) for v in x[:9]], [1, 0, 0, 0, 1, 0, 0, 0, 1])  # flip * flip = identity basis

    def test_rotation_about_y_keeps_up(self):
        x = coords.instance_xform_godot([0, 0, 0], [0, 90, 0], [1, 1, 1], 0, 0)
        self.assertAlmostEqual(x[4], 1.0)  # basis.y stays up

    def test_light_direction_is_unit(self):
        d = coords.light_direction(45, 45)
        self.assertAlmostEqual(sum(c * c for c in d), 1.0)


class MapCli(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        rsw = make_rsw([("house.rsm", (0, 0, 0), (0, 45, 0), (5, 5, 5)),
                        ("house.rsm", (2, 0, 2), (0, 0, 0), (5, 5, 5)),
                        ("missing.rsm", (0, 0, 0), (0, 0, 0), (5, 5, 5)),
                        ("new.rsm", (0, 0, 0), (0, 0, 0), (5, 5, 5))])
        files = {"data\\test.gat": (make_gat(), 1), "data\\test.gnd": (make_gnd(), 1), "data\\test.rsw": (rsw, 1),
                 "data\\model\\house.rsm": (make_rsm(), 1), "data\\model\\new.rsm": (make_rsm(version=(2, 2)), 1),
                 "data\\texture\\grass.bmp": (make_bmp(), 1)}
        make_grf(self.tmp / "data.grf", files)
        (self.tmp / "data.ini").write_text("[Data]\n0=data.grf\n")
        self.out = self.tmp / "build"

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_tool(self, *args):
        return subprocess.run([sys.executable, str(TOOL / "assetgen.py"), *args, "--client", str(self.tmp)],
                              capture_output=True, text=True)

    def test_map_info(self):
        r = self.run_tool("map-info", "--map", "test")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("4x4 cells", r.stdout)
        self.assertIn("15 walkable, 1 blocked, 1 water", r.stdout)
        self.assertIn("MISSING: data\\model\\missing.rsm", r.stdout)
        self.assertIn("UNSUPPORTED", r.stdout)
        self.assertIn("MISSING data\\texture\\wall.bmp", r.stdout)

    def test_build_map(self):
        r = self.run_tool("map", "--map", "test", "--out", str(self.out))
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)
        mdir = self.out / "maps" / "test"
        for f in ("terrain.glb", "walk.bin", "objects.json", "environment.json", "minimap.png", "map.json"):
            self.assertTrue((mdir / f).is_file(), f)
        self.assertFalse((self.out / "maps" / ".test.building").exists())

        terrain = read_glb_json((mdir / "terrain.glb").read_bytes())
        prim = terrain["meshes"][0]["primitives"][0]
        count = terrain["accessors"][prim["attributes"]["POSITION"]]["count"]
        self.assertEqual(count, 4 * 6 + 1 * 6)  # 4 top tiles + one right wall
        self.assertEqual(terrain["materials"][0]["alphaMode"], "MASK")  # magenta in grass.bmp
        self.assertIn("KHR_materials_unlit", terrain["extensionsUsed"])
        self.assertEqual(len(terrain["images"]), 1)
        pos_acc = terrain["accessors"][prim["attributes"]["POSITION"]]
        self.assertAlmostEqual(pos_acc["max"][1], 2.0)   # the raised tile is 2 cells up
        self.assertAlmostEqual(pos_acc["min"][2], -4.0)  # GND 2x2 tiles = 4 cells north

        walk = (mdir / "walk.bin").read_bytes()
        self.assertEqual(walk[:4], b"RWLK")
        magic, ver, cver, w, h, cell = struct.unpack_from("<4sHHIIf", walk, 0)
        self.assertEqual((ver, cver, w, h, cell), (1, coords.COORD_VERSION, 4, 4, 1.0))
        rec = 20 + (2 + 1 * 4) * 17
        self.assertEqual(walk[rec], 0)
        self.assertAlmostEqual(struct.unpack_from("<f", walk, rec + 1)[0], 2.0)  # up is positive in Godot
        self.assertEqual(len(walk), 20 + 16 * 17)

        objects = json.loads((mdir / "objects.json").read_text(encoding="utf-8"))
        self.assertEqual(len(objects["instances"]), 2)        # missing and RSM2 models left out
        self.assertEqual(len(objects["models"]), 1)           # one shared model for both houses
        self.assertEqual(objects["instances"][1]["xform"][9:], [2.4, 0.0, -2.4])
        model = self.out / "models" / f"{objects['models'][0]}.glb"
        mj = read_glb_json(model.read_bytes())
        self.assertEqual(mj["materials"][0]["name"], "missing:wall.bmp")

        info = json.loads((mdir / "map.json").read_text(encoding="utf-8"))
        self.assertEqual(info["requires"], [f"models/{objects['models'][0]}"])
        self.assertEqual(len(info["problems"]["models"]), 2)
        self.assertIn("model missing", r.stdout)

        man = json.loads((self.out / "maps" / "manifest.json").read_text(encoding="utf-8"))
        entry = man["resources"]["maps/test"]
        self.assertEqual(entry["requires"], info["requires"])
        self.assertEqual({f["path"] for f in entry["files"]},
                         {f"maps/test/{n}" for n in ("terrain.glb", "walk.bin", "objects.json", "environment.json", "minimap.png", "map.json")})
        mman = json.loads((self.out / "models" / "manifest.json").read_text(encoding="utf-8"))
        self.assertIn(info["requires"][0], mman["resources"])

        # incremental: models are reused, --skip-existing leaves the map
        r = self.run_tool("map", "--map", "test", "--out", str(self.out))
        self.assertEqual(r.returncode, 0, r.stderr)
        r = self.run_tool("map", "--map", "test", "--out", str(self.out), "--skip-existing")
        self.assertIn("already built", r.stdout)

    def test_unknown_map(self):
        r = self.run_tool("map", "--map", "nowhere", "--out", str(self.out))
        self.assertEqual(r.returncode, 1)
        self.assertIn("not in the client", r.stderr)


if __name__ == "__main__":
    unittest.main()
