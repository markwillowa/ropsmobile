# resource_server: sends generated assets to the app

Serves `build/manifest.json`, `build/sprites/manifest.json` and the sheets in `build/sprites/` to ROPS
Mobile over HTTPS, on TCP 7338 by default. It runs on the EC2 instance next to rAthena. Python 3.8+
standard library only.

| File | What it is |
|---|---|
| `server.py` | the server (`--help` lists every option) |
| `config.example.json` | copy to `config.json` (git-ignored) and set the TLS paths |
| `start.ps1` / `stop.ps1` | start in the background / stop gracefully (Windows) |
| `install_task.ps1` | scheduled task: start at boot, restart after a crash |
| `tests/` | `python3 -m unittest discover -s tools/resource_server/tests -v` |

Setup, TLS, firewall, security group, app configuration and troubleshooting: main README, section 12.
