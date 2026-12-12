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

**What has been verified so far:** the headless test suite passes (268 tests, Godot 4.3 on macOS,
2026-12-12), as do the asset pipeline's Python tests. APK export from this revision, a live server connection
and the physical-device checklist (section 9) have **not** been confirmed yet. Update this line as each one
passes.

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

Two ways, both private-network only:

1. **In the app:** on the login screen open **Settings** and enter the PC's LAN IP and port `6900`.
   This is saved on the phone (host, port and username only; passwords are never saved).
2. **Baked into the APK:** copy `config/server_profile.example.cfg` to `config/local_server.cfg` and edit it.
   This file is git-ignored and is included in the APK by the export preset (`include_filter`).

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
anchors, mirrored directions, the PNG output, and the `sprite` and `mob` commands end to end (missing
sprites, `--sprite-names`, `--skip-existing`):

```bash
python3 -m unittest discover -s tools/assetgen/tests -v
```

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
4. Open **Skills** → tap a skill → **Assign to Hotbar** → cast it → the server's result (or its rejection,
   e.g. not enough SP) is shown.
5. Switch away from the app and back → the session resumes, or a **Reconnect** prompt appears.
6. With player sheets installed (section 10.4): your character is the real Novice sprite and turns to face the
   way it walks. Rotate the camera: it keeps facing the same way on the map. Character Select and Create
   Character show the same sprite.
7. Push the joystick: the character walks that way (relative to the camera), and keeps walking while the
   stick is held. Releasing stops it after the current step.
8. Walk to a field with monsters (for example `prt_fild08`), with monster sheets installed (section 10.5):
   monsters appear with their names, walk around, play attack/hurt when you fight, and play their death
   animation before disappearing. Without sheets they are red stand-in figures.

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
| 3 | Maps: `.gat` → walkability grid, `.gnd` + `.rsw` + `.rsm` → `.glb` (1 unit = 1 cell, `GridCoords.CELL_SIZE`) | Planned |
| 4 | HTTP `manifest.json` on the server + `AssetCache` in the app, with placeholders as fallback | Planned |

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
- **Character select:** the selected character stands above its details. Tap it to turn it around.
- **Create Character:** a Novice with the chosen sex and hair style. It updates as you change them.

If a character has no sheet, the app falls back to the Novice sheet with the same hair, then any hair. If none
exists, the screens show "No sprite sheet yet" and the world shows the plain stand-in figure. Hair colours
(palettes) aren't drawn yet: every hair colour shows the default.

### 10.5 Monster sprites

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

### 10.6 Copy the sheets to the Mac and build the APK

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

**Finding a sheet:** the app looks in `user://sprites/` first (step 4 will download there), then
`res://assets/sprites/`.

| Unit (server object type) | Sheet it looks for | If none is found |
|---|---|---|
| Your character (and the character select / create previews) | `job<job>_<sex>_hair<head>`, then the Novice sheet (`job0`) with that hair, then any hair. Sex is the character's own (from the character list), or the account's on old packet versions. | the plain stand-in figure; "No sprite sheet yet" on the character screens |
| Other players (`0`), NPCs with a player look (`1`) | same as your character | stand-in figure, light blue |
| Monsters (`5`), pets (`7`), homunculi (`8`), mercenaries (`9`), elementals (`10`), NPCs with a monster look (`12`) | `mob<job id>` | stand-in figure, red, plus a `GameWorld: no sheet mob<id>` line in the log |
| Other NPCs (`6`) | none yet (NPC sprite names come from the client's Lua tables) | stand-in figure, yellow |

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
- **Clicking monsters:** you can't tap a monster to attack it yet.
- **Player gear:** hats, weapons and hair colour on players.
- **NPCs:** their own sprites.
- **Walls:** paths that go around walls (needs step 3).

### 10.8 Troubleshooting sprites

| What you see | Cause and fix |
|---|---|
| `UnicodeEncodeError: 'charmap' codec can't encode characters` | An older assetgen. JSON is now always written as UTF-8 (Windows defaults to cp1252, which has no Korean). `git pull` and run again. |
| `MISSING <id> <AEGIS> (<name>)` after `mob` | No `.spr`/`.act` under that name. Add the real name with `--sprite-names` (section 10.5). |
| `FAILED ...: not an SPR file` / `truncated ACT` | That file is damaged or a format version assetgen doesn't read. Send the line. It contains only the path. |
| Monsters show as red stand-ins in the app | That `mob<id>` sheet is not in `assets/sprites/`. Check the Godot output for `GameWorld: no sheet mob<id>`, build that id, copy it and re-export. |
| Your character is still the stand-in | No `job<job>_<m\|f>_hair<n>` and no `job0_*` sheet in the APK. Build them with `sprite`, unzip them into `assets/sprites/`, open the project in Godot so it imports them, and export again. The Godot output prints `SpriteActor: no RO sprite sheet for job …, sex …, hair …` with the exact look it searched for. |
| "No sprite sheet yet" on Character Select | Same as above: the sheets aren't in this APK. |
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
- **`tools/assetgen/`**: server-side asset pipeline (Python, standard library). Reads the kRO client via `data.ini`, the GRFs and `data/`, and builds player and monster sprite sheets (section 10).
- **`scripts/world/grid_coords.gd`**: the one place that converts RO cells `(gx, gy)` to Godot world `(wx, 0, wz)`.
- **`scripts/session/`**: `GameSession` state machine and `SkillCatalog` metadata.
- **`scripts/world/`, `scenes/world/`**: `GameWorld`, `CameraRig`, `SpriteActor`, `SpriteSheet` (finds,
  loads and caches `job…`/`mob…` sheets; also used by `scripts/ui/sprite_preview.gd` on the character screens).
  Other units go through one path. `RAthenaPackets.decode_zc_unit_entry` / `decode_zc_notify_vanish` /
  `decode_zc_notify_act` decode the packets. `GameSession._dispatch_unit_packet` keeps `GameSession.units`
  and emits `unit_appeared` / `unit_moved` / `unit_stopped` / `unit_vanished` / `unit_acted`. `GameWorld` then
  creates one `SpriteActor` per unit under its `Units` node. `SpriteActor` loads `job…`/`mob…` sheets
  (section 10.7) and picks the direction from the camera.
- **`scripts/ui/`, `scenes/ui/`**: `LoginScreen`, `CharSelectScreen`, `GameHUD` (stats, hotbar, reconnect prompt), `SkillsPanel`, `GameMenu`.
- **`scripts/ui/game_menu.gd`**: the HUD's **Menu** window, with tabs for Status, Equipment, Inventory, Skills (opens
  `SkillsPanel`), Map, World, Party, Guild and Friends. What is live today:

  | Tab | Server data | Actions |
  |---|---|---|
  | Status | `ZC_STATUS`, `ZC_COUPLESTATUS`, `ZC_STATUS_CHANGE_ACK`, `ZC_PAR_CHANGE` (points, zeny, EXP) | Raise stat (`CZ_STATUS_CHANGE`) |
  | Skills | `ZC_SKILLINFO_*` | Level up, cast, assign to hotbar |
  | Map | map size and position from map enter / move | none |
  | World | current map name, drawn on a schematic town layout (not to scale) | none |
  | Inventory, Equipment | `0x0B08`/`0x0B09`/`0x0B39`/`0x0B0B` item lists, pickup `0x0B41`, delete `0x07FA`, use/equip/unequip acks `0x01C8`/`0x0999`/`0x099A` (20211103 layouts only; the 20180620 reference profile skips them) | Use (`0x0439`), Equip (`0x0998`), Unequip (`0x00AB`); server errors show as a toast |
  | Party, Guild, Friends | **not decoded yet** | none |

  Item names come from `scripts/session/generated/item_names_pre_re.gd`, generated from rAthena's
  `db/pre-re/item_db_*.yml` by `python3 tools/itemgen/generate_item_names.py --rathena rathena --out scripts/session/generated/item_names_pre_re.gd`.
  Re-run it when the server's item DB changes. Custom items not in that DB show as `Item #<id>`.

  `GameSession.party`, `guild` and `friends` and their `*_updated` signals are the hooks the windows
  already read; decoding those packets fills them in without UI changes.
