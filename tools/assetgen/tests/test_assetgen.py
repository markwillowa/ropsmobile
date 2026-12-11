"""Tests for tools/assetgen. Run: python3 -m unittest discover -s tools/assetgen/tests

1. Known-answer: rathena's own des.cpp and grf_decode code (copied out of
   grfio.cpp at test time, not retyped) is compiled and must give byte-identical
   output to grfcrypt.decode on random data. Skipped without a C++ compiler or
   the rathena/ checkout.
2. Synthetic client: a GRF 0x200 with plain, header-encrypted and mixed entries,
   a CP949 Korean file name, data.ini ordering and a data/ override.
"""

from __future__ import annotations

import os
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
REPO = TOOL.parent.parent
sys.path.insert(0, str(TOOL))

import grfcrypt  # noqa: E402
from clientfs import ClientFS, read_data_ini  # noqa: E402
from grf import GrfArchive, GrfError  # noqa: E402

RATHENA_COMMON = REPO / "rathena" / "src" / "common"


def _compiler():
    for c in ("c++", "clang++", "g++"):
        if shutil.which(c):
            return c
    return None


HARNESS_MAIN = r"""
#include <cstdio>
#include <vector>
int main() {
    int flags, entry_len, len;
    while (std::scanf("%d %d %d", &flags, &entry_len, &len) == 3) {
        std::vector<unsigned char> buf(len);
        for (int i = 0; i < len; ++i) { unsigned v; std::scanf("%2x", &v); buf[i] = (unsigned char)v; }
        grf_decode(buf.data(), (size_t)len, (char)flags, entry_len);
        for (int i = 0; i < len; ++i) std::printf("%02x", buf[i]);
        std::printf("\n");
    }
    return 0;
}
"""


def build_rathena_harness(workdir: Path) -> Path:
    des = (RATHENA_COMMON / "des.cpp").read_text()
    des = des.replace('#include "des.hpp"', "")
    grfio = (RATHENA_COMMON / "grfio.cpp").read_text()
    start = grfio.index("static uint8_t grf_substitution")
    end = grfio.index("\n}\n", grfio.index("static void grf_decode(")) + 3
    prelude = (
        "#include <cstdint>\n#include <cstddef>\n"
        "typedef int32_t int32;\n"
        "#define ARRAYLENGTH(A) (sizeof(A)/sizeof((A)[0]))\n"
        "typedef struct BIT64 { uint8_t b[8]; } BIT64;\n"
        "#define FILELIST_TYPE_ENCRYPT_HEADER 0x04\n#define FILELIST_TYPE_ENCRYPT_MIXED 0x02\n"
    )
    src = workdir / "harness.cpp"
    src.write_text(prelude + des + "\n" + grfio[start:end] + HARNESS_MAIN)
    exe = workdir / "harness"
    subprocess.run([_compiler(), "-std=c++17", "-O1", "-o", str(exe), str(src)], check=True,
                   capture_output=True, text=True)
    return exe


@unittest.skipUnless(_compiler() and (RATHENA_COMMON / "grfio.cpp").exists(), "needs c++ and rathena/")
class KnownAnswerAgainstRathena(unittest.TestCase):
    def test_decode_matches_rathena(self):
        rng = random.Random(1234)
        cases = []
        for flags in (0x01 | grfcrypt.FLAG_ENCRYPT_HEADER, 0x01 | grfcrypt.FLAG_ENCRYPT_MIXED, 0x01):
            # lengths chosen to hit every mixed-mode cycle (1, 4, 5, 14, 15, 22...)
            for entry_len in (7, 64, 99, 160, 999, 1000, 4096, 9999, 10000, 54321, 123456, 1234567):
                aligned = (entry_len + 7) & ~7
                cases.append((flags, entry_len, bytes(rng.getrandbits(8) for _ in range(aligned))))
        with tempfile.TemporaryDirectory() as tmp:
            exe = build_rathena_harness(Path(tmp))
            stdin = "".join(f"{f} {n} {len(d)} {d.hex()}\n" for f, n, d in cases)
            out = subprocess.run([str(exe)], input=stdin, capture_output=True, text=True, check=True).stdout
        expected = out.split()
        self.assertEqual(len(expected), len(cases))
        for (flags, entry_len, data), want in zip(cases, expected):
            buf = bytearray(data)
            grfcrypt.decode(buf, flags, entry_len)
            self.assertEqual(buf.hex(), want, f"flags=0x{flags:02x} entry_len={entry_len}")


def make_grf(path: Path, files: dict) -> None:
    """Write a GRF 0x200. files: name -> (bytes, flags)."""
    body = bytearray()
    table = bytearray()
    for name, (data, flags) in files.items():
        comp = zlib.compress(data)
        aligned = (len(comp) + 7) & ~7
        buf = bytearray(comp + b"\x00" * (aligned - len(comp)))
        grfcrypt.encode(buf, flags, len(comp))
        offset = len(body)
        body += buf
        table += name.encode("cp949") + b"\x00"
        table += struct.pack("<IIIBI", len(comp), aligned, len(data), flags, offset)
    # one directory entry, which readers must skip
    table += b"data\\dir\x00" + struct.pack("<IIIBI", 0, 0, 0, 0x00, 0)
    count = len(files) + 1
    ctable = zlib.compress(bytes(table))
    seed = 0
    header = b"Master of Magic\x00" + b"\x00" * 14 + struct.pack("<IIII", len(body), seed, count + 7, 0x200)
    path.write_bytes(header + body + struct.pack("<II", len(ctable), len(table)) + ctable)


KOREAN = "data\\sprite\\인간족\\몸통\\남\\초보자_남.spr"


class SyntheticClient(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        rng = random.Random(7)
        self.big = bytes(rng.getrandbits(8) for _ in range(300_000))
        make_grf(self.tmp / "data.grf", {
            "data\\prontera.gat": (b"GRAT plain", 0x01),
            "data\\Prontera.RSW": (b"GRSW header-enc" * 50, 0x01 | grfcrypt.FLAG_ENCRYPT_HEADER),
            KOREAN: (self.big, 0x01 | grfcrypt.FLAG_ENCRYPT_MIXED),
            "data\\shared.txt": (b"from data.grf", 0x01),
            "data\\override.txt": (b"from data.grf", 0x01),
        })
        make_grf(self.tmp / "rdata.grf", {"data\\shared.txt": (b"from rdata.grf", 0x01)})
        (self.tmp / "DATA.INI").write_text("[Data]\n1=data.grf\n0=rdata.grf\n")
        (self.tmp / "data").mkdir()
        (self.tmp / "data" / "override.txt").write_bytes(b"from data folder")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_data_ini_order(self):
        self.assertEqual(read_data_ini(self.tmp / "DATA.INI"), ["rdata.grf", "data.grf"])

    def test_reads_all_encryption_modes(self):
        with GrfArchive(self.tmp / "data.grf") as g:
            self.assertEqual(len(g.entries), 5)  # directory entry skipped
            self.assertEqual(g.read("DATA/PRONTERA.GAT"), b"GRAT plain")
            self.assertEqual(g.read("data\\prontera.rsw"), b"GRSW header-enc" * 50)
            self.assertEqual(g.read(KOREAN), self.big)
            self.assertEqual(g.get(KOREAN).name, KOREAN)

    def test_lookup_order(self):
        with ClientFS(self.tmp) as fs:  # data.ini found case-insensitively
            self.assertEqual(fs.read("data\\shared.txt"), b"from rdata.grf")
            self.assertEqual(fs.read("data\\override.txt"), b"from data folder")
            self.assertEqual(fs.resolve("data\\override.txt").label, "data/")
            self.assertIsNone(fs.resolve("data\\nope.txt"))
            self.assertEqual(len(dict(fs.iter_files())), 5)
        with ClientFS(self.tmp, use_data_folder=False) as fs:
            self.assertEqual(fs.read("data\\override.txt"), b"from data.grf")

    def test_unsupported_version_is_reported(self):
        p = self.tmp / "new.grf"
        raw = bytearray((self.tmp / "data.grf").read_bytes())
        raw[0x2a:0x2e] = struct.pack("<I", 0x300)
        p.write_bytes(raw)
        with self.assertRaisesRegex(GrfError, "0x300"):
            GrfArchive(p)

    def test_cli_extract(self):
        out = self.tmp / "out"
        r = subprocess.run([sys.executable, str(TOOL / "assetgen.py"), "extract", "--client", str(self.tmp),
                            "--ext", "spr,gat", "--out", str(out)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((out / "data/prontera.gat").read_bytes(), b"GRAT plain")
        self.assertEqual((out / "data/sprite/인간족/몸통/남/초보자_남.spr").read_bytes(), self.big)


if __name__ == "__main__":
    unittest.main()
