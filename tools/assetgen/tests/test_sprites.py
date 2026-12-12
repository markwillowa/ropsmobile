"""Sprite pipeline tests on hand-built .spr/.act files (no Gravity data).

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

from act import parse_act  # noqa: E402
from pngio import decode_png, encode_png  # noqa: E402
from rosprite import Part, build_sheet  # noqa: E402
from spr import parse_spr  # noqa: E402
from test_assetgen import make_grf  # noqa: E402

RED = (200, 10, 10)
BLUE = (10, 10, 200)
GREEN = (10, 200, 10)


def make_spr_v21(indexed, rgba, palette):
    """indexed: list of (w, h, index bytes); rgba: list of (w, h, top-down RGBA bytes)."""
    out = bytearray(b"SP" + bytes((1, 2)) + struct.pack("<HH", len(indexed), len(rgba)))
    for w, h, pix in indexed:
        enc = bytearray()
        i = 0
        while i < len(pix):
            if pix[i] == 0:
                n = 1
                while i + n < len(pix) and pix[i + n] == 0 and n < 255:
                    n += 1
                enc += bytes((0, n))
                i += n
            else:
                enc.append(pix[i])
                i += 1
        out += struct.pack("<HHH", w, h, len(enc)) + enc
    for w, h, pix in rgba:
        out += struct.pack("<hh", w, h)
        for y in range(h - 1, -1, -1):  # stored bottom-up, A B G R
            for x in range(w):
                r, g, b, a = pix[(y * w + x) * 4:(y * w + x) * 4 + 4]
                out += bytes((a, b, g, r))
    pal = bytearray(1024)
    for i, (r, g, b) in enumerate(palette):
        pal[i * 4:i * 4 + 3] = bytes((r, g, b))
    return bytes(out + pal)


def make_act_v25(actions, delays):
    """actions: list of frames; frame = (layers, anchors); layer = (x, y, idx, mirror, spr_type)."""
    out = bytearray(b"AC" + bytes((5, 2)) + struct.pack("<H", len(actions)) + b"\x00" * 10)
    for frames in actions:
        out += struct.pack("<I", len(frames))
        for layers, anchors in frames:
            out += b"\x00" * 32 + struct.pack("<I", len(layers))
            for x, y, idx, mirror, spr_type in layers:
                out += struct.pack("<iiii", x, y, idx, mirror) + bytes((255, 255, 255, 255))
                out += struct.pack("<ffiiii", 1.0, 1.0, 0, spr_type, 0, 0)
            out += struct.pack("<i", -1) + struct.pack("<i", len(anchors))
            for ax, ay in anchors:
                out += struct.pack("<iiii", 0, ax, ay, 0)
    out += struct.pack("<i", 0)
    for d in delays:
        out += struct.pack("<f", d / 25.0)
    return bytes(out)


def body_files():
    # 4x6 red body (palette index 1), with one transparent pixel run to exercise RLE
    pix = bytes([0, 1, 1, 1] + [1] * 20)
    spr = make_spr_v21([(4, 6, pix)], [], [(0, 0, 0), RED])
    actions = []
    for g in range(13):
        for d in range(8):
            n = 2 if g == 1 else 1
            mirror = 1 if d == 6 else 0
            actions.append([([(0, -3, 0, mirror, 0)], [(0, -6)]) for _ in range(n)])
    return spr, make_act_v25(actions, [96.0] * len(actions))


def head_files(color):
    rgba = bytes(list(color) + [255]) * 2 + bytes(list(GREEN) + [255]) * 2  # top row colour, bottom green
    spr = make_spr_v21([], [(2, 2, rgba)], [])
    actions = [[([(0, 0, 0, 0, 1)], [(0, 1)])] for _ in range(104)]
    return spr, make_act_v25(actions, [150.0] * 104)


def head_files_indexed(color):
    """Like head_files, but an indexed (palette) frame, as real hair sprites are."""
    spr = make_spr_v21([(2, 2, bytes([1, 1, 2, 2]))], [], [(0, 0, 0), color, GREEN])
    actions = [[([(0, 0, 0, 0, 0)], [(0, 1)])] for _ in range(104)]
    return spr, make_act_v25(actions, [150.0] * 104)


YELLOW = (250, 200, 0)


def pixel(sheet, sw, x, y):
    i = (y * sw + x) * 4
    return tuple(sheet[i:i + 4])


class SprActParsing(unittest.TestCase):
    def test_spr_indexed_rle_and_rgba(self):
        spr = parse_spr(make_spr_v21([(4, 6, bytes([0, 1, 1, 0] + [1] * 20))],
                                     [(2, 2, bytes((1, 2, 3, 255, 4, 5, 6, 0, 7, 8, 9, 128, 1, 1, 1, 255)))],
                                     [(0, 0, 0), RED]))
        self.assertAlmostEqual(spr.version, 2.1)
        f = spr.indexed[0]
        self.assertEqual((f.width, f.height), (4, 6))
        self.assertEqual(f.rgba[0:4], b"\x00\x00\x00\x00")       # index 0 transparent
        self.assertEqual(tuple(f.rgba[4:8]), RED + (255,))
        r = spr.rgba[0]
        self.assertEqual(tuple(r.rgba[0:4]), (1, 2, 3, 255))     # flipped back to top-down
        self.assertEqual(tuple(r.rgba[4:8]), (0, 0, 0, 0))       # alpha 0 cleared
        self.assertEqual(tuple(r.rgba[8:12]), (7, 8, 9, 128))

    def test_act_layers_anchors_delays(self):
        _, act_bytes = body_files()
        act = parse_act(act_bytes)
        self.assertAlmostEqual(act.version, 2.5)
        self.assertEqual(len(act.actions), 104)
        self.assertEqual(len(act.actions[8].frames), 2)
        layer = act.actions[6].frames[0].layers[0]
        self.assertEqual((layer.x, layer.y, layer.index, layer.mirror), (0, -3, 0, True))
        self.assertEqual(act.actions[0].frames[0].anchors, [(0, -6)])
        self.assertAlmostEqual(act.actions[0].delay_ms, 96.0, places=3)

    def test_png_roundtrip(self):
        data = bytes(range(256)) * 3  # 8x24 RGBA
        self.assertEqual(decode_png(encode_png(8, 24, data)), (8, 24, data))


class SheetBuilding(unittest.TestCase):
    def test_head_sits_on_body_anchor(self):
        b_spr, b_act = body_files()
        h_spr, h_act = head_files(BLUE)
        w, h, sheet, meta = build_sheet(Part(parse_spr(b_spr), parse_act(b_act), True),
                                        Part(parse_spr(h_spr), parse_act(h_act), False))
        ox, oy = meta["origin"]
        idle = meta["actions"]["idle"]["dirs"][0][0]
        cw, ch = meta["cell"]
        cx, cy = (idle % meta["columns"]) * cw, (idle // meta["columns"]) * ch
        # body: 4x6 centred on (0, -3) -> x -2..1, y -6..-1; row 0 is clear only at x -2
        self.assertEqual(pixel(sheet, w, cx + ox - 2, cy + oy - 6)[3], 0)
        self.assertEqual(pixel(sheet, w, cx + ox - 1, cy + oy - 6), RED + (255,))
        self.assertEqual(pixel(sheet, w, cx + ox - 2, cy + oy - 1), RED + (255,))
        # head: offset = body anchor (0,-6) - head anchor (0,1) = (0,-7); 2x2 -> x -1..0, y -8..-7
        self.assertEqual(pixel(sheet, w, cx + ox - 1, cy + oy - 8), BLUE + (255,))
        self.assertEqual(pixel(sheet, w, cx + ox, cy + oy - 7), GREEN + (255,))
        self.assertEqual(sorted(meta["actions"]), sorted(
            ["idle", "walk", "sit", "pickup", "ready", "attack", "hurt", "freeze",
             "dead", "freeze2", "attack2", "attack3", "cast"]))
        self.assertEqual(len(meta["actions"]["walk"]["dirs"][3]), 2)
        self.assertEqual(len(meta["actions"]["idle"]["dirs"]), 8)
        # direction 6 is the mirrored body: a different cell from direction 0
        self.assertNotEqual(meta["actions"]["idle"]["dirs"][6][0], idle)


class SpriteCli(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        b_spr, b_act = body_files()
        files = {}
        for folder in ("남",):
            files[f"data\\sprite\\인간족\\몸통\\{folder}\\초보자_{folder}.spr"] = (b_spr, 0x01)
            files[f"data\\sprite\\인간족\\몸통\\{folder}\\초보자_{folder}.act"] = (b_act, 0x01)
            files[f"data\\sprite\\인간족\\몸통\\{folder}\\검사_{folder}.spr"] = (b_spr, 0x01)
            files[f"data\\sprite\\인간족\\몸통\\{folder}\\검사_{folder}.act"] = (b_act, 0x01)
            for hair, color in ((1, BLUE), (3, GREEN)):
                h_spr, h_act = head_files_indexed(color) if hair == 1 else head_files(color)
                files[f"data\\sprite\\인간족\\머리통\\{folder}\\{hair}_{folder}.spr"] = (h_spr, 0x01)
                files[f"data\\sprite\\인간족\\머리통\\{folder}\\{hair}_{folder}.act"] = (h_act, 0x01)
            # hair 1, colour 2: palette index 1 becomes yellow (hair 3 has no colour 2 palette)
            pal = bytearray(1024)
            pal[4:8] = bytes(YELLOW) + b"\x00"
            pal[8:12] = bytes(GREEN) + b"\x00"
            files[f"data\\palette\\머리\\머리1_{folder}_2.pal"] = (bytes(pal), 0x01)
        make_grf(self.tmp / "data.grf", files)
        (self.tmp / "data.ini").write_text("[Data]\n0=data.grf\n")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_tool(self, *extra):
        return subprocess.run([sys.executable, str(TOOL / "assetgen.py"), "sprite", "--client", str(self.tmp),
                               "--out", str(self.tmp / "out"), *extra], capture_output=True, text=True)

    def test_writes_one_sheet_per_found_hair(self):
        r = self.run_tool("--sex", "m")
        self.assertEqual(r.returncode, 0, r.stderr)
        names = sorted(p.name for p in (self.tmp / "out").iterdir())
        self.assertEqual(names, ["job0_m_hair1.json", "job0_m_hair1.png", "job0_m_hair3.json", "job0_m_hair3.png"])
        meta = json.loads((self.tmp / "out" / "job0_m_hair3.json").read_bytes().decode("utf-8"))
        self.assertIn("인간족", meta["source"]["body"])
        self.assertEqual((meta["job"], meta["sex"], meta["hair"]), (0, "m", 3))
        w, h, _ = decode_png((self.tmp / "out" / "job0_m_hair3.png").read_bytes())
        self.assertEqual(w, meta["columns"] * meta["cell"][0])

    def test_several_jobs_and_skip_existing(self):
        r = self.run_tool("--sex", "m", "--job", "0,1", "--hair", "1")
        self.assertEqual(r.returncode, 0, r.stderr)
        names = sorted(p.name for p in (self.tmp / "out").iterdir())
        self.assertEqual(names, ["job0_m_hair1.json", "job0_m_hair1.png", "job1_m_hair1.json", "job1_m_hair1.png"])
        meta = json.loads((self.tmp / "out" / "job1_m_hair1.json").read_bytes().decode("utf-8"))
        self.assertIn("검사_남", meta["source"]["body"])
        r = self.run_tool("--sex", "m", "--job", "0,1", "--hair", "1,3", "--skip-existing")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("2 sheet(s)", r.stdout)  # only the two hair 3 sheets are new

    def test_hair_colour_sheets_use_the_palette(self):
        r = self.run_tool("--sex", "m", "--hair", "1,3", "--hair-colors", "0,2")
        self.assertEqual(r.returncode, 1, r.stderr)  # hair 3 has no colour 2 palette
        self.assertIn("colour 2", r.stderr)
        names = sorted(p.name for p in (self.tmp / "out").iterdir() if p.suffix == ".png")
        self.assertEqual(names, ["job0_m_hair1.png", "job0_m_hair1_c2.png", "job0_m_hair3.png"])
        meta = json.loads((self.tmp / "out" / "job0_m_hair1_c2.json").read_bytes().decode("utf-8"))
        self.assertEqual(meta["hair_color"], 2)
        self.assertIn("머리1_남_2.pal", meta["source"]["palette"])

        def pixels(name):
            w, h, rgba = decode_png((self.tmp / "out" / name).read_bytes())
            return {tuple(rgba[i:i + 3]) for i in range(0, len(rgba), 4) if rgba[i + 3]}
        self.assertIn(YELLOW, pixels("job0_m_hair1_c2.png"))
        self.assertNotIn(BLUE, pixels("job0_m_hair1_c2.png"))
        self.assertIn(BLUE, pixels("job0_m_hair1.png"))
        self.assertNotIn(YELLOW, pixels("job0_m_hair1.png"))

    def test_unknown_job_needs_body(self):
        r = self.run_tool("--job", "9999")
        self.assertEqual(r.returncode, 2)
        self.assertIn("--body", r.stderr)

    def test_missing_female_body_fails_clearly(self):
        r = self.run_tool("--sex", "f")
        self.assertEqual(r.returncode, 1)
        self.assertIn("not found", r.stderr)


MOB_DB = """Header:
  Type: MOB_DB
  Version: 5

Body:
  - Id: 1001
    AegisName: SCORPION
    Name: Scorpion
    Level: 24
  - Id: 1002
    AegisName: PORING
    Name: Poring
    Drops:
      - Item: Jellopy
"""


def mob_files():
    pix = bytes([0, 1, 1, 1] + [1] * 20)
    spr = make_spr_v21([(4, 6, pix)], [], [(0, 0, 0), RED])
    actions = []
    for g in range(5):
        for d in range(8):
            actions.append([([(0, -3, 0, 0, 0)], []) for _ in range(3 if g == 0 else 2)])
    return spr, make_act_v25(actions, [120.0] * 40)


class MobCli(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        spr, act = mob_files()
        make_grf(self.tmp / "data.grf", {
            "data\\sprite\\몬스터\\poring.spr": (spr, 0x01),
            "data\\sprite\\몬스터\\poring.act": (act, 0x01),
            "data\\sprite\\몬스터\\scorp_x.spr": (spr, 0x01),
            "data\\sprite\\몬스터\\scorp_x.act": (act, 0x01),
        })
        (self.tmp / "data.ini").write_text("[Data]\n0=data.grf\n")
        (self.tmp / "mob_db.yml").write_text(MOB_DB, encoding="utf-8")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_tool(self, *extra):
        return subprocess.run([sys.executable, str(TOOL / "assetgen.py"), "mob", "--client", str(self.tmp),
                               "--mob-db", str(self.tmp / "mob_db.yml"), "--out", str(self.tmp / "out"), *extra],
                              capture_output=True, text=True)

    def test_builds_found_and_reports_missing(self):
        r = self.run_tool()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("MISSING 1001 SCORPION (scorpion)", r.stderr)
        meta = json.loads((self.tmp / "out" / "mob1002.json").read_bytes().decode("utf-8"))
        self.assertEqual((meta["mob_id"], meta["aegis_name"], meta["name"]), (1002, "PORING", "Poring"))
        self.assertEqual(sorted(meta["actions"]), ["attack", "dead", "hurt", "idle", "walk"])
        self.assertEqual(len(meta["actions"]["idle"]["dirs"][0]), 3)  # monsters animate idle over time
        self.assertAlmostEqual(meta["actions"]["walk"]["delay_ms"], 120.0, places=2)
        self.assertFalse((self.tmp / "out" / "mob1001.json").exists())

    def test_sprite_name_override_and_skip_existing(self):
        (self.tmp / "names.txt").write_text("# id sprite\n1001 scorp_x\n")
        r = self.run_tool("--ids", "1001", "--sprite-names", str(self.tmp / "names.txt"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue((self.tmp / "out" / "mob1001.png").exists())
        r = self.run_tool("--ids", "1001-1002", "--skip-existing")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("1 already there", r.stdout)


NPC_HPP = """#define START_NPC_NUM 110000000

enum e_job_types
{
	NPC_RANGE1_START = 44,
	JT_WARPNPC,
	JT_1_ETC_01,
	JT_1_M_01, // a comment
	JT_HIDDEN_WARP_NPC = 139,
	NPC_RANGE2_START = 400,
	JT_4_M_MUT2,
	NPC_RANGE2_END,
	JT_INVISIBLE = 32767,
	JT_FAKENPC = -1
};
"""


class NpcDb(unittest.TestCase):
    def test_enum_values_and_skipped_looks(self):
        from npcdb import read_npc_ids
        tmp = Path(tempfile.mkdtemp())
        try:
            (tmp / "npc.hpp").write_text(NPC_HPP, encoding="utf-8")
            self.assertEqual(read_npc_ids(tmp / "npc.hpp"), {46: "1_etc_01", 47: "1_m_01", 401: "4_m_mut2"})
        finally:
            shutil.rmtree(tmp)

    def test_real_rathena_header(self):
        from npcdb import read_npc_ids
        hpp = TOOL.parent.parent / "rathena" / "src" / "map" / "npc.hpp"
        if not hpp.exists():
            self.skipTest("rathena checkout not present")
        ids = read_npc_ids(hpp)
        self.assertEqual(ids[117], "4_f_kafra1")
        self.assertNotIn(45, ids)  # warp portal
        self.assertNotIn(32767, ids)


class NpcCli(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        spr, act = mob_files()
        make_grf(self.tmp / "data.grf", {
            "data\\sprite\\npc\\1_etc_01.spr": (spr, 0x01),
            "data\\sprite\\npc\\1_etc_01.act": (act, 0x01),
            "data\\sprite\\npc\\mut_x.spr": (spr, 0x01),
            "data\\sprite\\npc\\mut_x.act": (act, 0x01),
        })
        (self.tmp / "data.ini").write_text("[Data]\n0=data.grf\n")
        (self.tmp / "npc.hpp").write_text(NPC_HPP, encoding="utf-8")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def run_tool(self, *extra):
        return subprocess.run([sys.executable, str(TOOL / "assetgen.py"), "npc", "--client", str(self.tmp),
                               "--npc-hpp", str(self.tmp / "npc.hpp"), "--out", str(self.tmp / "out"), *extra],
                              capture_output=True, text=True)

    def test_builds_found_and_reports_missing(self):
        r = self.run_tool()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("MISSING 47 (1_m_01)", r.stderr)
        self.assertIn("MISSING 401 (4_m_mut2)", r.stderr)
        meta = json.loads((self.tmp / "out" / "npc46.json").read_bytes().decode("utf-8"))
        self.assertEqual((meta["npc_id"], meta["sprite_name"]), (46, "1_etc_01"))
        self.assertIn("idle", meta["actions"])
        self.assertFalse((self.tmp / "out" / "npc45.json").exists())

    def test_sprite_name_override_and_skip_existing(self):
        (self.tmp / "names.txt").write_text("401 mut_x\n")
        r = self.run_tool("--ids", "401", "--sprite-names", str(self.tmp / "names.txt"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue((self.tmp / "out" / "npc401.png").exists())
        r = self.run_tool("--ids", "46,401", "--sprite-names", str(self.tmp / "names.txt"), "--skip-existing")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("1 already there", r.stdout)
        self.assertTrue((self.tmp / "out" / "npc46.png").exists())


if __name__ == "__main__":
    unittest.main()
