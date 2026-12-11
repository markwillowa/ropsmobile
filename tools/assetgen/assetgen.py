#!/usr/bin/env python3
"""Read a RO client folder (data.ini + GRFs + data/) and list or extract files.

Step 1 of the server-side asset pipeline: it proves the client data can be read.
Later steps add converters (sprites, maps) on top of ClientFS.

Python 3.8+ standard library only, so it runs on the server as-is.

Usage:
    python3 tools/assetgen/assetgen.py info    --client /path/to/kRO
    python3 tools/assetgen/assetgen.py list    --client /path/to/kRO [--grep prontera] [--ext gat,rsw] [--limit 50]
    python3 tools/assetgen/assetgen.py extract --client /path/to/kRO --grep "data\\prontera." --out /tmp/out

Options:
    --data-ini NAME     ini file to read (default data.ini)
    --no-data-folder    ignore the loose data/ folder and read only the GRFs
"""

from __future__ import annotations

import argparse
import collections
import fnmatch
import sys
from pathlib import Path, PurePosixPath

sys.path.insert(0, str(Path(__file__).resolve().parent))

from clientfs import ClientFS, ClientFsError  # noqa: E402
from grf import GrfError, read_header  # noqa: E402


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
    p = sub.add_parser("header")
    p.add_argument("files", nargs="+")

    args = ap.parse_args(argv)
    try:
        return {"info": cmd_info, "list": cmd_list, "extract": cmd_extract, "header": cmd_header}[args.cmd](args)
    except (ClientFsError, GrfError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
