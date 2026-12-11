# ROPS Mobile (Godot 4 Pre-Renewal Ragnarok Online Client)

Original, native Godot 4 + GDScript mobile client for a pre-renewal rAthena server.
Built from scratch without forking `roBrowserLegacy`, embedding a WebView, or wrapping the Windows RO executable.

---

## Compatibility Target & Project Status

- **Cloned official rAthena repository**: `./rathena` (ignored by Git via `.gitignore` and by Godot via `.gdignore`)
- **Pinned rAthena revision**: `1c3305835acb7387463b9e1395c2b58082bc8a1b`
- **Cloned upstream `PACKETVER`**: `20211103` (`rathena/src/config/packets.hpp`, where `PACKETVER_RE_NUM = 20211103`)
- **Pre-renewal vs `PACKETVER`**: `rathena/src/config/renewal.hpp` enables `RENEWAL` by default unless `PRERE` is defined. Pre-renewal gameplay and `PACKETVER` are separate settings.
- **Packet obfuscation**: `rathena/src/config/packets.hpp` enables `PACKET_OBFUSCATION` for `PACKETVER >= 20110817`, while `rathena/src/map/clif_obfuscation.hpp` sets `clif_cryptKey = {0, 0, 0}` for `PACKETVER > 20180307` unless custom `PACKET_OBFUSCATION_KEY1..3` are defined.
- **Current verification status**: All source files, scenes, and synthetic-fixture tests (`tests/run_tests.gd`) are in place. Headless GDScript test execution, Android APK export, live server connection, and physical-device verification have not been run yet because Godot 4 and Android SDK/`adb` are not installed on this build machine.

---

## Complete Configuration Guide

### Step 1: Inspect & Pin Your rAthena Server Target

If you are connecting to an existing private test server, inspect its exact configuration rather than assuming defaults. If you are building the cloned `./rathena` emulator for local pre-renewal testing:

1. **Record the server Git revision**:
   ```powershell
   git -C rathena rev-parse HEAD
   ```
2. **Confirm Pre-Renewal mode (`PRERE`) & `PACKETVER` separately**:
   - In `rathena/src/custom/defines_pre.hpp`, define pre-renewal gameplay and pin your chosen `PACKETVER` (for example `20211103` to match the cloned upstream default, or your existing Windows client's `PACKETVER` such as `20180620`):
     ```cpp
     #define PRERE
     #define PACKETVER 20211103
     ```
   - On Linux CMake/autotools builds, pre-renewal + packetver can also be set via:
     ```bash
     ./configure --disable-renewal --enable-packetver=20211103
     ```
3. **Check packet obfuscation settings**:
   - Check `rathena/src/config/packets.hpp` (`PACKET_OBFUSCATION`) and `rathena/src/map/clif_obfuscation.hpp`:
     - For `PACKETVER > 20180307`, `clif_cryptKey` is `{0, 0, 0}` unless `PACKET_OBFUSCATION_KEY1`, `PACKET_OBFUSCATION_KEY2`, and `PACKET_OBFUSCATION_KEY3` are explicitly defined in `src/custom/defines_pre.hpp`.
     - For `20110817 <= PACKETVER <= 20180307`, record the 3 hex keys from `clif_obfuscation.hpp` and check `packet_obfuscation` in `rathena/conf/battle/client.conf`.
4. **Configure rAthena private LAN endpoints (for mobile device testing)**:
   - On a physical Android phone connected to the same private LAN/Wi-Fi/VPN, `127.0.0.1` will point to the phone itself, **not** your server PC.
   - In `rathena/conf/char_athena.conf` (`char_ip`) and `rathena/conf/map_athena.conf` (`map_ip`), set your server host's private LAN IP (or configure `rathena/conf/subnet_athena.conf` so LAN clients receive the LAN IP instead of `127.0.0.1`).
   - In `rathena/conf/login_athena.conf`, verify `login_port` (default `6900`). Do **not** disable password checks or weaken production login settings.
   - Create a dedicated non-production test account in your test server database (e.g. MariaDB/MySQL `login` table) with at least one test character and some skill points / learned active skill (such as Novice `First Aid` or Swordman `Bash`).

---

### Step 2: Configure the Godot Client (`config/local_server.cfg`)

1. Copy `config/server_profile.example.cfg` to `config/local_server.cfg` (already git-ignored in `.gitignore`):
   ```powershell
   Copy-Item "config\server_profile.example.cfg" "config\local_server.cfg"
   ```
2. Edit `config/local_server.cfg` with your server details (**never** put real production credentials in this file):
   ```ini
   [server]
   host = "192.168.1.50"   ; Private LAN/VPN IP of your test rAthena login server
   login_port = 6900

   [protocol]
   profile_name = "rathena_20211103_prere"
   pinned_rathena_revision = "1c3305835acb7387463b9e1395c2b58082bc8a1b"
   effective_packetver = 20211103
   is_pre_renewal = true
   verified = true
   client_version_field = 55
   client_type = 0

   [obfuscation]
   enabled = false
   key0 = 0
   key1 = 0
   key2 = 0
   obfuscate_first_map_packet = true
   ```
3. **If your server uses a different `PACKETVER` (not `20211103` or `20180620`)**:
   - Inspect `rathena/src/common/packets.hpp`, `rathena/src/map/packets.hpp`, `rathena/src/map/packets_struct.hpp`, and `rathena/src/map/clif_shuffle.hpp` for your exact `PACKETVER`.
   - Update or add a factory in `scripts/protocol/protocol_profile.gd` matching your `CZ_ENTER`, `CZ_REQUEST_MOVE`, `CZ_USE_SKILL`, `CZ_USE_SKILL_TOGROUND`, `ZC_ACCEPT_ENTER`, `CHARACTER_INFO` stride, `ZC_SKILLINFO_LIST`, `ZC_SKILLINFO_UPDATE`, and `ZC_ACK_TOUSESKILL` sizes/opcodes.

> **Security Note**: Raw TCP (`TcpTransport`) and RO packet obfuscation are strictly for **private LAN/VPN development testing**. Wrap `ClientTransport` with TLS (`StreamPeerTLS` / reverse TLS proxy) before any public release. Never log passwords or session tokens.

---

### Step 3: Install Godot 4 & Android Build Tools

1. **Godot 4.3+ (Standard, GDScript)**:
   - Download Godot 4.3+ Standard (not .NET unless desired) and add `godot` to your `PATH`.
   - Open the project in Godot and install Android Export Templates via **Editor -> Manage Export Templates -> Download and Install**.
2. **Java & Android SDK**:
   - OpenJDK 17 (`C:\Program Files\Android\openjdk` if Android Studio is installed).
   - Android SDK (`platform-tools` / `adb`, `build-tools`, Android API 34) via Android Studio SDK Manager or `sdkmanager`.
   - In Godot **Editor -> Editor Settings -> Export -> Android**, set:
     - **Java SDK Path**
     - **Android SDK Path** (e.g. `%LOCALAPPDATA%\Android\Sdk`)
     - **Debug Keystore** (auto-generated via Android Studio or `keytool -genkey -v -keystore debug.keystore -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000`)

---

### Step 4: Run Automated Tests (Headless Godot 4)

All tests use synthetic fixtures and `MockTransport` (zero real credentials):

```powershell
godot --headless --path "c:\Users\villa\Desktop\ROPS Mobile" --script res://tests/run_tests.gd
```

Expected coverage:
- `GridCoords` world/grid conversions, 3-byte `PosDir`, and 6-byte `MoveData` bit-packing
- `PacketBuffer` fragmented 1-byte reads, combined packet bursts, invalid variable-length rejection, and unknown opcode safety
- `PacketObfuscation` 32-bit unsigned LCG progression and first-packet exemption
- Packet encoders/decoders and full Login -> Char -> Map -> Move (`ZC_STOPMOVE` reconciliation) -> Skill list / upgrade / cast / rejection -> Pause/Resume `RECONNECT_REQUIRED` transitions for both `20211103` and `20180620`.

---

### Step 5: Export & Install Test APK on Android

1. Export via Godot UI (**Project -> Export -> Android -> Export Project**) or CLI:
   ```powershell
   New-Item -ItemType Directory -Force -Path "build" | Out-Null
   godot --headless --path "c:\Users\villa\Desktop\ROPS Mobile" --export-debug "Android" "build/rops-mobile-test.apk"
   ```
2. Enable **Developer Options -> USB Debugging** on your Android phone, connect via USB, and install:
   ```powershell
   adb devices
   adb install -r "build\rops-mobile-test.apk"
   ```
3. Verify the end-to-end checklist on the physical phone:
   - Install -> Log in with test account -> Select existing character -> Enter map -> Confirm map name & spawn coordinates in HUD
   - Tap ground to move -> Confirm movement and UI tap isolation (tapping HUD/hotbar does not move character)
   - Open **Skills** -> Tap to inspect a skill -> **Assign to Hotbar** -> Cast from hotbar or Skills panel -> Confirm server result or rejection message
   - Switch away from the app and return -> Confirm session either resumes cleanly via `CZ_REQUEST_TIME` or prompts **Connection Interrupted / Reconnect**

---

### Step 6: Where to Place Ragnarok Online Files (Offline Asset Import)

This client does **not** bundle `.grf` archives or include a runtime GRF loader:

- **Raw RO client files / GRFs (never bundled into APK)**: place `data.grf`, `rdata.grf`, or extracted `.gnd`/`.rsm`/`.gat`/`.rsw`/`.spr`/`.act`/`.bmp`/`.tga` files inside `raw_assets/`. That folder has a `.gdignore` file and is listed in `.gitignore` so Godot never imports or exports it and Git never commits it.
- **Converted 3D Maps**: convert your authorized `.gnd` + `.rsm` + textures offline (e.g. via Blender / BrowEdit export to `.glb` with embedded PNG textures) into `assets/maps/<map_name>.glb`, aligned to `1.0` Godot unit = `1` RO cell (`GridCoords.CELL_SIZE`).
- **Converted 2D Character Sprites**: export authorized `.spr` + `.act` frames offline into an orthographic PNG sprite sheet (`4x3` or `8xN` frames) under `assets/sprites/` and assign it to `SpriteActor`'s `Sprite3D` texture with `Nearest` filtering.
- **Skill / UI Icons**: place converted PNG icons under `assets/icons/`.

---

## Architecture Summary

- **`scripts/network/`**: `ClientTransport` interface and `TcpTransport` (`StreamPeerTCP` wrapper). Zero packet or UI logic.
- **`scripts/protocol/`**: `ByteReader`, `ByteWriter`, `PacketBuffer`, `PacketObfuscation`, `ProtocolProfile`, `RAthenaPackets`.
- **`scripts/world/grid_coords.gd`**: single shared RO cell `(gx, gy)` <-> Godot 3D world `(wx, 0, wz)` module and bit-packers.
- **`scripts/session/`**: `GameSession` state machine + `SkillCatalog` metadata.
- **`scripts/world/` & `scenes/world/`**: `GameWorld`, `CameraRig`, `SpriteActor` (billboarded 2D sprite + procedural fallback sheet).
- **`scripts/ui/` & `scenes/ui/`**: `LoginScreen`, `CharSelectScreen`, `GameHUD` (compact stats + 6-slot touch hotbar + reconnect modal), `SkillsPanel`.
