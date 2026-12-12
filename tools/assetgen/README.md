# assetgen: server-side RO client asset pipeline

Runs on the server that holds the kRO client (`data.ini`, the GRFs, `data/`) and turns it
into files the Godot client can download. Python 3.8+ standard library only: copy this
folder to the server and run it, nothing to install.

**Status: steps 1, 2 and 4 of 4.** Reads and extracts client files, converts player, monster and NPC sprites
(`.spr`/`.act` → PNG + JSON), and writes the manifests that `tools/resource_server` serves to the app
(`manifest.py`; the `manifest` command, and automatically after `sprite`/`mob`/`npc` into `build/sprites`). The full
guide is in the main README, sections 10.3 to 10.8, 12 and 13. Maps: `map-info` inspects a map, `map` builds
`build/maps/<map>/` (terrain GLB, walkability, objects, environment, minimap) and shared `build/models/*.glb`
(code in `mapgen/`; formats and limits in README section 13).

```bash
python3 tools/assetgen/assetgen.py manifest --dir build
```

## Running it on the EC2 server

The kRO client lives in the repo's `raw_assets/` folder on the EC2 server (git-ignored, never committed):

```text
raw_assets/
├── data/        loose files; these override the GRFs
├── data.ini     GRF order
└── data.grf
```

From the repo root on the server:

1. `git pull`, and check `python3 --version` is 3.8 or newer.
2. `python3 tools/assetgen/assetgen.py info --client raw_assets`
   - `<-- MISSING` after a GRF name means `data.ini` lists a GRF that isn't in `raw_assets/`. The tool carries
     on without it.
   - If it stops with `GRF version 0x... is not supported yet`, run
     `python3 tools/assetgen/assetgen.py header raw_assets/data.grf` and report the version.
3. Read a few real files (commands under Usage).

`info`, `list` and `header` print only file names, sizes and flags, never file contents, so their output is safe
to share when reporting a problem. Never share the SSH key, host or credentials.

## How files are found

Same order as the Windows client:

1. loose files in `data/` (turn off with `--no-data-folder`), then
2. the GRFs in `data.ini` `[Data]`, lowest number first.

Paths are case-insensitive with backslashes. Korean names are CP949 in the GRFs and are
written out as UTF-8 by `extract`.

## Usage

Run from the repo root. `--client` is the folder that holds `data.ini` (`raw_assets` on the server).

| Command | What it does |
|---|---|
| `info --client raw_assets` | GRF order, missing GRFs, loose file count, each GRF's version, file count, encryption flags, common file types |
| `list --client raw_assets [filters]` | size, source (`data/` or GRF name) and path of each matching file |
| `extract --client raw_assets --out DIR filters` | writes matching files under `DIR/data/...`; needs at least one filter |
| `sprite --client raw_assets --out DIR [--job 0\|1-6\|all] [--sex m,f] [--hair all\|1-5] [--skip-existing] [--body NAME]` | body + head sheets `job<j>_<m\|f>_hair<n>.png/.json` for `SpriteActor` and the character screens (README section 10.4) |
| `jobs` | lists the job ids `sprite` knows and their Korean body sprite names (full table in README section 10.4) |
| `mob --client raw_assets --out DIR [--ids all\|1002,1007] [--mob-db PATH ...] [--sprite-names FILE] [--skip-existing]` | monster sheets `mob<id>.png/.json` from rAthena's `mob_db.yml` (README section 10.5) |
| `npc --client raw_assets --out DIR [--ids all\|112-117] [--npc-hpp PATH] [--sprite-names FILE] [--skip-existing]` | NPC sheets `npc<id>.png/.json`, ids and names from rAthena's `src/map/npc.hpp` (README section 10.5, "NPC sprites") |
| `header FILE.grf ...` | raw GRF header (version, file count), works for any version |

Filters: `--grep TEXT` (path substring, case-insensitive), `--glob PATTERN` (e.g. `"data\\sprite\\*.spr"`),
`--ext spr,act`, `--limit N`. Other options: `--data-ini NAME` (default `data.ini`), `--no-data-folder`.

```bash
python3 tools/assetgen/assetgen.py info    --client raw_assets
python3 tools/assetgen/assetgen.py list    --client raw_assets --grep "data\\prontera." --limit 20
python3 tools/assetgen/assetgen.py extract --client raw_assets --grep "data\\prontera." --out /tmp/assetgen_test
python3 tools/assetgen/assetgen.py list    --client raw_assets --ext spr,act --grep 초보자 --limit 20
python3 tools/assetgen/assetgen.py header  raw_assets/data.grf
```

`extract` reports each file it can't read as `FAILED <path>: <reason>` and exits with status 1 if any failed.

`sprite` prints `wrote job0_<sex>_hair<n>.png (...)` per sheet and `FAILED ...` for a missing or unreadable body
or head; it exits with status 1 if any failed or none were written. The JSON is always UTF-8 (the Korean source
paths are in it), so it works on a Windows server whose default encoding is cp1252. On Windows, write to a
relative folder such as `--out build/sprites`.

`mob` finds each monster's sprite as `data\sprite\몬스터\<aegisname lower case>.spr/.act` and lists the ones it
can't find as `MISSING <id> <AEGIS> (<name>)` at the end. Give the real names in a `--sprite-names` file of
`id sprite_name` lines. Exit status is 1 if any sheet failed or none were written.

`npc` reads `enum e_job_types` in `npc.hpp`: `JT_4_F_KAFRA1` (117) → `data\sprite\npc\4_f_kafra1.spr/.act`.
Warps and hidden/invisible looks are skipped. Ids whose sprite the client lacks are listed as
`MISSING <id> (<name>)` and don't count as a failure, since `npc.hpp` also lists newer episodes' NPCs.

## Modules

| File | What it does |
|---|---|
| `grf.py`, `grfcrypt.py`, `clientfs.py` | GRF 0x200 reading and decryption, `data.ini` order, `data/` override |
| `spr.py` | `.spr` → RGBA frames (palette and RGBA, RLE, bottom-up RGBA rows, magenta key) |
| `act.py` | `.act` → actions, frames, layers, anchors, delays (versions 1.x to 2.5) |
| `rosprite.py` | draws layers (offset, mirror, scale, rotation, tint), head on body anchor, packs the sheet |
| `mobdb.py` | Id / AegisName / Name from `mob_db.yml`, plus `--sprite-names` overrides |
| `npcdb.py` | NPC sprite ids and names from rAthena's `npc.hpp` |
| `pngio.py` | PNG writer (and a reader for the tests) |

The `.spr`/`.act` layouts and the compositing rules follow roBrowserLegacy's `src/Loaders/Sprite.js`,
`src/Loaders/Action.js` and `src/Renderer/Entity/EntityRender.js`. The code is written for this project,
not copied.

## Supported

- GRF **0x200**: plain, header-encrypted (`0x04`) and mixed-encrypted (`0x02`) entries.
  The decryption is ported from rathena (`src/common/des.cpp`, `grfio.cpp`).
- Other versions (0x1xx, 0x300) stop with an error that names the version, so it can be
  added once we know it's needed.

## Tests

```bash
python3 -m unittest discover -s tools/assetgen/tests -v
```

One test compiles rathena's own decryption code and checks the Python port gives the same
bytes on random data (needs a C++ compiler and `rathena/`). The rest build a synthetic client
with a `data.ini`, two GRFs, a `data/` override and a Korean file name.
