#!/usr/bin/env python3
"""Read a RO client folder (data.ini + GRFs + data/) and list or extract files.

Step 1 of the server-side asset pipeline: it proves the client data can be read.
Later steps add converters (sprites, maps) on top of ClientFS.

Python 3.8+ standard library only, so it runs on the server as-is.

Usage:
    python3 tools/assetgen/assetgen.py info    --client /path/to/kRO
    python3 tools/assetgen/assetgen.py list    --client /path/to/kRO [--grep prontera] [--ext gat,rsw] [--limit 50]
    python3 tools/assetgen/assetgen.py extract --client /path/to/kRO --grep "data\\prontera." --out /tmp/out
    python3 tools/assetgen/assetgen.py sprite  --client /path/to/kRO --out build/sprites
    python3 tools/assetgen/assetgen.py mob     --client /path/to/kRO --out build/sprites --ids 1002,1007
    python3 tools/assetgen/assetgen.py npc     --client /path/to/kRO --out build/sprites --ids 117,118
    python3 tools/assetgen/assetgen.py manifest --dir build
    python3 tools/assetgen/assetgen.py map-info --client /path/to/kRO --map prontera
    python3 tools/assetgen/assetgen.py map      --client /path/to/kRO --map prontera --out build

Options:
    --data-ini NAME     ini file to read (default data.ini)
    --no-data-folder    ignore the loose data/ folder and read only the GRFs
"""

from __future__ import annotations

import argparse
import collections
import fnmatch
import json
import os
import sys
from pathlib import Path, PurePosixPath

sys.path.insert(0, str(Path(__file__).resolve().parent))

from act import ActError, parse_act  # noqa: E402
from clientfs import ClientFS, ClientFsError  # noqa: E402
from grf import GrfError, read_header  # noqa: E402
from pngio import encode_png  # noqa: E402
import manifest as manifest_mod  # noqa: E402
from mobdb import read_mob_db, read_sprite_overrides  # noqa: E402
from npcdb import read_npc_ids  # noqa: E402
from rosprite import MOB_GROUP_NAMES, Part, build_sheet  # noqa: E402
from spr import SprError, parse_spr  # noqa: E402

# Body sprite names per job id: data\\sprite\\인간족\\몸통\\<남|여>\\<name>_<남|여>.
# From roBrowserLegacy src/DB/Jobs/JobNameTable.js (CP949 strings, decoded) and JobConst.js ids.
# Baby jobs (4023-4044) use the normal job's sprite (the client draws babies smaller).
# 4045 Super Novice baby has no entry there. --body overrides the name for one job.
JOB_BODY_NAMES = {
    0: "초보자", 1: "검사", 2: "마법사", 3: "궁수", 4: "성직자", 5: "상인", 6: "도둑",
    7: "기사", 8: "프리스트", 9: "위저드", 10: "제철공", 11: "헌터", 12: "어세신",
    13: "페코페코_기사", 14: "크루세이더", 15: "몽크", 16: "세이지", 17: "로그", 18: "연금술사",
    19: "바드", 20: "무희", 21: "신페코크루세이더", 22: "결혼", 23: "슈퍼노비스", 24: "건너",
    25: "닌자", 26: "산타",
    4001: "초보자", 4002: "검사", 4003: "마법사", 4004: "궁수", 4005: "성직자", 4006: "상인",
    4007: "도둑", 4008: "로드나이트", 4009: "하이프리", 4010: "하이위저드", 4011: "화이트스미스",
    4012: "스나이퍼", 4013: "어쌔신크로스", 4014: "로드페코", 4015: "팔라딘", 4016: "챔피온",
    4017: "프로페서", 4018: "스토커", 4019: "크리에이터", 4020: "클라운", 4021: "집시",
    4022: "페코팔라딘",
    4046: "태권소년", 4047: "권성", 4048: "권성융합", 4049: "소울링커",
}
for _baby, _base in zip(range(4023, 4045), range(0, 22)):
    JOB_BODY_NAMES[_baby] = JOB_BODY_NAMES[_base]
SEX_FOLDERS = {"m": "남", "f": "여"}


def _open(args) -> ClientFS:
    return ClientFS(Path(args.client), data_ini=args.data_ini, use_data_folder=not args.no_data_folder)


def _matches(key: str, args) -> bool:
    if args.grep and args.grep.lower() not in key:
        return False
    if args.glob and not fnmatch.fnmatch(key, args.glob.lower().replace("/", "\\")):
        return False
    if args.ext:
        exts = {"." + e.strip().lower().lstrip(".") for e in args.ext.split(",")}
        if not any(key.endswith(e) for e in exts):
            return False
    return True


def cmd_info(args) -> int:
    client = Path(args.client)
    print(f"client folder: {client}")
    with _open(args) as fs:
        print(f"ini: {fs.ini_path.name}")
        print("GRF order (first wins after data/):")
        for i, name in enumerate(fs.grf_names):
            print(f"  {i}: {name}{'   <-- MISSING' if name in fs.missing else ''}")
        print()
        print(f"loose data/ files: {len(fs.loose)}")
        for archive in fs.archives:
            flags = collections.Counter(e.flags for e in archive)
            size_gb = archive.path.stat().st_size / 1024 ** 3
            print(f"{archive.path.name}: version 0x{archive.header.version:x}, "
                  f"{len(archive.entries)} files, {size_gb:.2f} GB, "
                  f"flags {dict(sorted((f'0x{k:02x}', v) for k, v in flags.items()))}")
        top = collections.Counter(PurePosixPath(k.replace("\\", "/")).suffix for k, _ in fs.iter_files())
        print("file types:", ", ".join(f"{ext or '(none)'} {n}" for ext, n in top.most_common(15)))
    return 0


def cmd_list(args) -> int:
    shown = 0
    with _open(args) as fs:
        for key, src in sorted(fs.iter_files()):
            if not _matches(key, args):
                continue
            size = src.entry.declen if src.entry else src.loose.stat().st_size
            print(f"{size:>10}  {src.label:<14}  {src.entry.name if src.entry else key}")
            shown += 1
            if args.limit and shown >= args.limit:
                break
    print(f"-- {shown} file(s)", file=sys.stderr)
    return 0


def _safe_out_path(out_dir: Path, key: str) -> Path:
    parts = [p for p in key.replace("\\", "/").split("/") if p not in ("", ".", "..")]
    return out_dir.joinpath(*parts)


def cmd_extract(args) -> int:
    if not (args.grep or args.glob or args.ext):
        print("extract needs --grep, --glob or --ext so it does not unpack the whole client", file=sys.stderr)
        return 2
    out_dir = Path(args.out)
    done = failed = 0
    with _open(args) as fs:
        for key, src in sorted(fs.iter_files()):
            if not _matches(key, args):
                continue
            target = _safe_out_path(out_dir, src.entry.name.lower() if src.entry else key)
            try:
                data = src.loose.read_bytes() if src.loose else src.grf.read_entry(src.entry)
            except (GrfError, OSError) as exc:
                print(f"FAILED {key}: {exc}", file=sys.stderr)
                failed += 1
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
            done += 1
            if args.limit and done >= args.limit:
                break
    print(f"extracted {done} file(s) to {out_dir}" + (f", {failed} failed" if failed else ""))
    return 1 if failed else 0


def _load_part(fs: ClientFS, base: str, is_main: bool, palette: bytes | None = None) -> Part:
    spr = parse_spr(fs.read(base + ".spr"), palette)
    act = parse_act(fs.read(base + ".act"))
    return Part(spr, act, is_main)


def _parse_hair(value: str):
    if value == "all":
        return None
    ids = set()
    for chunk in value.split(","):
        if "-" in chunk:
            lo, hi = chunk.split("-", 1)
            ids.update(range(int(lo), int(hi) + 1))
        elif chunk.strip():
            ids.add(int(chunk))
    return sorted(ids)


def _write_sheet(out_dir: Path, stem: str, png: bytes, meta: dict) -> None:
    """Writes a sheet pair: each file goes to a temporary name first and is renamed into place,
    PNG before JSON (the app and the manifest only see a sheet once its JSON exists)."""
    for name, data in ((f"{stem}.png", png),
                       (f"{stem}.json", json.dumps(meta, ensure_ascii=False, indent=1).encode("utf-8"))):
        tmp = out_dir / f".{name}.tmp"
        tmp.write_bytes(data)
        os.replace(tmp, out_dir / name)


def _refresh_manifest(args, out_dir: Path) -> None:
    """After a run into build/<category>, rebuilds the resource server's manifests."""
    if getattr(args, "no_manifest", False):
        return
    root = out_dir.resolve().parent
    if out_dir.name in manifest_mod.CATEGORIES and (root.name == "build" or (root / manifest_mod.MANIFEST_NAME).exists()):
        manifest_mod.refresh(root, [out_dir.name])


def cmd_map_info(args) -> int:
    """Prints a map's sizes, versions, cell counts, models and missing files, without writing."""
    from mapgen.binreader import FormatError
    from mapgen.builder import inspect
    status = 0
    with _open(args) as fs:
        for name in args.map:
            try:
                info = inspect(fs, name)
            except (FileNotFoundError, FormatError, ValueError) as exc:
                print(f"{name}: {exc}", file=sys.stderr)
                status = 1
                continue
            g, n, w = info["gat"], info["gnd"], info["rsw"]
            print(f"{info['map']}: {g['width']}x{g['height']} cells (GAT {g['version']:.1f}, GND {n['version']:.1f} "
                  f"{n['width']}x{n['height']} tiles, RSW {w['version']:.1f})")
            print(f"  cells: {g['walkable']} walkable, {g['blocked']} blocked, {g['water']} water")
            print(f"  ground: {n['textures']} textures, {n['lightmaps']} lightmaps")
            print(f"  objects: {w['models']} models, {w['lights']} lights, {w['sounds']} sounds, {w['effects']} effects; "
                  f"water level {w['water_level']:.2f}")
            bad = {k: v for k, v in info["models"].items() if not v["status"].startswith("RSM ")}
            print(f"  models: {len(info['models'])} different, {len(bad)} not convertible")
            for v in bad.values():
                print(f"    {v['status']}: data\\model\\{v['file']} ({v['instances']} placed)")
            print(f"  textures: {info['textures']} referenced, {len(info['missing_textures'])} missing")
            for t in info["missing_textures"][:30]:
                print(f"    MISSING data\\texture\\{t}")
    return status


def cmd_map(args) -> int:
    """Builds maps for the app into <out>/maps/<name>/ and <out>/models/, then refreshes the manifests."""
    from mapgen.binreader import FormatError
    from mapgen.builder import build, safe_map_name
    out = Path(args.out)
    failed = 0
    with _open(args) as fs:
        for name in args.map:
            try:
                if args.skip_existing and (out / "maps" / safe_map_name(name) / "map.json").exists():
                    print(f"{name}: already built (--skip-existing)")
                    continue
                info = build(fs, name, out, max_texture=args.max_texture, force_models=args.force_models)
            except (FileNotFoundError, FormatError, ValueError) as exc:
                print(f"FAILED {name}: {exc}", file=sys.stderr)
                failed += 1
                continue
            st = info["stats"]
            print(f"wrote maps/{info['map']}: {info['width']}x{info['height']} cells, {st['terrain_triangles']} terrain "
                  f"triangles, {st['instances']} objects of {st['unique_models']} models, "
                  f"{info['bytes'] / 1048576:.1f} MB, {info['seconds']} s")
            for mid, rep in info["problems"]["models"].items():
                print(f"  model {rep['status']}: data\\model\\{rep['file']} ({rep['instances']} placed, left out)")
            for t in info["problems"]["textures"][:30]:
                print(f"  texture MISSING {t}")
    if not args.no_manifest:
        manifest_mod.refresh(out, ["maps", "models"])
    return 1 if failed else 0


def cmd_manifest(args) -> int:
    """Rebuilds the resource manifests under --dir (normally build)."""
    root = Path(args.dir)
    if not root.is_dir():
        print(f"no such folder: {root}", file=sys.stderr)
        return 2
    manifest_mod.refresh(root)
    return 0


def cmd_sprite(args) -> int:
    """Body + head sprite sheets (PNG + JSON) that the app's SpriteActor loads."""
    jobs = sorted(JOB_BODY_NAMES) if args.job == "all" else sorted(set(_parse_hair(args.job)))
    if args.body and len(jobs) != 1:
        print("--body names one job's sprite; use it with a single --job", file=sys.stderr)
        return 2
    for job in jobs:
        if not args.body and job not in JOB_BODY_NAMES:
            print(f"no body sprite name for job {job}; pass --body (e.g. --job {job} --body 검사)", file=sys.stderr)
            return 2
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    hair_ids = _parse_hair(args.hair)
    hair_colors = sorted(set(_parse_hair(args.hair_colors) or [0]))
    if any(c < 0 or c > 255 for c in hair_colors):
        print("--hair-colors takes ids from 0 to 255 (0 = the sprite's own colour)", file=sys.stderr)
        return 2
    sexes = [s.strip() for s in args.sex.split(",") if s.strip()]
    for sex in sexes:
        if sex not in SEX_FOLDERS:
            print(f"--sex takes m and/or f, not {sex!r}", file=sys.stderr)
            return 2
    written = failed = 0
    with _open(args) as fs:
        heads = {}
        for sex in sexes:
            folder = SEX_FOLDERS[sex]
            heads[sex] = hair_ids if hair_ids is not None else [
                n for n in range(1, args.max_hair + 1)
                if fs.resolve(f"data\\sprite\\인간족\\머리통\\{folder}\\{n}_{folder}.spr") is not None]
        for job in jobs:
            body_name = args.body or JOB_BODY_NAMES[job]
            for sex in sexes:
                folder = SEX_FOLDERS[sex]
                body_base = f"data\\sprite\\인간족\\몸통\\{folder}\\{body_name}_{folder}"
                try:
                    body = _load_part(fs, body_base, True)
                except KeyError as exc:
                    print(f"FAILED job {job} {sex}: {exc.args[0]} not found in the client", file=sys.stderr)
                    failed += 1
                    continue
                except (SprError, ActError, GrfError) as exc:
                    print(f"FAILED {body_base}: {exc}", file=sys.stderr)
                    failed += 1
                    continue
                for hair in heads[sex]:
                    for color in hair_colors:
                        # Colour 0 is the head sprite's own palette and keeps the old name.
                        stem = f"job{job}_{sex}_hair{hair}" + (f"_c{color}" if color else "")
                        if args.skip_existing and (out_dir / f"{stem}.json").exists() and (out_dir / f"{stem}.png").exists():
                            continue
                        head_base = f"data\\sprite\\인간족\\머리통\\{folder}\\{hair}_{folder}"
                        pal_path = f"data\\palette\\머리\\머리{hair}_{folder}_{color}.pal" if color else None
                        try:
                            palette = fs.read(pal_path) if pal_path else None
                            head = _load_part(fs, head_base, False, palette)
                            w, h, rgba, meta = build_sheet(body, head)
                        except KeyError as exc:
                            print(f"FAILED hair {hair} ({sex}) colour {color}: {exc.args[0]} not found", file=sys.stderr)
                            failed += 1
                            continue
                        except (SprError, ActError, GrfError, ValueError) as exc:
                            print(f"FAILED {head_base} colour {color}: {exc}", file=sys.stderr)
                            failed += 1
                            continue
                        meta.update({"job": job, "sex": sex, "hair": hair, "hair_color": color,
                                     "source": {"body": body_base, "head": head_base, "palette": pal_path}})
                        _write_sheet(out_dir, stem, encode_png(w, h, rgba), meta)
                        print(f"wrote {stem}.png ({w}x{h}, {meta['frame_count']} frames, cell {meta['cell'][0]}x{meta['cell'][1]})")
                        written += 1
    print(f"{written} sheet(s) in {out_dir}" + (f", {failed} failed" if failed else ""))
    if written:
        _refresh_manifest(args, out_dir)
    return 1 if failed or not written else 0


def cmd_jobs(args) -> int:
    """Prints the job ids the sprite command knows, with their body sprite names."""
    for job, name in sorted(JOB_BODY_NAMES.items()):
        print(f"{job:>5}  {name}")
    return 0


def cmd_mob(args) -> int:
    """Monster sheets (body only) named mob<id>.png/.json, from rAthena's mob_db.yml."""
    db_paths = [Path(p) for p in (args.mob_db or ["rathena/db/pre-re/mob_db.yml"])]
    for p in db_paths:
        if not p.exists():
            print(f"mob db not found: {p} (pass --mob-db)", file=sys.stderr)
            return 2
    mobs = read_mob_db(db_paths)
    overrides = read_sprite_overrides(Path(args.sprite_names)) if args.sprite_names else {}
    wanted = sorted(set(_parse_hair(args.ids))) if args.ids != "all" else sorted(mobs)
    unknown = [i for i in wanted if i not in mobs]
    if unknown:
        print(f"not in the mob db, skipped: {', '.join(map(str, unknown))}", file=sys.stderr)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    written = skipped = 0
    missing = []
    failed = 0
    with _open(args) as fs:
        for mob_id in wanted:
            mob = mobs.get(mob_id)
            if mob is None:
                continue
            stem = f"mob{mob_id}"
            if args.skip_existing and (out_dir / f"{stem}.json").exists() and (out_dir / f"{stem}.png").exists():
                skipped += 1
                continue
            sprite = overrides.get(mob_id, mob.sprite_name)
            base = f"data\\sprite\\몬스터\\{sprite}"
            if fs.resolve(base + ".spr") is None or fs.resolve(base + ".act") is None:
                missing.append(f"{mob_id} {mob.aegis_name} ({sprite})")
                continue
            try:
                body = _load_part(fs, base, True)
                w, h, rgba, meta = build_sheet(body, None, group_names=MOB_GROUP_NAMES, head_dir_groups=frozenset())
            except (SprError, ActError, GrfError, ValueError) as exc:
                print(f"FAILED {mob_id} {mob.aegis_name}: {exc}", file=sys.stderr)
                failed += 1
                continue
            meta.update({"mob_id": mob_id, "aegis_name": mob.aegis_name, "name": mob.name,
                         "source": {"body": base}})
            _write_sheet(out_dir, stem, encode_png(w, h, rgba), meta)
            print(f"wrote {stem}.png  {mob.aegis_name} ({w}x{h}, {meta['frame_count']} frames)")
            written += 1
    if missing:
        print(f"no sprite in the client for {len(missing)} monster(s) (add them to --sprite-names):", file=sys.stderr)
        for line in missing:
            print(f"  MISSING {line}", file=sys.stderr)
    print(f"{written} monster sheet(s) in {out_dir}"
          + (f", {skipped} already there" if skipped else "")
          + (f", {len(missing)} missing" if missing else "")
          + (f", {failed} failed" if failed else ""))
    if written:
        _refresh_manifest(args, out_dir)
    return 1 if failed or (not written and not skipped) else 0


def cmd_npc(args) -> int:
    """NPC sheets (body only) named npc<id>.png/.json, ids and names from rAthena's npc.hpp."""
    hpp = Path(args.npc_hpp)
    if not hpp.exists():
        print(f"npc.hpp not found: {hpp} (pass --npc-hpp)", file=sys.stderr)
        return 2
    npcs = read_npc_ids(hpp)
    if not npcs:
        print(f"no JT_ entries found in {hpp}", file=sys.stderr)
        return 2
    overrides = read_sprite_overrides(Path(args.sprite_names)) if args.sprite_names else {}
    wanted = sorted(set(_parse_hair(args.ids))) if args.ids != "all" else sorted(set(npcs) | set(overrides))
    unknown = [i for i in wanted if i not in npcs and i not in overrides]
    if unknown:
        print(f"not an NPC sprite id in npc.hpp, skipped: {', '.join(map(str, unknown))}", file=sys.stderr)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    written = skipped = failed = 0
    missing = []
    with _open(args) as fs:
        for npc_id in wanted:
            sprite = overrides.get(npc_id, npcs.get(npc_id))
            if sprite is None:
                continue
            stem = f"npc{npc_id}"
            if args.skip_existing and (out_dir / f"{stem}.json").exists() and (out_dir / f"{stem}.png").exists():
                skipped += 1
                continue
            base = f"data\\sprite\\npc\\{sprite}"
            if fs.resolve(base + ".spr") is None or fs.resolve(base + ".act") is None:
                missing.append(f"{npc_id} ({sprite})")
                continue
            try:
                body = _load_part(fs, base, True)
                w, h, rgba, meta = build_sheet(body, None, group_names=MOB_GROUP_NAMES, head_dir_groups=frozenset())
            except (SprError, ActError, GrfError, ValueError) as exc:
                print(f"FAILED {npc_id} {sprite}: {exc}", file=sys.stderr)
                failed += 1
                continue
            meta.update({"npc_id": npc_id, "sprite_name": sprite, "source": {"body": base}})
            _write_sheet(out_dir, stem, encode_png(w, h, rgba), meta)
            print(f"wrote {stem}.png  {sprite} ({w}x{h}, {meta['frame_count']} frames)")
            written += 1
    if missing:
        print(f"no sprite in the client for {len(missing)} NPC look(s) (add them to --sprite-names if they matter):",
              file=sys.stderr)
        for line in missing:
            print(f"  MISSING {line}", file=sys.stderr)
    print(f"{written} NPC sheet(s) in {out_dir}"
          + (f", {skipped} already there" if skipped else "")
          + (f", {len(missing)} missing" if missing else "")
          + (f", {failed} failed" if failed else ""))
    if written:
        _refresh_manifest(args, out_dir)
    # Many JT_ ids are newer than a given client, so missing sprites alone are not a failure.
    return 1 if failed or (not written and not skipped) else 0


def cmd_header(args) -> int:
    """Print the raw header of single GRF files, even unsupported versions."""
    for p in args.files:
        with open(p, "rb") as fp:
            try:
                h = read_header(fp)
                print(f"{p}: version 0x{h.version:x}, files {h.file_count}, table at 0x{h.table_offset + 0x2e:x}")
            except GrfError as exc:
                print(f"{p}: {exc}")
    return 0


def main(argv=None) -> int:
    # Korean paths must not crash output on a Windows cp1252 console or a redirected pipe.
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(errors="backslashreplace")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    def common(p):
        p.add_argument("--client", required=True, help="folder holding data.ini, the GRFs and data/")
        p.add_argument("--data-ini", default="data.ini")
        p.add_argument("--no-data-folder", action="store_true")
        p.add_argument("--grep", help="substring of the path (case-insensitive)")
        p.add_argument("--glob", help="glob on the full path, e.g. 'data\\sprite\\*.spr'")
        p.add_argument("--ext", help="comma list of extensions, e.g. spr,act")
        p.add_argument("--limit", type=int, default=0)

    common(sub.add_parser("info"))
    common(sub.add_parser("list"))
    p = sub.add_parser("extract")
    common(p)
    p.add_argument("--out", required=True)
    p = sub.add_parser("sprite", help="body + head sprite sheets for the app")
    p.add_argument("--client", required=True)
    p.add_argument("--data-ini", default="data.ini")
    p.add_argument("--no-data-folder", action="store_true")
    p.add_argument("--out", required=True, help="output folder, e.g. assets/sprites")
    p.add_argument("--job", default="0", help="job ids: 0 (Novice), 1,7,4008, 0-26 or all (see the jobs command)")
    p.add_argument("--body", help="Korean body sprite name, overrides the job table")
    p.add_argument("--sex", default="m,f", help="m, f or m,f")
    p.add_argument("--hair", default="all", help="hair ids: all, 1, 1-5 or 1,4,7")
    p.add_argument("--max-hair", type=int, default=40, help="highest hair id tried with --hair all")
    p.add_argument("--hair-colors", default="0",
                   help="hair colour (palette) ids: 0 (the sprite's own, default), 0-8, 1,4. "
                        "Colour c>0 reads data\\palette\\머리\\머리<hair>_<남|여>_<c>.pal and writes *_c<c> sheets")
    p.add_argument("--skip-existing", action="store_true", help="leave sheets that are already in --out")
    p.add_argument("--no-manifest", action="store_true", help="do not refresh build/manifest.json afterwards")
    sub.add_parser("jobs", help="list job ids and their body sprite names")
    p = sub.add_parser("mob", help="monster sprite sheets for the app")
    p.add_argument("--client", required=True)
    p.add_argument("--data-ini", default="data.ini")
    p.add_argument("--no-data-folder", action="store_true")
    p.add_argument("--out", required=True, help="output folder, e.g. build/sprites")
    p.add_argument("--mob-db", action="append",
                   help="rAthena mob_db.yml; repeat to add db/import (later wins). "
                        "Default rathena/db/pre-re/mob_db.yml")
    p.add_argument("--ids", default="all", help="monster ids: all, 1002, 1001-1010 or 1002,1007")
    p.add_argument("--sprite-names", help="file of 'id sprite_name' lines for monsters whose sprite "
                                          "is not the AegisName in lower case")
    p.add_argument("--skip-existing", action="store_true", help="leave sheets that are already in --out")
    p.add_argument("--no-manifest", action="store_true", help="do not refresh build/manifest.json afterwards")
    p = sub.add_parser("npc", help="NPC sprite sheets for the app")
    p.add_argument("--client", required=True)
    p.add_argument("--data-ini", default="data.ini")
    p.add_argument("--no-data-folder", action="store_true")
    p.add_argument("--out", required=True, help="output folder, e.g. build/sprites")
    p.add_argument("--npc-hpp", default="rathena/src/map/npc.hpp",
                   help="rAthena's src/map/npc.hpp (NPC sprite ids, enum e_job_types)")
    p.add_argument("--ids", default="all", help="NPC sprite ids: all, 117, 46-125 or 117,118")
    p.add_argument("--sprite-names", help="file of 'id sprite_name' lines for NPC looks whose sprite file "
                                          "is not the JT_ name in lower case")
    p.add_argument("--skip-existing", action="store_true", help="leave sheets that are already in --out")
    p.add_argument("--no-manifest", action="store_true", help="do not refresh build/manifest.json afterwards")
    p = sub.add_parser("manifest", help="rebuild the resource server manifests (build/manifest.json)")
    p.add_argument("--dir", default="build", help="resource root holding sprites/ (default build)")
    for cmd_name, helptext in (("map-info", "show a map's sizes, versions, models and missing files"),
                               ("map", "build maps for the app into <out>/maps and <out>/models")):
        p = sub.add_parser(cmd_name, help=helptext)
        p.add_argument("--client", required=True)
        p.add_argument("--data-ini", default="data.ini")
        p.add_argument("--no-data-folder", action="store_true")
        p.add_argument("--map", action="append", required=True, help="map name, e.g. prontera; repeat for more")
        if cmd_name == "map":
            p.add_argument("--out", default="build", help="resource root (default build)")
            p.add_argument("--max-texture", type=int, default=512, help="largest texture side in pixels (default 512)")
            p.add_argument("--force-models", action="store_true", help="rebuild shared models that already exist")
            p.add_argument("--skip-existing", action="store_true", help="leave maps that are already built")
            p.add_argument("--no-manifest", action="store_true", help="do not refresh the manifests afterwards")
    p = sub.add_parser("header")
    p.add_argument("files", nargs="+")

    args = ap.parse_args(argv)
    try:
        return {"info": cmd_info, "list": cmd_list, "extract": cmd_extract,
                "sprite": cmd_sprite, "jobs": cmd_jobs, "mob": cmd_mob, "npc": cmd_npc, "header": cmd_header,
                "manifest": cmd_manifest, "map-info": cmd_map_info, "map": cmd_map}[args.cmd](args)
    except (ClientFsError, GrfError, SprError, ActError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
