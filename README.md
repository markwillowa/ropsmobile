# ROPS Mobile (Godot 4 Pre-Renewal Ragnarok Online Client)

Original, native Godot 4 + GDScript mobile client for a pre-renewal rAthena server.
Built from scratch without forking `roBrowserLegacy`, embedding a WebView, or wrapping the Windows RO executable.

**Contents**

1. [Compatibility target and status](#1-compatibility-target-and-status)
2. [Run the rAthena test server](#2-run-the-rathena-test-server)
3. [Configure the client endpoint](#3-configure-the-client-endpoint)
4. [Install Godot and the Android tools](#4-install-godot-and-the-android-tools)
5. [Run the automated tests](#5-run-the-automated-tests)
6. [Export (build) the APK](#6-export-build-the-apk)
7. [Install the APK on a phone](#7-install-the-apk-on-a-phone)
8. [Troubleshooting "App not installed"](#8-troubleshooting-app-not-installed)
9. [Device verification checklist](#9-device-verification-checklist)
10. [Assets from the kRO client (server-side pipeline)](#10-assets-from-the-kro-client-server-side-pipeline)
11. [Architecture](#11-architecture)
12. [Resource server (sprite downloads, port 7338)](#12-resource-server-sprite-downloads-port-7338)
13. [Maps (generation, delivery, rendering)](#13-maps-generation-delivery-rendering)

---

## 1. Compatibility target and status

| Item | Value |
|---|---|
| rAthena revision the packet tables were derived from | `1c3305835acb7387463b9e1395c2b58082bc8a1b` (upstream clone in `./rathena`, git-ignored) |
| `PACKETVER` | `20211103` (upstream default in `src/config/packets.hpp`; rAthena treats it as `PACKETVER_RE_NUM`) |
| Gameplay mode | Pre-renewal (`#define PRERE`), which is a separate setting from `PACKETVER` |
| Packet obfuscation | Off for `PACKETVER > 20180307` unless your server defines custom `PACKET_OBFUSCATION_KEY1..3` |

> **These values describe the upstream clone, not yet your server.** Before you rely on them, record your
> test server's own `git rev-parse HEAD`, its `PACKETVER` and its `PRERE` setting (section 2.2), and update
> `config/local_server.cfg` to match. If they differ from the table, the packet tables in
> `scripts/protocol/protocol_profile.gd` must be checked again for that version.

**HUD and theme rework (2026-12-12):** 6 skill buttons with a 1-6 / 7-12 switch (12 slots), 2 potion slots, attack button, chat box and the dark
glass theme are written but **not run yet**: Godot was not installed on the Mac they were written on, so
neither the test suite nor the app has been run with them. Run section 5 and checklist steps 4 and 11-13.

**What has been verified so far:** the headless test suite passes (347 tests, Godot 4.3 on macOS,
2026-12-12), as do the asset pipeline's Python tests. APK export from this revision, a live server connection
and the physical-device checklist (section 9) have **not** been confirmed yet. Update this line as each one
passes.

**Resource server (section 12), 2026-12-12:** its Python tests pass on macOS (Python 3.9), and it was
smoke-tested over HTTPS with a self-signed certificate on the same Mac. The GDScript suite passes with the new
`AssetCache` and sheet tests (300 tests, Godot 4.3 on macOS, with a fake resource client), and the main scene
starts headless. **On 2026-12-12 it ran on the EC2 instance** (HTTPS on 7338 with the site's SSL.com certificate,
1,920 sheets) **and an Android phone downloaded and showed the Novice sprite on the character screens.** Not
checked yet on the phone: other jobs, the in-game world, monsters, and the cache after an app restart.

---

## 2. Run the rAthena test server

Use a **separate test server** on your PC or LAN, not production. Nothing below requires weakening
password checks.

### 2.1 Prerequisites

- **Windows:** Visual Studio 2022 (workload "Desktop development with C++"), Git, and MariaDB 10.x or MySQL 8.
- **Linux:** `git cmake make gcc g++ zlib1g-dev libmariadb-dev libpcre3-dev` (or your distro's equivalents) and MariaDB.

```powershell
git clone https://github.com/rathena/rathena.git rathena
cd rathena
git rev-parse HEAD        # record this value; it is your pinned revision
```

### 2.2 Set pre-renewal and the packet version

Edit `rathena/src/custom/defines_pre.hpp` and add:

```cpp
#define PRERE
#define PACKETVER 20211103
```

If you already have a working Windows client for this server, use **its** `PACKETVER` here instead and tell
the client the same value in section 3. Do not change these on a production server.

### 2.3 Create the database

```sql
CREATE DATABASE ragnarok;
CREATE USER 'ragnarok'@'localhost' IDENTIFIED BY 'choose-a-db-password';
GRANT ALL PRIVILEGES ON ragnarok.* TO 'ragnarok'@'localhost';
FLUSH PRIVILEGES;
```

Then import the schema, from the `rathena` folder:

```powershell
mysql -u ragnarok -p ragnarok < sql-files/main.sql
mysql -u ragnarok -p ragnarok < sql-files/logs.sql
```

### 2.4 Configure the servers

Settings go in `rathena/conf/import/*.txt` (copied from `conf/import-tmpl` during the first build; create the
folder by copying `import-tmpl` if it does not exist yet). Keep the stock `conf/*.conf` files unchanged.

`conf/import/inter_conf.txt`:

```
login_server_id: ragnarok
login_server_pw: choose-a-db-password
login_server_db: ragnarok
char_server_id: ragnarok
char_server_pw: choose-a-db-password
char_server_db: ragnarok
map_server_id: ragnarok
map_server_pw: choose-a-db-password
map_server_db: ragnarok
log_db_id: ragnarok
log_db_pw: choose-a-db-password
log_db_db: ragnarok
```

`conf/import/char_conf.txt` and `conf/import/map_conf.txt` (the same `userid`/`passwd` in both):

```
userid: choose-a-server-user
passwd: choose-a-server-password
```

Set the same pair on the inter-server account in the database (it ships as `s1`/`p1`; change it):

```sql
UPDATE login SET userid='choose-a-server-user', user_pass='choose-a-server-password' WHERE account_id = 1;
```

**LAN addresses (required for a phone).** On a phone, `127.0.0.1` is the phone itself. Put your PC's LAN IP
(for example `192.168.1.50`) in:

- `conf/import/char_conf.txt`: `char_ip: 192.168.1.50`
- `conf/import/map_conf.txt`: `map_ip: 192.168.1.50` and `char_ip: 192.168.1.50`

The char server sends `char_ip` to the client in the login reply, and the map server's `map_ip` is sent at
character select, so the phone connects to whatever these say.

### 2.5 Build

**Windows:** open `rathena/rAthena.sln` in Visual Studio, choose **Release / x64**, then **Build → Build Solution**.
This produces `login-server.exe`, `char-server.exe` and `map-server.exe` in the `rathena` folder.

**Linux:**

```bash
./configure --enable-prere=yes --enable-packetver=20211103
make clean server
```

### 2.6 Start the servers

**Windows:** start `login-server.exe`, then `char-server.exe`, then `map-server.exe` (each in its own window),
or run `runserver.bat` from the `rathena` folder if your checkout has it there (upstream keeps it in `tools/`).

**Linux:**

```bash
./athena-start start
```

Wait for the map server to print that it is connected to the char server. Allow inbound TCP **6900** (login),
**6121** (char) and **5121** (map) in your PC's firewall for the private network only.

### 2.7 Create a test account and character

```sql
INSERT INTO login (userid, user_pass, sex, email) VALUES ('mobiletest', 'choose-a-test-password', 'M', 'test@localhost');
```

The app does not create characters yet: log in once with your working Windows client and create a
character on this account (a Novice with First Aid, or a Swordman with Bash, is enough for the skill test).

**PIN codes:** `pincode_enabled` is on by default. The app does not have a PIN screen yet, so use a test
account that has **no PIN set**. If a PIN is set on the account, the char server disconnects the app when it
selects a character.

---

## 3. Configure the client endpoint

The server address comes **only** from `config/local_server.cfg`, baked into the APK. The login screen has no
server setting (removed 2026-12-12; addresses saved by older builds are ignored), and the status messages never
show the address or port. The login screen remembers only the username, if "Remember" is ticked.

1. **Baked into the APK:** copy the template to `config/local_server.cfg` and edit the copy, on the machine
   that exports the APK:

   ```powershell
   Copy-Item config\local_server.example.cfg config\local_server.cfg
   notepad config\local_server.cfg
   ```

   | File | In git? | Read by the app? |
   |---|---|---|
   | `config/local_server.example.cfg` | yes, the template with every setting explained | **never** |
   | `config/local_server.cfg` | no, git-ignored, so `git pull` never overwrites it | yes, and the export adds it to the APK |

   The app reads **only** `config/local_server.cfg`. A file with any other name (for example a renamed copy of the
   template) is ignored. Without `local_server.cfg` the app runs on built-in defaults and the login screen says
   "No config/local_server.cfg in this build". The template was called `server_profile.example.cfg` before
   2026-12-12: if you copied it under that name, copy it again as `local_server.cfg`.

```ini
[server]
host = "192.168.1.50"
login_port = 6900

[protocol]
profile_name = "rathena_20211103_prere"
pinned_rathena_revision = "<your git rev-parse HEAD from 2.1>"
effective_packetver = 20211103
is_pre_renewal = true
verified = false          ; set true only after section 9 passes on a device
client_version_field = 55
client_type = 0

[obfuscation]
enabled = false
key0 = 0
key1 = 0
key2 = 0
obfuscate_first_map_packet = true
```

Never put real or production credentials in this file.

### 3.1 Packet tables for your server's rAthena version

To read the server's byte stream, the client needs the length of every message the server can send, not
just the ones it handles. That table is **generated from the rAthena source**, never typed by hand:

- `scripts/protocol/generated/rathena_20211103_lengths.gd` (used by the app)
- `scripts/protocol/generated/rathena_20180620_lengths.gd` (reference profile)

Each file records the rAthena revision and `PACKETVER` it was built from. If your server runs a different
revision (or you changed anything under `src/map/packets*.hpp` or `clif_packetdb.hpp`), regenerate from
**your server's** checkout. It needs Python 3 and a C++ compiler (Visual Studio's `cl` is not supported; on
Windows use the clang that ships with Visual Studio, `clang++`, or run it in WSL):

```powershell
python tools/packetgen/generate_packet_lengths.py --rathena ..\rathena --packetver 20211103 --out scripts/protocol/generated/rathena_20211103_lengths.gd
```

The script prints any conflicts or packets it could not size; review those before trusting a new table.
Then update `PINNED_CLONE_REVISION` in `scripts/protocol/protocol_profile.gd` to match, and run the tests
(section 5): they fail if a hand-written packet length disagrees with the generated table.

A `PACKETVER` other than 20211103 or 20180620 is refused at start-up until a table and profile exist for it.

> **Security:** raw TCP and RO packet obfuscation are for private LAN/VPN testing only. Obfuscation is not
> encryption. Wrap `ClientTransport` with TLS before any public release.

---

## 4. Install Godot and the Android tools

1. **Godot 4.3 or newer, Standard build** (not .NET). Put `godot` on your `PATH` (on Windows, the
   `Godot_v4.x-stable_win64_console.exe` file is the one to use from a terminal).
2. **Export templates:** in Godot, **Editor → Manage Export Templates → Download and Install**. The templates
   must be the same version as the editor.
3. **Java:** OpenJDK 17.
4. **Android SDK:** install Android Studio, then in **SDK Manager** install *Android SDK Platform-Tools*,
   *Android SDK Build-Tools 34*, *Android SDK Platform 34* and *Android SDK Command-line Tools*.
5. **Debug keystore.** If you do not already have `debug.keystore` (Android Studio creates one in
   `%USERPROFILE%\.android\`), create it:

   ```powershell
   keytool -genkeypair -v -keystore debug.keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US"
   ```

6. In Godot, **Editor → Editor Settings → Export → Android**, set:
   - **Java SDK Path** (e.g. `C:\Program Files\Android\Android Studio\jbr`)
   - **Android SDK Path** (e.g. `%LOCALAPPDATA%\Android\Sdk`)
   - **Debug Keystore** = path to `debug.keystore`, **Debug Keystore User** = `androiddebugkey`,
     **Debug Keystore Pass** = `android`

---

## 5. Run the automated tests

The tests use synthetic fixtures and `MockTransport` (no real credentials):

```powershell
godot --headless --path . --script res://tests/run_tests.gd
```

Run it from the project folder. Coverage: grid/world conversion and position bit-packing; packet framing
with 1-byte fragments, combined bursts, invalid variable lengths and unknown IDs; obfuscation; packet encoders
and decoders; the login → char → map → move → skill list/upgrade/cast/reject → pause/resume transitions;
that unhandled server packets are skipped without dropping the session; and that every hand-registered
server packet length matches the generated rAthena table; and unit packets (monsters and other players
appearing, walking, being hit and dying, at the sizes rAthena's structs compile to); per-character sex in
the character list; and, once the scene tree is running, the joystick path from a stick vector to
`CZ_REQUEST_MOVE` next to the player.

The asset pipeline has its own Python tests. One compiles rathena's decryption code to check the port
against it. The others build small `.spr`/`.act` files by hand and check the decoders, the head-on-body
anchors, mirrored directions, the PNG output, and the `sprite`, `mob` and `npc` commands end to end (missing
sprites, `--sprite-names`, `--skip-existing`; `npc` also reads the real `rathena/src/map/npc.hpp`):

```bash
python3 -m unittest discover -s tools/assetgen/tests -v
```

The resource server (section 12) has its own tests: health, manifests, downloads with checksums and ETags,
missing files, path traversal and other refused paths, a symlink that leads outside `build/`, methods other
than GET/HEAD, 48 parallel requests, and a new sheet appearing after a manifest refresh:

```bash
python3 -m unittest discover -s tools/resource_server/tests -v
```

The map generator's tests (in `tools/assetgen/tests/test_mapgen.py`, run by the assetgen command above) build small
GAT/GND/RSW/RSM/BMP files by hand. `python3 tools/assetgen/tests/make_map_fixture.py` turns the same files into the
test map in `tests/fixtures/mapbuild/` that the GDScript suite loads (MapData, MapLoader with GLTFDocument, MapCache
with a fake server). Run it again after changing the map format.

The GDScript suite also covers the sheet checks and `AssetCache` with a fake resource client: a miss that
waits for the manifest, a single download for repeated requests, a corrupt update rejected with the old copy
kept, a good update replacing it, an incomplete pair never published, offline use, and a late download not
replacing a newer character-creation choice. It also covers NPC talk (packet sizes, a talk → text → Next →
menu → Close run against a mock server, colour codes, the dialog window), which sheet family each unit class
uses, and Character Select (refused, then accepted and back at the character list). It writes a few `job999x_*` test sheets to `user://sprites/` and
removes them again.

---

## 6. Export (build) the APK

The `build/` folder is git-ignored, so the APK is never in the repository: you build it locally.

**From the Godot editor:**

1. Open the project, then **Project → Export…** and select the **Android** preset.
2. If the dialog shows red errors at the bottom (missing templates, SDK path or keystore), fix those first
   (section 4).
3. Click **Export Project…**, keep the file name `build/rops-mobile-test.apk`, and **tick "Export With Debug"**.
   Click **Save**.

**From a terminal** (same result):

```powershell
New-Item -ItemType Directory -Force -Path build | Out-Null
godot --headless --path . --export-debug "Android" build/rops-mobile-test.apk
```

Use `--export-debug`, not `--export-release`: a release export needs your own release keystore, and an
APK with no valid signature will not install.

**Check the APK before copying it to the phone** (Build-Tools are in `%LOCALAPPDATA%\Android\Sdk\build-tools\34.0.0\`):

```powershell
apksigner verify --print-certs build\rops-mobile-test.apk
aapt dump badging build\rops-mobile-test.apk | findstr /C:"package:" /C:"native-code" /C:"sdkVersion"
```

`apksigner` must report a signer, and `native-code` must list your phone's ABI (`arm64-v8a` for almost all
phones; `armeabi-v7a` for older 32-bit ones). The preset includes both.

**What is left out of the APK.** The Android preset's **Resources** tab excludes
`build/*, raw_assets/*, tools/*, tests/*, rathena/*, logs/*, *.key`, and `build/`, `raw_assets/`, `tools/` and
`rathena/` also have a `.gdignore`, so the editor never imports them. Generated sheets, the kRO client, the
Python tools, the resource server and any TLS private key therefore never reach the APK; the app downloads
sheets at run time (section 12). `config/local_server.cfg` is the one extra file the preset adds
(`include_filter`), and it holds no credentials. To check a build, list it:

```bash
unzip -l build/rops-mobile-test.apk | grep -Ei "sprites|\.py|\.grf|\.pem|\.key|local_server"
```

Only `local_server.cfg`, and sheets you copied into `assets/sprites/` yourself (section 10.6), should match.
The APK size before and after this change has not been measured yet. There is only an Android preset; add the same exclude filter to any Windows preset you create.

---

## 7. Install the APK on a phone

**With USB (recommended, shows real error messages):**

1. On the phone: **Settings → About phone →** tap **Build number** 7 times, then
   **Settings → Developer options → USB debugging** on.
2. Connect the cable, accept the "Allow USB debugging" prompt on the phone, then:

```powershell
adb devices
adb install -r build\rops-mobile-test.apk
```

**Without USB:** copy `build/rops-mobile-test.apk` to the phone (cable as a file transfer, or a cloud drive),
open it in the **Files** app, and allow **Install unknown apps** for that app when asked.

---

## 8. Troubleshooting "App not installed"

"App not installed" / "package appears to be invalid" means Android rejected the file. Run
`adb install -r build\rops-mobile-test.apk` to see the exact reason, then match it below.

| `adb` message | Cause | Fix |
|---|---|---|
| `INSTALL_PARSE_FAILED_NO_CERTIFICATES` or `apksigner` finds no signer | APK is unsigned (release export without a release keystore, or no debug keystore configured) | Set the debug keystore (section 4, step 5–6) and export with **Export With Debug** |
| `INSTALL_FAILED_NO_MATCHING_ABIS` | APK has no native library for the phone's CPU | Keep `arm64-v8a` and `armeabi-v7a` ticked in the Android preset, re-export |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` / "conflicts with an existing package" | An older build with a different signature is installed | `adb uninstall com.rops.mobile`, then install again |
| `INSTALL_FAILED_OLDER_SDK` | Phone is older than Android 7.0 (API 24) | Use a newer phone |
| `INSTALL_PARSE_FAILED_NOT_APK` / `Failed to parse` / size is much smaller than on the PC | File is incomplete or was changed during transfer (chat apps, partial download), or you copied the `.pck`/`.aab` instead | Copy the `.apk` again over USB, or use `adb install` |
| Export template version error in Godot | Templates do not match the editor version | Reinstall templates via **Manage Export Templates** |

---

## 9. Device verification checklist

On a physical Android phone, with the test server running:

1. Install → log in with the test account → the real character list appears.
2. Select the existing character → map name and spawn coordinates appear.
3. Tap the ground → the character walks only after the server confirms; tapping HUD buttons does not move it.
4. Open **Skills** → tap a skill → **Assign to Hotbar** → pick slot 1-12 → tap that slot in the fan around
   the attack button (slots 7-12: tap the **1-6** switch first so it reads **7-12**) → the server's result (or its rejection, e.g. not enough SP) is shown.
5. Switch away from the app and back → the session resumes (or reconnects by itself). Force stop
   the app and open it again → the login screen.
6. With player sheets on the resource server (sections 10.4 and 12): your character is the real Novice sprite
   (it may show a stand-in for a moment on first launch while the sheet downloads) and turns to face the
   way it walks. Rotate the camera: it keeps facing the same way on the map. Character Select and Create
   Character show the same sprite.
7. Pinch and twist two fingers on the ground: the camera zooms and turns; the character doesn't walk. The
   minimap shows the map around you and + / − zoom it.
8. Turn off Wi-Fi/data for a few seconds in game, then back on: "Reconnecting..." appears and you are back in
   game without logging in.
9. Push the joystick: the character walks one tile that way (relative to the camera), and keeps walking tile
   by tile while the stick is held. Releasing stops it after the current tile. Tapping the ground walks
   straight to that tile.
10. Walk to a field with monsters (for example `prt_fild08`), with monster sheets installed (section 10.5):
   monsters appear with their names, walk around, play attack/hurt when you fight, and play their death
   animation before disappearing. Without sheets they are red stand-in figures.
11. Near a monster, tap the attack button (crossed swords): the character walks to the nearest one (within 14 cells) and keeps
   hitting it. With none near, "No monster nearby." appears.
12. Menu → Inventory → a potion → **Quick slot 1** → the left potion button shows its name and count; tapping
   it drinks one and the count drops. An empty potion button opens the Inventory.
13. The chat text field and **Send** are always under the chat box, faded. Tap the field: it lights up and the
   keyboard opens. Type a line, **Send**: it appears in the chat box (as the server echoes it), and other
   players' lines and server announcements appear there too. Tap open ground: the field fades again. The
   server's "rAthena Version Git Hash: ..." line does not appear.
14. In Prontera, with NPC sheets installed (section 10.5, "NPC sprites"): NPCs show their real sprites and
   names (no `#...` part). Walk within 5 cells of one: a speech bubble appears over it. Tap the NPC or the
   bubble: its dialog opens at the bottom of the screen. **Next**, menu choices and **Close** work, and a
   number or text box appears where the script asks for one. Tapping an NPC that is out of range walks up to
   it first and then opens the dialog. Warp portals are blue rings and are not talked to.
15. Tap **Settings** (top left): your name, job, levels, HP/SP, zeny and map. **Character Select** returns to
   the character list without logging in again; **Log Out** goes back to the login screen.
16. Walk onto a map the resource server has not built yet: the loading screen keeps retrying and an
   **Unstuck** button appears in the top right corner. It does not appear for other loading problems. Tap it:
   the character goes to its save point and that map loads. This needs the server change in section 13.7.

Record which steps ran on a real phone, which only in an emulator, and which are unverified.

---

## 10. Assets from the kRO client (server-side pipeline)

The APK does not bundle `.grf` archives, and the app has no GRF reader. The kRO client (`data.ini`, the GRFs,
`data/`) stays on the EC2 server. `tools/assetgen/` runs **there**, converts the files into formats Godot loads
(PNG, JSON, `.glb`), and serves them over HTTP. The app downloads only what it needs and caches it in `user://`.
This keeps Gravity's assets out of the APK and the phone download small. Use only assets you are authorized to
use. The built-in procedural placeholders work without any.

| Step | What | Status |
|---|---|---|
| 1 | Read the client: GRF 0x200 (all encryption modes), `data.ini` order, `data/` override, CP949 names | Done, tested on synthetic files; **not yet run on the real kRO client** |
| 2 | Sprites: `.spr` + `.act` → PNG sheet + JSON for players (body + head) and monsters, loaded by `SpriteActor`; the app shows, moves, animates and removes monsters and other players from the server's unit packets | Done, tested on synthetic files and compiled rAthena structs; **not yet run on the real kRO client, in Godot or against the live server** |
| 3 | Maps: `.gat` → walkability, `.gnd` + `.rsw` + `.rsm` → `.glb` (1 unit = 1 cell, `GridCoords.CELL_SIZE`), delivered on demand and rendered (section 13) | Done, tested on synthetic files; **not yet run on the real kRO client, EC2 or a phone** |
| 4 | Resource server on TCP 7338 with `manifest.json` + `ResourceClient`/`AssetCache` in the app, with placeholders as fallback (section 12) | Done, tested with Python tests and the GDScript suite, and **working on EC2 with an Android phone** (character screens, 2026-12-12) |

### 10.1 Where the kRO client lives

On the EC2 server, the client goes in the repo's `raw_assets/` folder, laid out like a Windows install:

```text
raw_assets/
├── data/        loose files; these override the GRFs
├── data.ini     GRF order
└── data.grf
```

`raw_assets/` has a `.gdignore` (Godot never imports it, so it never reaches the APK) and is git-ignored, as are
`*.grf` and `*.gpf` everywhere. The client files are never committed. Copy them onto the server yourself. On
this repo's other checkouts (for example a developer Mac), `raw_assets/` stays empty.

### 10.2 Run step 1 on the EC2 server

`assetgen` needs Python 3.8 or newer and nothing else. All commands run from the repo root on the server.

1. Update the repo and check Python:

   ```bash
   git pull
   python3 --version
   ```

2. Get an overview of the client:

   ```bash
   python3 tools/assetgen/assetgen.py info --client raw_assets
   ```

   It prints the GRF order from `data.ini`, the number of loose files in `data/`, each GRF's version, file count
   and encryption flags, and the most common file types. Check two things:

   - **`<-- MISSING`** next to a GRF name: `data.ini` lists a GRF (often `rdata.grf`) that isn't in
     `raw_assets/`. The tool carries on with what's there. Fine as long as the files you need are in
     `data.grf` or `data/`.
   - **`version 0x200`** on the `data.grf` line: supported. If the tool stops with
     `GRF version 0x... is not supported yet` instead, print the header and report the version:

     ```bash
     python3 tools/assetgen/assetgen.py header raw_assets/data.grf
     ```

3. Try reading real files, one map and the novice sprites:

   ```bash
   python3 tools/assetgen/assetgen.py list --client raw_assets --grep "data\\prontera." --limit 20
   python3 tools/assetgen/assetgen.py extract --client raw_assets --grep "data\\prontera." --out /tmp/assetgen_test
   python3 tools/assetgen/assetgen.py list --client raw_assets --ext spr,act --grep 초보자 --limit 20
   ```

   `extract` writes the files under `/tmp/assetgen_test/data/...` with Korean names as UTF-8 and lists any that
   fail as `FAILED <path>: <reason>`. It refuses to run without `--grep`, `--glob` or `--ext`, so it never
   unpacks the whole client by accident.

**When reporting a problem**, share the output of `info`, `header` and any `FAILED` or `error:` lines. They show
only file names, sizes and flags, never file contents. Never share the SSH key, host or credentials.

Files are looked up like the Windows client does: loose `data/` first, then the GRFs in `data.ini` `[Data]`
order (lowest number first), case-insensitive. Use `--no-data-folder` to read only the GRFs. See
`tools/assetgen/README.md` for every command and option.

### 10.3 Step 2 overview: what gets built

Step 2 turns client sprites (`.spr` images + `.act` animations) into sheets the app can draw. Each sheet is a
PNG plus a JSON file that says where every frame is and how fast it plays. Two commands build them:

| Command | Reads from the client | Writes | Used for |
|---|---|---|---|
| `sprite` | body `data\sprite\인간족\몸통\<남\|여>\초보자_<남\|여>` + heads `...\머리통\<남\|여>\<n>_<남\|여>` | `job0_<m\|f>_hair<n>.png/.json` | your character and other players |
| `mob` | `data\sprite\몬스터\<name>` for every monster in rAthena's `mob_db.yml` | `mob<id>.png/.json` | monsters, plus pets, homunculi, mercenaries and elementals |

How the sheets are drawn follows roBrowserLegacy (`src/Loaders/Sprite.js`, `Action.js`,
`Renderer/Entity/EntityRender.js`):

- **Players:** the head is placed on the body at the body's anchor, at `body anchor − head anchor`. The sheet
  has 13 actions in all 8 directions: idle, walk, sit, pickup, ready, attack, hurt, freeze, dead, freeze2,
  attack2, attack3, cast.
- **Monsters:** the body only. The sheet has 5 actions in all 8 directions: idle, walk, attack, hurt, dead.
- **Directions:** each action has 8 directions. The app picks one from the way the unit faces and the camera
  angle, so turning the camera turns the sprites too.
- **Duplicates:** identical frames are stored once. Every frame has the feet at the same point, so the sprite
  stays steady.

All commands below run **on the Windows EC2 server, in PowerShell, from `C:\ropsmobile`**, after `git pull`.
`build/` is git-ignored, so the sheets never reach the repo.

### 10.4 Player sprites (all jobs)

One sheet per **job × sex × hair style**: `job<id>_<m|f>_hair<n>.png/.json`. The head is drawn on the body, so
a character's job, sex and hair style must each have a sheet.

**Start with the Novice** (every new character), both sexes, every hair style:

```powershell
python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites
```

**Then the jobs your players use.** Each `--job` accepts one id, a list or a range (ids in the table below):

```powershell
# 1st jobs
python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job 1-6 --skip-existing
# 2nd jobs (incl. Peco Knight 13, Peco Crusader 21)
python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job 7-21,23-25 --skip-existing
# transcendent jobs
python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job 4001-4022 --skip-existing
# everything in the table (slow: about 75 jobs x 2 sexes x every hair style)
python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job all --skip-existing
```

| Option | Default | What it does |
|---|---|---|
| `--job 0` | 0 (Novice) | `1`, `1,7,4008`, `7-21` or `all` |
| `--sex m,f` | both | `m`, `f` or `m,f` |
| `--hair all` | every head found (1 to `--max-hair`, default 40) | `1`, `1-5` or `1,4,7`. Fewer hair styles = far fewer sheets. |
| `--skip-existing` | off | leaves sheets already in `--out`, so an interrupted run carries on |
| `--hair-colors 0` | 0 (own colour) | hair colour palettes: `1-8`, `0-8` or `1,4`; colour c > 0 writes `..._c<c>` sheets (see "Hair colours" below) |
| `--body NAME` | from the table | Korean body sprite name for a job id not in the table (one `--job` only), e.g. `--job 4050 --body 이름` |

`python3 tools/assetgen/assetgen.py jobs` prints the table the tool uses. Each sheet prints
`wrote job7_m_hair1.png (...)`. A job whose body file isn't in your client prints
`FAILED job <id> <m|f>: ... not found in the client`, and the other jobs carry on.

**Job sprite list.** These are the body files the tool reads from `data\sprite\인간족\몸통\<남|여>\<name>_<남|여>.spr`
(and `.act`), with the same name for both sexes. The names come from roBrowserLegacy's
`src/DB/Jobs/JobNameTable.js` (CP949 strings, decoded with Python), and the ids from `JobConst.js`.
They haven't been checked against your kRO client yet. If one says `not found`, find the real file with
`python3 tools/assetgen/assetgen.py list --client raw_assets --ext spr --grep "몸통\남"` and pass it with `--body`.

| Id | Job | Sprite name | | Id | Job | Sprite name |
|---|---|---|---|---|---|---|
| 0 | Novice | 초보자 | | 4001 | High Novice | 초보자 |
| 1 | Swordman | 검사 | | 4002 | High Swordman | 검사 |
| 2 | Magician | 마법사 | | 4003 | High Magician | 마법사 |
| 3 | Archer | 궁수 | | 4004 | High Archer | 궁수 |
| 4 | Acolyte | 성직자 | | 4005 | High Acolyte | 성직자 |
| 5 | Merchant | 상인 | | 4006 | High Merchant | 상인 |
| 6 | Thief | 도둑 | | 4007 | High Thief | 도둑 |
| 7 | Knight | 기사 | | 4008 | Lord Knight | 로드나이트 |
| 8 | Priest | 프리스트 | | 4009 | High Priest | 하이프리 |
| 9 | Wizard | 위저드 | | 4010 | High Wizard | 하이위저드 |
| 10 | Blacksmith | 제철공 | | 4011 | Whitesmith | 화이트스미스 |
| 11 | Hunter | 헌터 | | 4012 | Sniper | 스나이퍼 |
| 12 | Assassin | 어세신 | | 4013 | Assassin Cross | 어쌔신크로스 |
| 13 | Knight (Peco) | 페코페코_기사 | | 4014 | Lord Knight (Peco) | 로드페코 |
| 14 | Crusader | 크루세이더 | | 4015 | Paladin | 팔라딘 |
| 15 | Monk | 몽크 | | 4016 | Champion | 챔피온 |
| 16 | Sage | 세이지 | | 4017 | Professor | 프로페서 |
| 17 | Rogue | 로그 | | 4018 | Stalker | 스토커 |
| 18 | Alchemist | 연금술사 | | 4019 | Creator | 크리에이터 |
| 19 | Bard | 바드 | | 4020 | Clown | 클라운 |
| 20 | Dancer | 무희 | | 4021 | Gypsy | 집시 |
| 21 | Crusader (Peco) | 신페코크루세이더 | | 4022 | Paladin (Peco) | 페코팔라딘 |
| 22 | Wedding | 결혼 | | 4046 | Taekwon | 태권소년 |
| 23 | Super Novice | 슈퍼노비스 | | 4047 | Star Gladiator | 권성 |
| 24 | Gunslinger | 건너 | | 4048 | Star Gladiator (union) | 권성융합 |
| 25 | Ninja | 닌자 | | 4049 | Soul Linker | 소울링커 |
| 26 | Xmas | 산타 | | | | |

**Baby jobs:** 4023-4044 (Baby Novice … Baby Peco Crusader) reuse the matching normal job's sprite: 4023 = 0,
4024 = 1, … 4044 = 21. They are drawn full size for now (the real client shrinks babies). 4045 (Baby Super
Novice) has no entry in roBrowser's table, so pass `--job 4045 --body 슈퍼노비스` if you want it.

**Rough sizes:** a sheet is a few seconds and roughly 100-400 KB (not measured on the real client yet). One job
with 2 sexes and ~25 hair styles is ~50 sheets. Building all 75 jobs with every hair style means thousands of
sheets and a large APK. Build the jobs you need, or limit `--hair`.

**Where the app shows them:**
- **In the world:** your character and other players.
- **Character select:** three character cards at a time, each with its sprite, and the selected character
  larger beside its details (tap it to turn it around). Previous/Next go round: after the last page comes the first.
- **Create Character:** name and sex on the left, the Novice in the middle, hair style and colour on the right.
  It updates on every tap; while the exact sheet for that look is still downloading it says "Downloading sprite...".
  Stats can't be chosen here: from PACKETVER 2015 the client sends none, rAthena sets every stat to 1 and gives
  `start_status_points` (48 by default, `conf/char_athena.conf`) to spend in **Menu > Status** in game.

If a character has no sheet, the app falls back to the same job in the default hair colour, then the Novice with
that hair, then any hair. If none exists, the screens show "No sprite sheet yet" and the world shows the plain
stand-in figure.

#### Hair colours (step by step)

RO draws hair colours with palette files, `data\palette\머리\머리<hair>_<남|여>_<colour>.pal`, one per hair
style, sex and colour (1-8). The app can't recolour a sprite itself: every colour needs its own sheet on the
resource server, named `job<id>_<m|f>_hair<n>_c<colour>` (colour 0 is the sprite's own palette and keeps the
plain name `job<id>_<m|f>_hair<n>`). **If you only built the default sheets, every colour looks the same**,
because the app falls back to the colour-0 sheet when a colour sheet is missing.

1. On EC2, in PowerShell from `C:\ropsmobile`, check the palettes are in the client:

   ```powershell
   python3 tools/assetgen/assetgen.py list --client raw_assets --grep "palette\머리\머리1_" --limit 20
   ```

   You should see `머리1_남_1.pal` … `머리1_여_8.pal`. If nothing is listed, the client has no hair palettes
   and colours can't be built.

2. Build the Novice colours (Create Character uses them; about 640 sheets for 40 hair styles × 2 sexes × 8
   colours). `--skip-existing` leaves sheets that are already built, so it is safe to run again:

   ```powershell
   python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job 0 --hair-colors 1-8 --skip-existing
   ```

   Each sheet prints `wrote job0_m_hair1_c3.png (...)`. The last line says how many were written and failed.
   For a quick test first: `--sex m --hair 1-2 --hair-colors 1-3`.

3. For other jobs (characters that changed job keep their colour), build the same way, about 8 times the
   sheets of the default build:

   ```powershell
   python3 tools/assetgen/assetgen.py sprite --client raw_assets --out build/sprites --job 1-6 --hair-colors 1-8 --skip-existing
   ```

4. The command refreshes `build/sprites/manifest.json` itself and the running resource server picks it up
   within a few seconds; no restart. Check one sheet is served:

   ```powershell
   Invoke-WebRequest https://<your-domain>:7338/sprites/job0_m_hair1_c3.json -OutFile $env:TEMP\c3.json
   ```

5. In the app nothing needs rebuilding: sheets download the first time a screen needs them. In **Create
   Character** step **Color** 1-8: the preview changes colour (it may show the default colour for a moment while
   the sheet downloads). A created character's colour comes from the server (`headpalette`), so Character
   Select and the game show the same colour; other players use their `head_palette`.

| What you see | Cause and fix |
|---|---|
| Every colour looks the same | The `_c<colour>` sheets are not on the server. Run step 2, then check step 4. |
| `FAILED hair <n> (<sex>) colour <c>: data\palette\... not found` | That palette is not in the client. The others still build; that colour shows the default. |
| Right colour in Create Character, default colour in game | The character's job has no colour sheets (only Novice was built). Run step 3 for that job. |
| Right colour after a while, wrong at first | Normal on first use: the default sheet shows until the colour sheet has downloaded. |

### 10.5 Monster and NPC sprites

```powershell
# a few first, to check it works
python3 tools/assetgen/assetgen.py mob --client raw_assets --out build/sprites --ids 1002,1007,1063
# then all of them (resumable)
python3 tools/assetgen/assetgen.py mob --client raw_assets --out build/sprites --skip-existing
```

| Option | Default | What it does |
|---|---|---|
| `--ids all` | every monster in the db | `1002`, `1001-1100` or `1002,1007` |
| `--mob-db PATH` | `rathena/db/pre-re/mob_db.yml` | repeat it to add your server's custom monsters: `--mob-db rathena/db/pre-re/mob_db.yml --mob-db rathena/db/import/mob_db.yml` (later files win) |
| `--skip-existing` | off | leaves sheets already in `--out`, so an interrupted run carries on where it stopped |
| `--sprite-names FILE` | none | overrides for monsters whose sprite file is not their AegisName in lower case (below) |

**How the sprite file is found:** the monster's `AegisName` from `mob_db.yml` in lower case. For example,
`PORING` becomes `data\sprite\몬스터\poring.spr` + `.act`. That matches most monsters. The real client looks the
name up in its `jobname` Lua table, and a few entries differ. The run ends with a list such as:

```text
no sprite in the client for 3 monster(s) (add them to --sprite-names):
  MISSING 1001 SCORPION (scorpion)
```

For each one, find the real file name, then put it in a text file such as `build/sprite_names.txt`. One monster
per line: the id, a space, the sprite name. `#` starts a comment:

```powershell
python3 tools/assetgen/assetgen.py list --client raw_assets --ext spr --grep "몬스터\scorp"
```

```text
# id   sprite name (file name without .spr). This line is only an example of the format.
1001   scorpion_x
```

Then build them with `--ids 1001 --sprite-names build/sprite_names.txt`.

**Time:** each sheet takes a few seconds in pure Python. Rough guess, not measured on the real client: all
~1,000 monsters take about an hour. Use `--ids` for the monsters on the maps you test first, and
`--skip-existing` to resume.

#### NPC sprites

```powershell
# the Kafra ladies first, to check it works
python3 tools/assetgen/assetgen.py npc --client raw_assets --out build/sprites --ids 112-117
# then all of them (resumable)
python3 tools/assetgen/assetgen.py npc --client raw_assets --out build/sprites --skip-existing
```

This writes `npc<id>.png/.json`, where `<id>` is the NPC's sprite class (the number in a script line such as
`prontera,146,89,6	script	Kafra Employee	117,{`). The ids and names come from rAthena's
`rathena/src/map/npc.hpp` (`enum e_job_types`, about 1,300 `JT_` entries). `JT_4_F_KAFRA1` = 117 becomes
`data\sprite\npc\4_f_kafra1.spr` + `.act`, which is how the client's own `jobname` Lua table maps them. So the
client's Lua files (often compiled) are not needed. Warps (45), hidden NPCs (111, 139) and invisible ones
(32767) have no sprite and are skipped.

| Option | Default | What it does |
|---|---|---|
| `--ids all` | every `JT_` id with a sprite | `117`, `46-125` or `112,117` |
| `--npc-hpp PATH` | `rathena/src/map/npc.hpp` | the header to read ids and names from |
| `--sprite-names FILE` | none | `id sprite_name` lines, as for `mob`, for looks whose file name differs |
| `--skip-existing` | off | carry on where an interrupted run stopped |

`npc.hpp` lists looks from newer episodes too, so with an older kRO client many ids end as
`MISSING <id> (<name>)`. That is expected and not a failure: only the NPCs on your maps matter. If one you
need is missing, find its file with
`python3 tools/assetgen/assetgen.py list --client raw_assets --ext spr --grep "sprite\npc\"` and add it to
`--sprite-names`.

NPCs that look like players (job ids such as 1-26 or 4001+) or monsters (1001+) use the player and
monster sheets, so build those too (sections 10.4 and 10.5).

### 10.6 Copy the sheets to the Mac and build the APK (optional)

**You no longer need this step.** With the resource server running (section 12), the app downloads the sheets
it needs from `build/sprites` on the EC2 server. Bundling them is still possible for an offline build: the
app uses `user://sprites/` (downloads) first and `res://assets/sprites/` second.

On the server, zip everything in `build/sprites` (player and monster sheets together):

```powershell
Compress-Archive -Force build/sprites/* build/sprites.zip
```

Copy `build\sprites.zip` to the Mac that exports the APK, through your RDP session or with `scp` if OpenSSH
Server is enabled on the instance. Then, on the Mac, from the repo folder:

```bash
unzip -o ~/Downloads/sprites.zip -d assets/sprites/
```

Open the project in the Godot editor once so it imports the new PNGs, then export (section 6). `project.godot`
imports textures without VRAM compression or mipmaps, so the sprites stay pixel-sharp. The export preset adds
`assets/sprites/*.json` to the APK. `assets/sprites/*` is git-ignored because the sheets are Gravity's art,
and they are never committed. They are only in your local APK until step 4 downloads them instead.

### 10.7 How the app uses the sheets

**Finding a sheet:** the app looks in `user://sprites/` first (where `AssetCache` stores downloads from the
resource server), then `res://assets/sprites/`. When the exact sheet is not on the phone, or the server has a
newer one, the app asks the resource server for it, shows the fallback below in the meantime, and switches to
the real sheet as soon as it arrives, without a restart.

| Unit (server object type) | Sheet it looks for | If none is found |
|---|---|---|
| Your character (and the character select / create previews) | `job<job>_<sex>_hair<head>`, then the Novice sheet (`job0`) with that hair, then any hair. Sex is the character's own (from the character list), or the account's on old packet versions. | the plain stand-in figure; "No sprite sheet yet" on the character screens |
| Other players (`0`) | same as your character | stand-in figure, light blue |
| Monsters (`5`), pets (`7`), homunculi (`8`), mercenaries (`9`), elementals (`10`) | `mob<job id>` | stand-in figure, red, plus a `GameWorld: no sheet mob<id>` line in the log |
| NPCs (`6`, also `1` and `12`) | by the class (job) id, because rAthena sends NPCs with a player or monster look as type `6` too: NPC classes (45-125, 401-999, 10001-19999) use `npc<id>`; job classes (below 45, 4001-9999) use the player sheet; anything else uses `mob<id>` | stand-in figure, yellow, plus a `GameWorld: no sheet npc<id>` line in the log |
| Warp portals (class 45) | none: a glowing blue ring on the ground | |
| Hidden NPCs (classes 111, 139, 32767) | not drawn | |

**Server packets the app now reads** (layouts checked against rAthena's `packets_struct.hpp` by compiling
the structs: 108, 107 and 114 bytes at PACKETVER 20211103):

| Packet | What the app does |
|---|---|
| `0x09FF` ZC_NOTIFY_STANDENTRY, `0x09FE` ZC_NOTIFY_NEWENTRY | shows the unit at its cell, facing its direction, with its name above it |
| `0x09FD` ZC_NOTIFY_MOVEENTRY | walks it from its start cell to its destination at its speed (a straight line: the app has no map walls yet) |
| `0x0088` ZC_STOPMOVE | puts it on the stopping cell |
| `0x08C8` ZC_NOTIFY_ACT | for hits (actions 0, 4, 8, 9, 10): the attacker turns to the target and plays **attack**, and a target that takes damage plays **hurt**. This includes your own character. |
| `0x0080` ZC_NOTIFY_VANISH | type 1 (died): plays **dead**, then removes it after 1.6 s. Other types remove it at once. |

All units are cleared when you change maps.

**Not done yet:**
- **Skills:** monster skills, cast bars and spell effects.
- **HP:** HP bars and damage numbers.
- **Clicking monsters:** you can't tap a monster to attack it yet; the attack button attacks the nearest one.
- **Player gear:** hats, weapons and hair colour on players.
- **NPCs:** shops (buy/sell windows), cut-in pictures, the minimap marks scripts set (`viewpoint`) and the
  Kafra storage window. NPC names keep the visible part before `#`.
- **Walls:** with a map downloaded (section 13), units walk round walls along the server's path; without one
  they still walk in a straight line.

### 10.8 Troubleshooting sprites

| What you see | Cause and fix |
|---|---|
| `UnicodeEncodeError: 'charmap' codec can't encode characters` | An older assetgen. JSON is now always written as UTF-8 (Windows defaults to cp1252, which has no Korean). `git pull` and run again. |
| `MISSING <id> <AEGIS> (<name>)` after `mob` | No `.spr`/`.act` under that name. Add the real name with `--sprite-names` (section 10.5). |
| `FAILED ...: not an SPR file` / `truncated ACT` | That file is damaged or a format version assetgen doesn't read. Send the line. It contains only the path. |
| Monsters show as red stand-ins in the app | The resource server has no `mob<id>` sheet, or the app cannot reach it. Check the Godot output for `GameWorld: no sheet mob<id>` and `[AssetCache]` lines, build that id with `mob`, and see section 12.8. |
| Your character is still the stand-in | The resource server has no `job<job>_<m\|f>_hair<n>` and no `job0_*` sheet, or the app cannot reach it. Build them with `sprite` (the manifest refreshes itself) and check section 12.8. The Godot output prints `SpriteActor: no RO sprite sheet for job …, sex …, hair …` with the exact look it searched for. |
| "No sprite sheet yet" on Character Select | Same as above. "Downloading sprite..." means the request is still running. |
| Sprites look blurry | Their PNGs were imported before `project.godot` turned off VRAM compression. In Godot, select `assets/sprites/*.png` and choose **Reimport**, or delete `.godot/imported` and reopen. |
| Sprites face the wrong way | Tell me the unit, the camera angle and the direction it walked. The mapping is in `SpriteActor._screen_direction()`. |

**Joystick did nothing while tapping the ground worked** (fixed): joystick targets were clamped to
`map_x_size`/`map_y_size`, read from the map-enter packet. In rAthena those bytes are the character's size
(always 5, marked "ignored"), not the map's, so every joystick step asked to walk to cell (4, 4) and the
server ignored it. The server never sends the map size; it will come from the map files (step 3). Rebuild the
APK to get the fix.

When reporting a problem, share the command's output. It shows only file names, sizes and ids, never
file contents.

### 10.9 Other local folders

- **`assets/icon.svg`, `assets/app_icon/`**: the app icon, an original "R" crest drawn for this project (not
  Gravity's Ragnarok artwork). The SVGs are the source. The Android launcher PNGs (`icon_192.png`, adaptive
  `icon_foreground_432.png` + `icon_background_432.png`) are rendered from them; after editing an SVG, re-render
  with any SVG renderer (for example headless Chrome) at those sizes.
- **`assets/sprites/`**: the sheets from section 10.6 (git-ignored). `SpriteActor` loads them by name, so there
  is nothing to assign in the editor.
- **`assets/maps/`, `assets/icons/`**: reserved for step 3 maps and item icons (development only, until step 4
  downloads them instead).

---

## 11. Architecture

- **`scripts/network/`**: `ClientTransport` interface and `TcpTransport` (`StreamPeerTCP`). No packet or UI logic.
- **`scripts/protocol/`**: `ByteReader`, `ByteWriter`, `PacketBuffer` (stream framing), `PacketObfuscation`,
  `ProtocolProfile` (opcodes and lengths for the pinned version), `RAthenaPackets` (encoders/decoders).
- **`scripts/protocol/generated/`**: server packet length tables generated by `tools/packetgen/` from rAthena.
- **`tools/assetgen/`**: server-side asset pipeline (Python, standard library). Reads the kRO client via `data.ini`, the GRFs and `data/`, and builds player and monster sprite sheets (section 10). `manifest.py` writes the resource manifests.
- **`tools/resource_server/`**: the resource server on TCP 7338 that sends `build/` files to the app (section 12).
- **`scripts/resources/`**: `ResourceClient` (threaded HTTPRequests to the resource server) and `AssetCache`
  (on-demand downloads into `user://sprites/`, checked before use). `Main` creates both; `AssetCache.instance`
  is how `SpriteSheet` reaches it.
- **`scripts/world/grid_coords.gd`**: the one place that converts RO cells `(gx, gy)` to Godot world `(wx, 0, wz)`.
- **`scripts/session/`**: `GameSession` state machine and `SkillCatalog` metadata.
- **`scripts/world/`, `scenes/world/`**: `GameWorld`, `CameraRig`, `SpriteActor`, `SpriteSheet` (finds,
  loads and caches `job…`/`mob…` sheets; also used by `scripts/ui/sprite_preview.gd` on the character screens).
  Other units go through one path. `RAthenaPackets.decode_zc_unit_entry` / `decode_zc_notify_vanish` /
  `decode_zc_notify_act` decode the packets. `GameSession._dispatch_unit_packet` keeps `GameSession.units`
  and emits `unit_appeared` / `unit_moved` / `unit_stopped` / `unit_vanished` / `unit_acted`. `GameWorld` then
  creates one `SpriteActor` per unit under its `Units` node. `SpriteActor` loads `job…`/`mob…` sheets
  (section 10.7) and picks the direction from the camera.
- **`scripts/ui/`, `scenes/ui/`**: `LoginScreen`, `CharSelectScreen`, `GameHUD` (stats, skill fan, attack, potions, chat, reconnect prompt), `SkillsPanel`, `GameMenu`.
- **`scripts/ui/game_menu.gd`**: the HUD's **Menu** window, with tabs for Status, Equipment, Inventory, Skills (opens
  `SkillsPanel`), Map, World, Party, Guild and Friends. What is live today:

  | Tab | Server data | Actions |
  |---|---|---|
  | Status | `ZC_STATUS`, `ZC_COUPLESTATUS`, `ZC_STATUS_CHANGE_ACK`, `ZC_PAR_CHANGE` (points, zeny, EXP) | Raise stat (`CZ_STATUS_CHANGE`) |
  | Skills | `ZC_SKILLINFO_*` | Level up, cast, assign to hotbar |
  | Map | map size and position from map enter / move | none |
  | World | current map name, drawn on a schematic town layout (not to scale) | none |
  | Inventory (usable items) | as below | **Quick slot 1 / 2** puts the item (by item id) on a HUD potion button |
  | Inventory, Equipment | `0x0B08`/`0x0B09`/`0x0B39`/`0x0B0B` item lists, pickup `0x0B41`, delete `0x07FA`, use/equip/unequip acks `0x01C8`/`0x0999`/`0x099A` (20211103 layouts only; the 20180620 reference profile skips them) | Use (`0x0439`), Equip (`0x0998`), Unequip (`0x00AB`); server errors show as a toast |
  | Party, Guild, Friends | **not decoded yet** | none |

  Item names come from `scripts/session/generated/item_names_pre_re.gd`, generated from rAthena's
  `db/pre-re/item_db_*.yml` by `python3 tools/itemgen/generate_item_names.py --rathena rathena --out scripts/session/generated/item_names_pre_re.gd`.
  Re-run it when the server's item DB changes. Custom items not in that DB show as `Item #<id>`.

  `GameSession.party`, `guild` and `friends` and their `*_updated` signals are the hooks the windows
  already read; decoding those packets fills them in without UI changes.

---

## 12. Resource server (sprite downloads, port 7338)

The sheets that `assetgen` writes to `build/sprites/` on the EC2 server reach the app through a small
resource server that runs on the **same instance**, next to rAthena. No web host, S3, CDN or IIS is
involved, and nothing is copied by hand. The app downloads only the sheets it is about to show, checks them,
keeps them in `user://sprites/`, and draws them without a restart.

```text
EC2 (Windows)                                          Phone
 login 6900 / char 6121 / map 5121  (rAthena, as configured)
 resource server 7338  ── HTTPS ──>  ResourceClient ─> AssetCache ─> user://sprites/
   └─ serves build/manifest.json,                          │  check size + SHA-256, JSON, PNG
      build/sprites/manifest.json and the sheets           └─> SpriteSheet ─> character screens, world
```

This is our own simple HTTP(S) protocol. It is not roBrowserLegacy's or any other client's resource protocol.
The rAthena servers and the game packets are unchanged.

### 12.1 What the server serves

| Request | Answer |
|---|---|
| `GET /health` | `{"status": "ok", "version", "uptime_s", "tls", "manifest": {...}}` |
| `GET /status` | the same, plus request, byte, error and rejected-connection counters |
| `GET /manifest.json` | index: each category's manifest with its SHA-256 and resource count |
| `GET /sprites/manifest.json` | every complete sheet: `sprites/<stem>` → type, version, and its PNG and JSON with size and SHA-256 |
| `GET /sprites/<stem>.png` / `.json` | the file, with `Content-Type`, `ETag` (its SHA-256), `X-Content-SHA256`, and `304` for `If-None-Match` |

Everything else is refused. Only `GET` and `HEAD`, only `/<category>/<name>.<ext>` with a plain name (letters,
digits, `_`, `-`), only the categories `sprites` (and `maps`, `models`, `textures`, reserved for later) and only
their file types. Encoded characters, `..`, backslashes, sub-folders, hidden files and symlinks or junctions that
lead outside the category folder get 400/403/404. The repository, `raw_assets/`, the GRFs, `config/`, logs and
the server's own config are never reachable. The server refuses port 3338, and it refuses plain HTTP on a
public address unless you pass `--allow-http`.

Limits: 64 connections at once (`max_connections`, then `503`), a 30 s socket timeout, URLs up to 512
characters. Files are streamed in 64 KB chunks. It is Python's threaded standard-library HTTP server behind
those limits. That fits a few hundred players fetching small sheets. It is not hardened against a
deliberate flood: keep the security group as tight as you can (12.5).

### 12.2 Manifests

`assetgen` refreshes the manifests after every `sprite` or `mob` run that writes into `build/sprites`, so a new
sheet is published as soon as it is built. Sheets are written to a temporary name and renamed into place (PNG
first, then JSON), the manifest lists a sheet only when both files exist, and manifests are replaced atomically.
Checksums are cached by size and modification time in `build/.manifest_cache.json`, so a refresh hashes only
changed files. The server reloads a manifest within 5 s of it changing, without a restart.

Rebuild them by hand (after copying sheets in yourself, for example):

```powershell
python tools/assetgen/assetgen.py manifest --dir build
```

`--no-manifest` on `sprite` or `mob` skips the refresh.

### 12.3 Set it up on EC2 (PowerShell, from `C:\ropsmobile`)

Nothing below has been run on the instance yet. Check each step's output. The commands say `python`; use
`python3` instead if that is what starts Python 3 on your server (as in section 10). The `.ps1` scripts try
`python`, `python3` and `py`.

1. **Update and check that 7338 is free** (no output = free):

   ```powershell
   git pull
   Get-NetTCPConnection -LocalPort 7338 -ErrorAction SilentlyContinue
   ```

2. **Build the manifests** (only needed once if the sheets were built before this change):

   ```powershell
   python tools/assetgen/assetgen.py manifest --dir build
   ```

3. **Try it locally first, plain HTTP on this machine only:**

   ```powershell
   python tools/resource_server/server.py --root build --host 127.0.0.1 --port 7338
   ```

   In a second PowerShell window:

   ```powershell
   Invoke-RestMethod http://127.0.0.1:7338/health
   Invoke-RestMethod http://127.0.0.1:7338/manifest.json
   Invoke-WebRequest http://127.0.0.1:7338/sprites/job0_m_hair1.png -OutFile $env:TEMP\job0_m_hair1.png
   Get-FileHash $env:TEMP\job0_m_hair1.png -Algorithm SHA256
   ```

   The hash must match `sprites/job0_m_hair1`'s PNG `sha256` in `/sprites/manifest.json` (Windows prints it in
   upper case). Stop the server with Ctrl+C.

4. **Get a TLS certificate** (12.4), then create the config:

   ```powershell
   Copy-Item tools\resource_server\config.example.json tools\resource_server\config.json
   notepad tools\resource_server\config.json
   ```

   Set `tls_cert` and `tls_key` to your PEM files. `config.json` is git-ignored. Keep the key outside the repo
   (for example `C:\rops-tls\`).

5. **Start, check, stop:**

   ```powershell
   .\tools\resource_server\start.ps1
   Get-NetTCPConnection -LocalPort 7338 -State Listen
   Invoke-RestMethod https://assets.example.com:7338/health
   Get-Content logs\resource_server.log -Tail 20 -Wait
   .\tools\resource_server\stop.ps1
   ```

   Replace `assets.example.com` with your certificate's name. `start.ps1 -Foreground` runs it in the window
   instead. `stop.ps1` asks the server to stop through `logs\resource_server.stop`, waits up to 10 s, and only
   then terminates it. The log rotates at 5 MB (5 old files kept).

   **Without PowerShell:** double-click `start_resource_server.bat` or `stop_resource_server.bat` in
   `C:\ropsmobile`. They run the same two scripts (with the execution policy bypassed for that one run only),
   say whether it worked, and wait for a key so the window stays open. `start_resource_server.bat -Foreground`
   from a command prompt keeps the server in that window. Do not use them while the scheduled task (step 6)
   is running the server.

6. **Start at boot and restart after a crash** (elevated PowerShell), then start it now:

   ```powershell
   .\tools\resource_server\install_task.ps1
   Start-ScheduledTask -TaskName "ROPS Resource Server"
   Get-ScheduledTask -TaskName "ROPS Resource Server" | Get-ScheduledTaskInfo
   ```

   The task runs as SYSTEM at start-up and restarts the server up to 999 times, one minute apart. The SYSTEM
   account must be able to read the repo and the certificate folder. Remove it with
   `Unregister-ScheduledTask -TaskName "ROPS Resource Server" -Confirm:$false`. Use either the task or
   `start.ps1`, not both at once (the second one fails because the port is taken).

### 12.4 TLS certificate

The app checks the certificate like a browser does, so it needs one from a public CA, issued for the name
the app connects to. Certificates for a bare IP address are not widely available. The simplest path:

1. Point a DNS name (for example `assets.example.com`) at the instance's Elastic IP.
2. Get a free Let's Encrypt certificate with [win-acme](https://www.win-acme.com/), saved as PEM files.
   HTTP validation needs inbound TCP 80 open for the few seconds it runs; DNS validation does not. Check
   win-acme's docs for the exact options of your version. Its PEM store writes `<name>-chain.pem` (use it as
   `tls_cert`) and `<name>-key.pem` (`tls_key`). Renewal runs as its own scheduled task; restart the resource
   server afterwards so it loads the new files.
3. In the app's `config/local_server.cfg`, set `[resources] host = "assets.example.com"` (12.6).

#### Reusing the website's certificate (XAMPP / Apache)

If the instance already serves `https://myragnarokonline.site` with XAMPP's Apache, the resource server can use
the same certificate (issued by SSL.com, valid until 25 June 2027 when this was written). Apache keeps the chain
in a separate file and Python wants the certificate followed by its chain in one file, so the two are combined.

1. Find the files Apache uses (the lines without `#`):

   ```powershell
   Get-ChildItem C:\xampp\apache\conf -Recurse -Filter *.conf | Select-String -Pattern "SSLCertificate"
   ```

   On this server, `conf\extra\httpd-ssl.conf` points to `conf/ssl.crt/myragnarokonline_site.crt` (certificate),
   `conf/ssl.key/myragnarokonline.site.key` (private key) and `conf/ssl.crt/myragnarokonline_site.ca-bundle`
   (chain). The paths are relative to `C:\xampp\apache`.

2. Check that the site serves a real certificate, not XAMPP's self-signed demo one (the issuer must be a CA, not
   `localhost`):

   ```powershell
   "" | C:\xampp\apache\bin\openssl.exe s_client -connect myragnarokonline.site:443 -servername myragnarokonline.site 2>$null | C:\xampp\apache\bin\openssl.exe x509 -noout -subject -issuer -enddate
   ```

3. Combine the certificate and the chain, then check the result. The subject must be the domain, and the count
   is 2 or more (it is 3 here):

   ```powershell
   New-Item -ItemType Directory -Force C:\rops-tls | Out-Null
   Get-Content "C:\xampp\apache\conf\ssl.crt\myragnarokonline_site.crt", "C:\xampp\apache\conf\ssl.crt\myragnarokonline_site.ca-bundle" | Set-Content C:\rops-tls\fullchain.pem -Encoding ascii
   C:\xampp\apache\bin\openssl.exe x509 -in C:\rops-tls\fullchain.pem -noout -subject
   (Select-String -Path C:\rops-tls\fullchain.pem -Pattern "BEGIN CERTIFICATE").Count
   ```

4. In `tools\resource_server\config.json` (note the key's name has a dot where the certificate has an
   underscore):

   ```json
   "tls_cert": "C:/rops-tls/fullchain.pem",
   "tls_key": "C:/xampp/apache/conf/ssl.key/myragnarokonline.site.key",
   "allow_http": false,
   ```

5. Open 7338 (12.5), start the server and check it, on the server and then from your own PC:

   ```powershell
   .\tools\resource_server\start.ps1
   Invoke-RestMethod https://myragnarokonline.site:7338/health
   ```

   Expect `status: ok` and `tls: True`. Apache keeps ports 80 and 443; the resource server only uses 7338.

6. In the app: `[resources] host = "myragnarokonline.site"` and `scheme = "https"` (12.6).

**When the certificate is renewed** (before June 2027): put the new files in XAMPP as usual, run the
`Get-Content ... | Set-Content` line from step 3 again, then restart the resource server (`stop.ps1`, then
`start.ps1`). The resource server keeps using the old certificate until it restarts.

The `.key` file is the private key: never copy it into the repo or the APK, and never paste its contents.

For a short test without a certificate, restrict the security group to your own IP (12.5) and run the
server on all addresses with `--allow-http`:

```powershell
python tools/resource_server/server.py --root build --host 0.0.0.0 --port 7338 --allow-http
```

Then, in the app's `config/local_server.cfg`, re-export the APK with:

```ini
[resources]
scheme = "http"
```

Never ship an APK that uses HTTP. Android 9 and
newer may block plain HTTP from apps; whether Godot's export allows it has **not been verified**.

### 12.5 Windows Firewall and the AWS security group

Do these only once the server runs with TLS (or for a short HTTP test restricted to your IP). Neither has been
changed by this commit.

```powershell
New-NetFirewallRule -DisplayName "ROPS Mobile Resource Server" -Direction Inbound -Protocol TCP -LocalPort 7338 -Action Allow
```

In the EC2 console: **Instances → your instance → Security → Security group → Edit inbound rules → Add rule**:

| Type | Protocol | Port | Source |
|---|---|---|---|
| Custom TCP | TCP | 7338 | **My IP** while testing; `0.0.0.0/0` (and `::/0` for IPv6) only when players outside your network must download |

Opening 7338 to everyone means anyone can download the generated sheets (Gravity's art, see section 10) and
load the server. Only the files listed in 12.1 are reachable. Do not open any other port for this.

### 12.6 App configuration

In `config/local_server.cfg` (copied from `config/local_server.example.cfg`, included in the APK; see section 3):

```ini
[resources]
host = ""            ; empty = the game server the player logs in to; set the certificate's DNS name for HTTPS
port = 7338
scheme = "https"     ; "http" only for a development server you control
enabled = true
max_cache_mb = 0     ; 0 = no limit; otherwise LRU sheets are removed above it
max_map_cache_mb = 0 ; maps on the phone (section 13); 0 = no limit
max_concurrent = 4
timeout_s = 20       ; seconds with no new data before a download is cancelled and retried
verbose = false      ; true logs every download
```

Without `local_server.cfg` the app uses these defaults with the login host. If that host is an IP address,
HTTPS downloads always fail (the certificate is for a name; the server log shows `TLS handshake failed ...
BAD_CERTIFICATE`), and the app logs a warning saying so. Set `host` to the certificate's domain, or log in with
the domain instead of the IP. The same file works in the editor,
desktop builds and the APK.

**No download at start-up** (since 2026-12-12). The app opens straight on the login screen; sprite sheets
download the first time a screen needs them (below). The old full download before login (`preload = "all"`,
about 506 MB for 1,920 sheets) was removed; a `preload` line left in `local_server.cfg` is ignored with a log
line. The plan is to ship the sprites inside the APK later, so the resource server only sends what changed.

**Before Character Select and before entering a map** the loading screen appears, with a percentage, only if a
sheet those screens need is still missing (for example a sheet added to the server since the app started).
A small **Downloading sprites (N)...** badge at the top of the screen shows any download running in the
background, such as a monster's sheet the first time it appears.

**On demand**, when a screen needs a sheet:

1. `SpriteSheet.find_player` / `find_mob` asks `AssetCache` for the exact sheet (and the Novice sheet with the
   same hair).
2. On the first request, `AssetCache` fetches `/sprites/manifest.json` (again after 15 minutes).
3. A sheet that is on the phone with the manifest's version is used at once. Otherwise both files are
   downloaded to `user://sprites/.tmp/`, checked (size, SHA-256, JSON layout, PNG decode, every frame inside
   the image), and moved into `user://sprites/`. A failed or corrupt download leaves the old copy in place.
4. `AssetCache.sprite_ready` makes the character screens and every `SpriteActor` showing that look switch to
   the new sheet. Each listens only for the sheets of its current look, so a slow download for a hair style
   the player already clicked past cannot replace the newer choice.

At most 4 downloads run at once, each file is fetched once however many actors want it, failures are retried
after 1, 3 and 8 s (not for 404), and a sheet that failed is tried again after a minute, never blocked for good.
Downloads are HTTPRequests polled from the main loop (512 KB a frame), so walking and the game connection keep
going. They do not use HTTPRequest threads: with threads Godot's HTTP client blocks, and cancelling a request
whose connection stalled froze the whole app (seen as the map screen stuck on "Checking cached resources...").
`timeout_s` is a stall timeout: a download that gets no new bytes for that long (also while connecting) is
cancelled and retried, however long the whole file takes.

The loading screen has no card: the title, progress bar, percentage and detail line are drawn on the backdrop,
over a dark fade at the bottom. Character select
prefetches the listed characters' sheets, and Create Character prefetches the hair styles next to the one shown.
Sheets of a map's units are released from memory when you leave the map.

**Offline:** sheets already in `user://sprites/` keep working when the resource server cannot be reached. They
stay after the app restarts. They are removed only when the app is uninstalled, or when a `max_cache_mb` limit
is set and reached.

### 12.6.1 Leaving the app and force stop

Going to the background (Home, switching apps, screen off) keeps you logged in: on return the app checks the
connection.

**A lost connection reconnects by itself** (since 2026-12-12). When the connection drops in game (network
change, server restart, no answer after coming back from the background), the app does not log out. A panel
shows "Connection lost. Reconnecting..." and the app logs in again with the same account, character server and
character, then puts you back where the server has you. A failed attempt (server down, "already logged in"
while rAthena still holds the old session) waits 5 s (`GameSession.RECONNECT_RETRY_SEC`) and tries again, with
the attempt number on screen, until it works. **Log Out** on that panel stops it. To do this the password is
kept in the app's memory while you play; it is never written to the phone and is dropped on Log Out (a force
stop clears memory too). The log shows `[GameSession] connection lost ...`, `reconnect attempt N failed ...` and
`reconnected after N attempt(s)`. A **force stop** (Settings > Apps > Force stop, or
swiping the app away when Android kills it) ends the process: the server closes the session when the
connection drops, and the next launch starts at the login screen. The password is never stored; **Remember
username** fills in the user name.

### 12.7 Android

- `INTERNET` permission: on in the Android preset (checked in `export_presets.cfg`). No storage permission is
  needed: `user://` is the app's private storage.
- HTTPS certificates are checked with Godot's built-in CA list. `trusted_cert` in `[resources]` can pin a
  self-signed certificate for a private test server instead (add the `.pem` to the preset's
  `include_filter`). Never put a private key in the project.
- Verified 2026-12-12: an APK exported on EC2 downloads sheets over HTTPS and shows them on the character
  screens. Not verified yet: plain HTTP on Android, the cache surviving a restart on a
  phone. Add them to section 9 when they pass.

### 12.8 Troubleshooting

| What you see | Cause and fix |
|---|---|
| `refusing plain HTTP on a public address` | No certificate configured. Set `tls_cert`/`tls_key`, or bind to `127.0.0.1`, or pass `--allow-http` for a short test. |
| `tls_cert file not found` / `tls_key file not found` | `config.json` still points at the example's `C:/rops-tls/...` files, or the certificate isn't there yet. Fix the paths (`Get-ChildItem C:\rops-tls`), or for a plain-HTTP test set `"tls_cert": ""`, `"tls_key": ""`, `"allow_http": true`. Older versions reported this as `cannot listen ... [Errno 2] No such file or directory (is another process using the port?)`; the port was never the problem. |
| `cannot listen on 0.0.0.0:7338: the port is already in use` | Another process has the port: `Get-NetTCPConnection -LocalPort 7338`, then `stop.ps1` or stop that process. |
| `TLS certificate or key could not be loaded` | The files exist but aren't PEM, or the key does not match the certificate. |
| `start.ps1`: `Resource server did not start (exit code N)` | The reason is in the log lines printed just above it. |
| `/health` works on the server but not from your PC | Windows Firewall rule or security group (12.5). Test from your PC: `Test-NetConnection assets.example.com -Port 7338`. |
| Godot: `[ResourceClient] ... TLS handshake failed` | The certificate is self-signed or issued for another name than `[resources] host`. |
| Logged out after a minute on Character Select / Create Character | Fixed 2026-12-12. rAthena closes a connection that sends nothing for `stall_time` (60 s, `conf/packet_athena.conf`); the app only sent keep-alives in game. It now sends the char server's `0x0187` and the login server's `0x0200` every 12 s too, and waits up to 10 s (was 4 s) for the server after the app comes back from the background. |
| Phone shows "Downloading sprite..." then "No sprite sheet yet", and the server log shows `TLS handshake failed from <phone IP>: ... BAD_CERTIFICATE` | The app connects by IP address. Set `[resources] host` to the domain in `config/local_server.cfg` on the machine that exports the APK (section 3) and export again, or log in with the domain. |
| Godot: `[ResourceClient] ... connection refused or server unavailable` / `timed out` | Server not running or port blocked. The app keeps using sheets already on the phone. |
| Godot: `[AssetCache] ...: invalid checksum` | The file changed after the manifest was written. Run `assetgen.py manifest --dir build`. |
| `manifest: N incomplete pair(s) ... left out` | A sheet has only its PNG or only its JSON. Build it again with `sprite`/`mob`. |
| A new sheet does not show up | Was the manifest refreshed (`/sprites/manifest.json` lists it)? The app re-reads the manifest every 15 minutes or after a restart. |
| `/status` shows many `rejected` | More than `max_connections` clients at once. Raise it in `config.json` if the instance can handle it. |

When reporting a problem, share the log lines. They contain file names, IPs and status codes, never file
contents or keys.

### 12.9 Not done yet

- Maps, models and textures: the categories exist on the server, but there is no generator or client code for them.
- Running the server as a real Windows service (the scheduled task covers start at boot and restarts).
- Hair colours and equipment sprites (section 10.7).

---

## 13. Maps (generation, delivery, rendering)

The real RO maps are built on the EC2 server from the kRO client, served by the same resource server on
7338, downloaded by the app when the player enters a map, and drawn in the 3D world. The APK contains no maps.

```text
raw_assets/ (kRO client)  ──  assetgen.py map  ──>  build/maps/<map>/ + build/models/
                                                          │  resource server :7338 (maps/manifest.json, models/manifest.json)
App: map change ──> MapCache (download + SHA-256 check) ──> user://maps/<map>/, user://models/
                ──> MapLoader (GLTFDocument) ──> terrain, objects, light, water ──> MapData (cells, heights, paths)
```

**Status (2026-12-12):** the generator, the server side and the app side are written and pass automated tests
on small hand-made map files (31 assetgen tests, 20 resource server tests, 347 GDScript tests, plus a rendered
check of the test map). **They have not been run on the real kRO client, on EC2 or on a phone.** Prontera is the
first real target; expect fixes once it is generated (texture orientation, light direction and model placement
can only be checked on a real map).

### 13.1 Supported formats

The layouts follow roBrowserLegacy's loaders (`src/Loaders/Altitude.js`, `Ground.js`, `World.js`, `Model.js`),
the same reference the sprite pipeline uses. Unsupported versions are refused, never guessed.

| File | Versions | Notes |
|---|---|---|
| `.gat` | 1.x | cell types per rAthena `map_gat2cell` (0, 2, 4, 6 walkable; 1 wall; 3 walkable water; 5 gap) |
| `.gnd` | 1.5 – 1.9 | top tiles and front/right walls; lightmap shadow + colour baked into vertex colours (one sample per corner, not the client's smoothing); the 1.8+ water block is skipped (water comes from the RSW) |
| `.rsw` | 1.2 – 2.7 | models, lights, sounds, effects, water, light; lights/sounds/effects are kept in `environment.json` but not drawn yet |
| `.rsm` | 1.1 – 1.6 | static: animated nodes are drawn at their first keyframe; flat normals (smooth shading groups are ignored) |
| `.rsm` 2.x (RSM2) | **not supported** | reported by `map-info` and left out of the map |
| textures | BMP 8/24/32-bit, TGA 24/32-bit (raw, RLE) | magenta is transparent; larger than `--max-texture` (512) are halved |

### 13.2 Build a map on EC2 (PowerShell, `C:\ropsmobile`)

Check a map first (writes nothing):

```powershell
python tools/assetgen/assetgen.py map-info --client raw_assets --map prontera
```

It prints the size, versions, walkable/blocked/water cells, how many models can't be converted (missing or RSM2)
and which textures are missing.

Build it (the manifests refresh by themselves, and the running resource server picks the map up within 5 s):

```powershell
python tools/assetgen/assetgen.py map --client raw_assets --map prontera --out build
```

More maps, or rebuild one:

```powershell
python tools/assetgen/assetgen.py map --client raw_assets --map prt_fild08 --map payon --map geffen --out build
python tools/assetgen/assetgen.py map --client raw_assets --map prontera --out build --force-models
```

| Option | Default | What it does |
|---|---|---|
| `--map NAME` | (required) | map name without `.gat`; repeat for several |
| `--out DIR` | `build` | resource root |
| `--max-texture N` | 512 | largest texture side; bigger ones are halved |
| `--force-models` | off | rebuild shared models that already exist (normally reused across maps) |
| `--skip-existing` | off | leave maps that are already built |
| `--no-manifest` | off | do not refresh `maps/manifest.json` / `models/manifest.json` |

Each map ends with a line like `wrote maps/prontera: 312x392 cells, N terrain triangles, N objects of N models,
N MB, N s`, then any model or texture that was left out. Rebuilding is safe while players are online: a map is
written into `build/maps/.prontera.building` and swapped in only when complete.

### 13.3 What is generated

```text
build/maps/<map>/terrain.glb       ground, cliffs and walls; one material per ground texture; lighting baked in
build/maps/<map>/walk.bin          "RWLK", u16 version 1, u16 coordinate version 1, u32 width, u32 height,
                                   f32 cell size, then per cell: u8 GAT type + 4 f32 corner heights (Godot units, up)
build/maps/<map>/objects.json      {"models": [ids], "instances": [{"model": id, "xform": 12 floats, "name"}]}
build/maps/<map>/environment.json  light (diffuse, ambient, direction), water (level, has_water), ground bounds,
                                   RSW lights / sounds / effects (kept for later)
build/maps/<map>/minimap.png       walkable (tan) / blocked (dark) / water (blue), north up
build/maps/<map>/map.json          size, versions, required models, triangle/object counts, what was left out
build/models/rsm_<id>.glb          one per RSM file, shared by every map; textures embedded
```

`xform` is a Godot `Transform3D`: basis x, y, z columns, then the origin. In `maps/manifest.json` each map lists
its files (size, SHA-256), its total `bytes`, the models it `requires`, and the coordinate/walk versions the app
checks before using it.

**Coordinates** (`tools/assetgen/mapgen/coords.py`, the one conversion, matched by `scripts/world/map_data.gd`): one
GAT cell = `GridCoords.CELL_SIZE` (1.0); a GND tile is 2x2 cells and shares the GAT origin; RO heights grow
downwards and become `+Y` up; RO `+y` (north) becomes `-Z`. Cell `(x, y)` is centred at `(x + 0.5, h, -(y + 0.5))`,
exactly as before, so server coordinates land where they always did. RSW positions are relative to the map centre
(`gnd.width, gnd.height` cells) as in roBrowser's `createInstance`.

### 13.4 In the app

1. On a map change the loading screen shows **Preparing <map>**: `MapCache` reads `maps/manifest.json` and
   `models/manifest.json`, downloads the map's files and the shared models it needs (only those missing or
   changed), with a **byte** progress bar and MB. Each file is checked (size and SHA-256) before it replaces
   the old copy. Files go to `user://maps/<map>/` and `user://models/`. **On a failure the app retries by
   itself**: the screen shows the reason and "Retrying in 5 s..." (`MAP_RETRY_SEC` in `main.gd`) and tries
   again until it works; there are no Retry / Continue buttons and no plain-ground fallback. Nothing moving
   for 120 s (`MAP_STALL_SEC`) also counts as a failure. If the files on the phone can't be read when building,
   they are marked unchecked and downloaded again. The log shows `[MapCache] <map>: cache check/download took
   N ms`.
2. `MapLoader` builds the world (the screen says **Building world...**, then **Loading models...**; the log
   shows `[MapLoader] <map>: terrain loaded in N ms`): the terrain GLB, each model GLB once (instances share meshes and materials),
   objects placed 40 per frame, the map's light and ambient, and a water plane where the map has water cells.
3. `MapData` (from `walk.bin`) gives walkable cells, the terrain height under any point, tap picking on the
   terrain, and the path a walk follows: 8 directions, no diagonal past a blocked corner (rAthena's rule).
   Characters stand on the terrain and walk round walls; tapping a wall walks to the nearest open cell next to it;
   the joystick slides along walls or stops in front of them. The server still decides every move.
4. The player, other players and monsters are re-placed on the terrain once the map is ready.

Maps are downloaded only when entered (not at start-up). An installed map opens offline. A map the server doesn't
have yet keeps retrying with "this map is not on the server yet" until it is built (13.2); a resource server
that isn't configured at all still shows the plain ground.

**Walking.** Tapping the ground walks to that tile (the server's path, round walls). The **joystick walks one
tile at a time**: each step is one of 8 directions (the stick snapped to the nearest 45°, relative to the
camera), and the next tile is asked for just before the current step ends (half the ping plus 80 ms), after
the server confirmed the last one, so a held stick walks without pausing and a new direction takes effect on
the next tile. A blocked tile slides to the neighbouring direction; a diagonal needs both tiles beside it open
(rAthena's rule). Code: `GameWorld.step_move_from_joystick()`.

**Camera.** By default it faces straight north with the player in the middle of the screen, looking down at
50° in 3D perspective, as in the original client (it used to be turned 12°, which looked slanted).
**By hand:** pinch two fingers on open ground to zoom, twist them to rotate the map (both at once work).
**Camera** resets it to north. (The `<` `>` rotate buttons under the minimap were removed.) A one-finger tap
walks when the finger lifts (a finger that moved or stayed down over 0.6 s is not a tap), so starting a
pinch never sends the character walking. On desktop: click walks, the mouse wheel zooms, right-drag rotates.
Code: `GameHUD._on_world_tap_input()`.

**Minimap.** It shows the map's own picture (`maps/<map>/minimap.png`: walkable tan, blocked dark, water blue,
north up) centred on the character and zoomed in, with an arrow for the camera direction. **+ / −** on the
minimap change how much of the map it shows (16 to 120 cells from the centre; 36 by default). A map that isn't
downloaded shows the plain radar.

**HUD layout** (1280×720 design size, wider screens stretch), modelled on modern mobile RO clients:

- **Top left:** status card (level badge, name and job, HP/SP bars, map and cell), and under it a column of
  round buttons: Menu, Skills, Cam (reset camera), Settings.
- **Top right:** FPS/ping, minimap with + / −, map name.
- **Bottom left:** joystick (240 px) and, beside it, the chat box: the last 6 lines on a see-through panel and a
  text field with **Send** that are always shown (faded until the field is tapped; a tap on open ground fades
  them again).
- **Bottom right:** an attack button in the corner (navy glass, ice-blue rim and glow) with a crossed-swords icon
  (`assets/ui/icons/attack.svg`: "Crossed swords" by Lorc, https://game-icons.net, licensed
  [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/); background removed, recoloured white with a dark
  outline. It is rendered at run time, so no import step; the export preset includes it),
  **6 skill buttons** on two rings of three around it (radius 120 / 192 px: left, diagonal, straight up;
  inner ring first), a **switch** button (`1-6` / `7-12`) that flips the six buttons between skill slots 1-6
  and 7-12, **2 potion quick slots** left of the switch. The buttons are made in
  code: `GameHUD._build_action_fan()` and `_build_chat_box()`.

**Attack.** The attack button sends `0x0437` CZ_REQUEST_ACT with action 7 (keep attacking) at the nearest monster within
14 cells (`GameSession.attack_nearest()`); the server walks the character into range.

**Potions.** `GameSession.potion_slots` holds two item ids (set from Menu → Inventory → **Quick slot 1/2**);
the button shows the item and how many are left, and a tap uses one stack of it (`0x0439` CZ_USE_ITEM). The
slots, like the skill slots, are kept in memory only and are empty after an app restart.

**Chat.** Sending is `0x00F3` CZ_REQUEST_CHAT with `"<name> : <text>"` (rAthena drops a line that doesn't start
with the character's own name). The chat box shows `0x008D` (others), `0x008E` (your own, echoed),
`0x009A` / `0x01C3` (announcements, gold) and `0x02C1` (NPC chat, green). Whispers, party and guild chat are
not done yet. The line rAthena sends on entering the game, "rAthena Version Git Hash: ..." (or "SVN: r...",
or "Cannot determine SVN/Git version."), is left out (`GameSession.is_server_version_line()`). To stop the
server sending it at all, set `display_version: no` in `rathena/conf/battle/client.conf`.

**NPC talk.** A speech bubble shows over each NPC within 5 cells (`GameWorld.TALK_ICON_CELLS`). Tapping an NPC
(feet, body or bubble, within 64 px) sends `0x0090` CZ_CONTACTNPC. rAthena accepts a click from up to 15 cells
(`area_size` 14 + 1). A tapped NPC further away makes the character walk up to it, and the talk starts by
itself once it is within range. Joystick or a ground tap cancels that. While a dialog is open, ground taps
do nothing, as on the RO client. The window (`scripts/ui/npc_dialog.gd`, bottom centre) follows the server:

| Server packet | Window |
|---|---|
| `0x00B4` ZC_SAY_DIALOG | adds a line (`^RRGGBB` colour codes are shown in colour) |
| `0x00B5` ZC_WAIT_DIALOG | **Next** → `0x00B9` CZ_REQ_NEXT_SCRIPT; the next line starts a new page |
| `0x00B6` ZC_CLOSE_DIALOG | **Close** → `0x0146` CZ_CLOSE_DIALOG |
| `0x00B7` ZC_MENU_LIST | one button per choice → `0x00B8` CZ_CHOOSE_MENU (1-based); **Cancel** sends 255 |
| `0x0142` / `0x01D4` ZC_OPEN_EDITDLG / STR | number or text box → `0x0143` / `0x01D5` |
| `0x08D6` ZC_CLEAR_DIALOG | clears the text |

`0x00B6` used to be skipped as "ZC_SPRITE_CHANGE"; it is the dialog's close button. Cut-ins (`0x01B3`),
`viewpoint` (`0x0144`) and `0x0BA1` (text alignment) are skipped. A map change or disconnect closes the window.
While the window shows no button, **Close** stays available, so a script that ends without `close` can't trap
the player.

**Settings.** The top-left Settings button (it replaced Exit) opens `scripts/ui/settings_panel.gd`: name, job,
base/job level, HP, SP, zeny and map with cell, then three buttons:
- **Character Select** sends `0x00B2` CZ_RESTART type 1. rAthena answers `0x00B3` ZC_RESTART_ACK. With 1, the
  app closes the map connection, logs in to the character server again with the same session keys
  (`CH_ENTER`) and shows the character list. With 0 (or `0x018B`, refused because of `prevent_logout`
  right after combat), a toast says to try again.
- **Log Out** goes back to the login screen.
- **Close** hides the panel.

**Unstuck.** When the resource server has no build of the map you are on (`MapCache.NOT_ON_SERVER`), the
loading screen retries every 5 s as before and also shows **Unstuck** in its top right corner. Any other
loading problem (download error, bad files) does not show it. Unstuck sends the chat command `@load` (warp to
save point). The server's warp then arrives as a normal map change and that map loads. If nothing happens
within 8 s, a line under the button says the server did not move you. See section 13.7 for the server setting.

**Theme.** `scripts/ui/rops_theme.gd` draws every screen in a dark "glass" style: see-through navy panels
with a thin silver-blue rim, round HUD buttons, blue action buttons (`#266BD1`), an ice-blue accent
(`#61BDFF`) for hover, focus and selection, gold (`#FFD56B`) only for names and levels, a blue-rimmed attack
button, green HP and blue SP bars, and a sans-serif font (Roboto / Noto Sans on Android). The constant names
are kept from the earlier wood-and-parchment theme (`COL_PARCHMENT` is now the window glass, `COL_INK_*`
the text on it), so screens did not need new code.

`[resources] max_map_cache_mb` in `config/local_server.cfg` limits the space maps use on the phone (0 = no limit;
the least recently used other maps are removed above it; shared models stay).

### 13.5 Troubleshooting

| What you see | Cause and fix |
|---|---|
| `map-info`: `not in the client: data\prontera.gat` | The map files are not in `raw_assets/` (GRFs or `data/`). Check `assetgen.py list --client raw_assets --grep prontera.` |
| `GND version 2.x is not supported` / `RSW version ...` | A newer format than listed in 13.1. Send the `map-info` output. |
| `UNSUPPORTED (RSM2 ...)` models | Newer kRO models; they are left out of the map until RSM2 is supported. |
| App: "Could not load prontera: this map is not on the server yet" | Build it (13.2), check `https://<host>:7338/maps/manifest.json` lists it. |
| App stuck on "Checking cached resources..." for minutes (before 2026-12-12) | The app froze while cancelling a stalled download (HTTPRequest threads). Fixed: downloads are polled and time out after `timeout_s` seconds without data; after 120 s without progress the map download retries by itself. If it still takes long, the log lines `cache check/download took` and `terrain loaded in` say which step. |
| App keeps "Retrying in 5 s..." with "no answer from the resource server for 120 s" | The resource server stopped answering. Check it runs (`start_resource_server.bat`) and `https://<host>:7338/maps/manifest.json` opens. |
| App: "the server's map was built for another app version" | The app and the generator disagree on the map format version. Rebuild the map with the current `git pull`, or update the app. |
| Textures mirrored / upside down, objects misplaced, lit from below | Not verifiable without the real client yet. Send a screenshot and the map name. |
| Character floats or sinks | Send the map and cell. Heights come from the GAT; the ground mesh from the GND; they should agree. |

### 13.6 Not done yet

- RSM2 models, animated models, sounds, effects, RSW point lights; smooth shading; water animation.
- Physics collision (picking and walls use the cell grid instead), camera obstruction by buildings, instancing
  with MultiMesh (each object is a node sharing its model's meshes).
- Download resume after an interrupted file (the server supports Range; the app re-downloads the file).
- Terrain chunking and texture atlases; measured performance on a phone (download size, load time, frame rate).

### 13.7 Let players use Unstuck (server setting)

Unstuck sends `@load`, and rAthena lets only some player groups use it. Out of the box, normal accounts
(group 0) can't, and the server then treats `@load` as an ordinary chat line. To allow it, on the EC2 server
edit `rathena\conf\groups.yml`. In the entry `Id: 0` (`Name: Player`), add `load: true` under `Commands:`:

```yaml
  - Id: 0
    Name: Player
    Level: 0
    Commands:
      changedress: true
      resurrect: true
      load: true
```

Then restart the map server (or type `@reloadatcommand` as a GM). This lets every player warp to their save
point at any time, like a free Butterfly Wing, so decide whether you want that on this server. Maps with the
`nowarp` flag still refuse it.
