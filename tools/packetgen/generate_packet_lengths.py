#!/usr/bin/env python3
"""Generate the server->client packet length table from an rAthena checkout.

The client needs to know how long every packet the server can send is, so it can
split the TCP byte stream into packets and skip the ones it does not handle.
This script derives that table from the rAthena source itself, for one PACKETVER:

1. Every `struct PACKET_<NAME>` with a DEFINE_PACKET_HEADER in src/common/packets.hpp
   (login/char) and src/map/packets.hpp + packets_struct.hpp (map). The header ID
   and `sizeof` come from compiling those headers with the chosen PACKETVER, so all
   `#if PACKETVER...` blocks resolve exactly as in the server build. A struct whose
   second field is its length field (packetLength, PacketLength, packetLen, ...)
   is variable-length (-1).
2. Every `packet(id, len)` entry in src/map/clif_packetdb.hpp (older packets the
   server sends with packet_len()), also compiled with the same PACKETVER.
3. Packets written with a hard-coded ID (`WFIFOW(fd,0) = 0x....`) that steps 1-2 did
   not cover, using the length of the following WFIFOSET/WBUFSET call.

Only server->client directions are kept from step 1 (AC_, HC_, SC_, ZC_ prefixes).
When a struct and a packet_db entry disagree, the struct wins (rAthena sends it with
sizeof) and the conflict is listed in the output for review.

Usage:
    python3 tools/packetgen/generate_packet_lengths.py --rathena ../rathena \
        --packetver 20211103 --out scripts/protocol/generated/rathena_20211103_lengths.gd

Requires a C++17 compiler (c++/clang++/g++) on PATH. Defines PRERE because the
target server is pre-renewal (it does not change packet layouts).
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

SERVER_PREFIXES = ("AC_", "HC_", "SC_", "ZC_")
LEN_FIELD = re.compile(r"^(packet_?len(gth)?|len(gth)?)$", re.IGNORECASE)


def find_compiler(explicit):
    for cand in [explicit, os.environ.get("CXX"), "c++", "clang++", "g++"]:
        if cand and shutil.which(cand):
            return cand
    sys.exit("No C++ compiler found (set --cxx or CXX).")


def include_flags(rathena):
    src = os.path.join(rathena, "src")
    third = os.path.join(rathena, "3rdparty")
    dirs = [
        src,
        os.path.join(src, "map"),
        third,
        os.path.join(third, "rapidyaml", "src"),
        os.path.join(third, "rapidyaml", "ext", "c4core", "src"),
        os.path.join(third, "libconfig"),
        os.path.join(third, "httplib"),
        os.path.join(third, "json", "include"),
        os.path.join(third, "mysql", "include"),
    ]
    return ["-I" + d for d in dirs if os.path.isdir(d)]


def run(cmd, **kw):
    res = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if res.returncode != 0:
        sys.stderr.write(res.stdout + res.stderr)
        sys.exit("Command failed: " + " ".join(cmd[:3]) + " ...")
    return res.stdout


def preprocess(cxx, flags, tu_text, workdir):
    path = os.path.join(workdir, "pp.cpp")
    with open(path, "w") as f:
        f.write(tu_text)
    return run([cxx, "-std=c++17", "-E", "-P"] + flags + [path])


def struct_bodies(pp_text):
    """Map struct name -> list of member declarations, from preprocessed text."""
    out = {}
    for m in re.finditer(r"struct\s+PACKET_(\w+)\s*\{", pp_text):
        # Brace-match so nested struct members and structs packed via #pragma pack
        # (no __attribute__) are read correctly.
        depth, i = 1, m.end()
        while depth and i < len(pp_text):
            if pp_text[i] == "{":
                depth += 1
            elif pp_text[i] == "}":
                depth -= 1
            i += 1
        body = pp_text[m.end():i - 1]
        members = [s.strip() for s in body.split(";") if s.strip()]
        out[m.group(1)] = members
    return out


RAW_SEND = re.compile(r"W(?:FIFO|BUF)W\(\s*\w+\s*,\s*0\s*\)\s*=\s*(0x[0-9a-fA-F]+)\s*;")
RAW_SET = re.compile(r"W(?:FIFO|BUF)SET\(\s*\w+\s*,\s*(?:(\d+)|packet_len\(\s*(0x[0-9a-fA-F]+)\s*\))\s*\)")


def audit_raw_sends(rathena, table, source):
    """Find packets the servers write with a hard-coded ID (no struct) and add any
    the table is missing, using the length passed to the following W*SET call."""
    unresolved = []
    for sub in ("map", "char", "login"):
        folder = os.path.join(rathena, "src", sub)
        for fn in sorted(os.listdir(folder)):
            if not fn.endswith(".cpp"):
                continue
            lines = open(os.path.join(folder, fn), errors="replace").read().split("\n")
            for idx, line in enumerate(lines):
                m = RAW_SEND.search(line)
                if not m:
                    continue
                pid = int(m.group(1), 16)
                if pid >= 0x2000 or pid in table:
                    continue  # inter-server packet, or already known
                length = None
                for nxt in lines[idx:idx + 40]:
                    s = RAW_SET.search(nxt)
                    if s:
                        length = int(s.group(1)) if s.group(1) else table.get(int(s.group(2), 16))
                        break
                where = "%s/%s:%d" % (sub, fn, idx + 1)
                if length is None:
                    unresolved.append("0x%04X at %s" % (pid, where))
                else:
                    table[pid] = length
                    source[pid] = "raw send " + where
    return unresolved


def is_variable(members):
    if len(members) < 2:
        return False
    parts = members[1].split()
    if len(parts) != 2 or parts[0] not in ("int16", "uint16", "int16_t", "uint16_t"):
        return False
    return bool(LEN_FIELD.match(parts[1]))


def compile_and_run(cxx, flags, src, workdir, name):
    cpp = os.path.join(workdir, name + ".cpp")
    exe = os.path.join(workdir, name)
    with open(cpp, "w") as f:
        f.write(src)
    run([cxx, "-std=c++17", "-w", "-o", exe] + flags + [cpp])
    return run([exe])


def collect_structs(cxx, flags, header, workdir, tag):
    tu = '#include <cstdio>\n#include %s\n' % header
    pp = preprocess(cxx, flags, tu, workdir)
    headers = dict(re.findall(r"const\s+int16\s+HEADER_(\w+)\s*=\s*([^;]+);", pp))
    bodies = struct_bodies(pp)
    lines = []
    for name in sorted(headers):
        if name in bodies:
            lines.append('printf("%s %%d %%zu\\n", (int)(uint16)HEADER_%s, sizeof(struct PACKET_%s));' % (name, name, name))
    prog = tu + "int main(){\n" + "\n".join(lines) + "\nreturn 0;}\n"
    result = {}
    for row in compile_and_run(cxx, flags, prog, workdir, "structs_" + tag).split("\n"):
        if not row.strip():
            continue
        name, pid, size = row.split()
        result[name] = {"id": int(pid), "len": -1 if is_variable(bodies[name]) else int(size)}
    missing = sorted(n for n in headers if n not in bodies)
    return result, missing


def collect_packetdb(cxx, flags, rathena, workdir):
    db = os.path.join(rathena, "src", "map", "clif_packetdb.hpp")
    src = """#include <cstdio>
#include <map>
#include <string>
#include "map/packets.hpp"
static std::map<int, std::pair<int, bool>> g_db;
static void add_entry(int cmd, int len, const char* rest) {
    bool parse = std::string(rest).rfind("nullptr", 0) != 0;
    g_db[cmd & 0xFFFF] = {len, parse};
}
#define packetdb_addpacket(cmd, len, ...) add_entry((int)(cmd), (int)(len), #__VA_ARGS__)
int main(){
#include "%s"
for (auto& kv : g_db) printf("%%d %%d %%d\\n", kv.first, kv.second.first, kv.second.second ? 1 : 0);
return 0;}
""" % db
    out = {}
    for row in compile_and_run(cxx, flags, src, workdir, "packetdb").split("\n"):
        if row.strip():
            pid, length, parse = (int(x) for x in row.split())
            out[pid] = {"len": length, "client_parse": bool(parse)}
    return out


def git_rev(rathena):
    try:
        return run(["git", "-C", rathena, "rev-parse", "HEAD"]).strip()
    except SystemExit:
        return "unknown"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rathena", required=True, help="path to the rAthena checkout your server is built from")
    ap.add_argument("--packetver", required=True, type=int)
    ap.add_argument("--out", required=True, help="output .gd file")
    ap.add_argument("--cxx", default=None)
    args = ap.parse_args()

    rathena = os.path.abspath(args.rathena)
    cxx = find_compiler(args.cxx)
    flags = ["-DPACKETVER=%d" % args.packetver, "-DPRERE"] + include_flags(rathena)

    with tempfile.TemporaryDirectory() as work:
        common, common_missing = collect_structs(cxx, flags, "<common/packets.hpp>", work, "common")
        mapside, map_missing = collect_structs(cxx, flags, '"map/packets.hpp"', work, "map")
        packetdb = collect_packetdb(cxx, flags, rathena, work)

    table = {}
    source = {}
    for pid, e in packetdb.items():
        if e["client_parse"]:
            continue  # parseable_packet: client->server only
        table[pid] = e["len"]
        source[pid] = "clif_packetdb"

    conflicts = []
    for structs in (common, mapside):
        for name, e in sorted(structs.items()):
            if not name.startswith(SERVER_PREFIXES):
                continue
            pid = e["id"] & 0xFFFF
            if pid in table and table[pid] != e["len"]:
                conflicts.append("0x%04X %s: struct %d vs %s %d" % (pid, name, e["len"], source[pid], table[pid]))
            table[pid] = e["len"]
            source[pid] = name

    unresolved = audit_raw_sends(rathena, table, source)

    rev = git_rev(rathena)
    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w") as f:
        f.write("# GENERATED by tools/packetgen/generate_packet_lengths.py -- do not edit by hand.\n")
        f.write("# rAthena revision: %s\n# PACKETVER: %d (PRERE defined)\n" % (rev, args.packetver))
        f.write("# Server->client packet lengths; -1 = variable length ([id:u16][len:u16]...).\n")
        f.write("# %d entries.\n" % len(table))
        if conflicts:
            f.write("# Conflicts resolved in favour of the struct (review if a packet misframes):\n")
            for c in conflicts:
                f.write("#   %s\n" % c)
        f.write("extends RefCounted\n\n")
        f.write('const RATHENA_REVISION := "%s"\n' % rev)
        f.write("const PACKETVER := %d\n\n" % args.packetver)
        f.write("const LENGTHS := {\n")
        for pid in sorted(table):
            f.write("\t0x%04X: %d, # %s\n" % (pid, table[pid], source[pid]))
        f.write("}\n")

    print("Wrote %d entries to %s (rAthena %s, PACKETVER %d)" % (len(table), args.out, rev[:10], args.packetver))
    if conflicts:
        print("%d struct/packet_db conflicts (struct used):" % len(conflicts))
        for c in conflicts:
            print("  " + c)
    if unresolved:
        print("Hard-coded server packets whose length could not be read (not in table): " + ", ".join(unresolved))
    skipped = [n for n in common_missing + map_missing if n.startswith(SERVER_PREFIXES)]
    if skipped:
        print("Server packet headers without a PACKET_ struct (length unknown, not in table): " + ", ".join(skipped))


if __name__ == "__main__":
    main()
