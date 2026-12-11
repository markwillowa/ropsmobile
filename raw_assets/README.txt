Raw Ragnarok Online client files for the server-side asset pipeline (tools/assetgen).

On the EC2 server, put the kRO client here, laid out like a Windows install:

  raw_assets/data/      loose files (override the GRFs)
  raw_assets/data.ini   GRF order
  raw_assets/data.grf

Then, from the repo root:

  python3 tools/assetgen/assetgen.py info --client raw_assets

Full instructions: README.md section 10 and tools/assetgen/README.md.

This folder has a `.gdignore` file so Godot never imports it (nothing here reaches the
APK), and everything except this file and .gdignore is git-ignored, as are *.grf and *.gpf.
Never commit client files.
