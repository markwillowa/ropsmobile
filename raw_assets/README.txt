Place your raw, unbundled Ragnarok Online client files here for offline conversion
(for example: data.grf, rdata.grf, extracted .gnd/.rsm/.gat/.rsw/.spr/.act/.bmp/.tga).

This folder has a `.gdignore` file and is listed in `.gitignore` so Godot will NOT
scan or bundle raw GRF archives into the Android APK, and Git will not commit them.

Export converted Godot-ready assets into:
- `assets/maps/`    (.glb / .gltf + .png textures)
- `assets/sprites/` (.png sprite sheets)
- `assets/icons/`   (.png skill/UI icons)
- `assets/audio/`   (.ogg / .wav optional)
