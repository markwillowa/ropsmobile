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

Options:
    --data-ini NAME     ini file to read (default data.ini)
    --no-data-folder    ignore the loose data/ folder and read only the GRFs
"""

from __future__ import annotations

import argparse
import collections
import fnmatch
import json
import sys
from pathlib import Path, PurePosixPath

sys.path.insert(0, str(Path(__file__).resolve().parent))

from act import ActError, parse_act  # noqa: E402
from clientfs import ClientFS, ClientFsError  # noqa: E402
from grf import GrfError, read_header  # noqa: E402
from pngio import encode_png  # noqa: E402
from mobdb import read_mob_db, read_sprite_overrides  # noqa: E402
from rosprite import MOB_GROUP_NAMES, Part, build_sheet  # noqa: E402
from spr import SprError, parse_spr  # noqa: E402

# Body sprite names per job id (data\sprite\인간족\몸통\<sex>\<name>_<sex>). Add more with --body.
JOB_BODY_NAMES = {0: "초보자"}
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


def _load_part(fs: ClientFS, base: str, is_main: bool) -> Part:
    spr = parse_spr(fs.read(base + ".spr"))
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


def cmd_sprite(args) -> int:
    """Body + head sprite sheets (PNG + JSON) that the app's SpriteActor loads."""
    body_name = args.body or JOB_BODY_NAMES.get(args.job)
    if body_name is None:
        print(f"no body sprite name for job {args.job}; pass --body (e.g. --body 검사)", file=sys.stderr)
        return 2
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    hair_ids = _parse_hair(args.hair)
    written = failed = 0
    with _open(args) as fs:
        for sex in [s.strip() for s in args.sex.split(",") if s.strip()]:
            folder = SEX_FOLDERS.get(sex)
            if folder is None:
                print(f"--sex takes m and/or f, not {sex!r}", file=sys.stderr)
                return 2
            body_base = f"data\\sprite\\인간족\\몸통\\{folder}\\{body_name}_{folder}"
            try:
                body = _load_part(fs, body_base, True)
            except KeyError as exc:
                print(f"FAILED {sex}: {exc.args[0]} not found in the client", file=sys.stderr)
                failed += 1
                continue
            except (SprError, ActError, GrfError) as exc:
                print(f"FAILED {body_base}: {exc}", file=sys.stderr)
                failed += 1
                continue
            ids = hair_ids if hair_ids is not None else [
                n for n in range(1, args.max_hair + 1)
                if fs.resolve(f"data\\sprite\\인간족\\머리통\\{folder}\\{n}_{folder}.spr") is not None]
            for hair in ids:
                head_base = f"data\\sprite\\인간족\\머리통\\{folder}\\{hair}_{folder}"
                try:
                    head = _load_part(fs, head_base, False)
                    w, h, rgba, meta = build_sheet(body, head)
                except KeyError as exc:
                    print(f"FAILED hair {hair} ({sex}): {exc.args[0]} not found", file=sys.stderr)
                    failed += 1
                    continue
                except (SprError, ActError, GrfError, ValueError) as exc:
                    print(f"FAILED {head_base}: {exc}", file=sys.stderr)
                    failed += 1
                    continue
                meta.update({"job": args.job, "sex": sex, "hair": hair,
                             "source": {"body": body_base, "head": head_base}})
                stem = f"job{args.job}_{sex}_hair{hair}"
                (out_dir / f"{stem}.png").write_bytes(encode_png(w, h, rgba))
                (out_dir / f"{stem}.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1),
                                                      encoding="utf-8")
                print(f"wrote {stem}.png ({w}x{h}, {meta['frame_count']} frames, cell {meta['cell'][0]}x{meta['cell'][1]})")
                written += 1
    print(f"{written} sheet(s) in {out_dir}" + (f", {failed} failed" if failed else ""))
    return 1 if failed or not written else 0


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
            (out_dir / f"{stem}.png").write_bytes(encode_png(w, h, rgba))
            (out_dir / f"{stem}.json").write_text(json.dumps(meta, ensure_ascii=False, indent=1),
                                                  encoding="utf-8")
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
    p.add_argument("--job", type=int, default=0, help="job id (0 = Novice)")
    p.add_argument("--body", help="Korean body sprite name, overrides the job table")
    p.add_argument("--sex", default="m,f", help="m, f or m,f")
    p.add_argument("--hair", default="all", help="hair ids: all, 1, 1-5 or 1,4,7")
    p.add_argument("--max-hair", type=int, default=40, help="highest hair id tried with --hair all")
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
    p = sub.add_parser("header")
    p.add_argument("files", nargs="+")

    args = ap.parse_args(argv)
    try:
        return {"info": cmd_info, "list": cmd_list, "extract": cmd_extract,
                "sprite": cmd_sprite, "mob": cmd_mob, "header": cmd_header}[args.cmd](args)
    except (ClientFsError, GrfError, SprError, ActError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
