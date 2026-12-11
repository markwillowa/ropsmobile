# assetgen: server-side RO client asset pipeline

Runs on the server that holds the kRO client (`data.ini`, the GRFs, `data/`) and turns it
into files the Godot client can download. Python 3.8+ standard library only: copy this
folder to the server and run it, nothing to install.

**Status: step 1 of 4.** Reads and extracts client files. Converters come next:
sprites (`.spr`/`.act` → PNG + JSON), walkability (`.gat`), maps (`.gnd`/`.rsw`/`.rsm` → `.glb`),
then an HTTP manifest plus an `AssetCache` in the app.

## Running it on the EC2 server

1. Get the tool onto the instance: `git pull` the repo there, or copy just this folder from your machine:

   ```bash
   scp -i <key.pem> -r tools/assetgen <user>@<ec2-host>:~/assetgen
   ```

2. Check `python3 --version` is 3.8 or newer.
3. Run `info` against the folder that holds `data.ini` (commands below). If it stops with a version error,
   run `header` on the GRFs and report the version it prints.

Everything `info`, `list` and `header` print is file names, sizes and flags, never file contents, so the
output is safe to share when reporting a problem. Never share the SSH key or host details.

## How files are found

Same order as the Windows client:

1. loose files in `data/` (turn off with `--no-data-folder`), then
2. the GRFs in `data.ini` `[Data]`, lowest number first.

Paths are case-insensitive with backslashes. Korean names are CP949 in the GRFs and are
written out as UTF-8 by `extract`.

## Usage (on the server)

```bash
python3 assetgen.py info    --client /path/to/kRO
python3 assetgen.py list    --client /path/to/kRO --grep prontera --limit 50
python3 assetgen.py extract --client /path/to/kRO --grep "data\\prontera." --out /tmp/prontera
python3 assetgen.py header  /path/to/kRO/*.grf      # raw header, works for any GRF version
```

`info` prints the GRF order, each GRF's version, file count and encryption flags, and the
file types it finds. Run it first.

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
