"""Minimal glTF 2.0 binary (GLB) writer: triangle meshes with positions, normals, one UV set,
optional vertex colours, PNG textures embedded in the file, and simple materials.

Enough for Godot's runtime GLTFDocument. Non-indexed triangles (every 3 vertices one triangle).
Materials can be unlit (KHR_materials_unlit) for terrain whose lighting is baked into the colours.
"""

from __future__ import annotations

import array
import hashlib
import json
import math
import struct
from typing import Dict, List, Optional, Sequence


def _floats(values) -> bytes:
    a = array.array("f", values)
    if a.itemsize != 4:
        raise RuntimeError("float is not 32-bit on this platform")
    if struct.pack("=I", 1) != struct.pack("<I", 1):
        a.byteswap()
    return a.tobytes()


def face_normals(positions: Sequence[Sequence[float]]) -> List[List[float]]:
    """One normal per vertex: the flat normal of its triangle (counter-clockwise = front)."""
    out = []
    for i in range(0, len(positions) - 2, 3):
        a, b, c = positions[i], positions[i + 1], positions[i + 2]
        ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
        n = math.sqrt(nx * nx + ny * ny + nz * nz)
        nrm = [nx / n, ny / n, nz / n] if n > 1e-12 else [0.0, 1.0, 0.0]
        out.extend([nrm, nrm, nrm])
    return out


class GlbBuilder:
    def __init__(self, generator: str = "ROPS Mobile assetgen"):
        self.gltf: dict = {"asset": {"version": "2.0", "generator": generator}, "scenes": [{"nodes": []}],
                           "scene": 0, "nodes": [], "meshes": [], "materials": [], "accessors": [],
                           "bufferViews": [], "buffers": [], "images": [], "textures": [], "samplers": []}
        self.bin = bytearray()
        self._images: Dict[str, int] = {}
        self._unlit = False
        self.triangles = 0

    def _view(self, data: bytes, target: Optional[int] = None) -> int:
        while len(self.bin) % 4:
            self.bin.append(0)
        view = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            view["target"] = target
        self.bin += data
        self.gltf["bufferViews"].append(view)
        return len(self.gltf["bufferViews"]) - 1

    def _accessor(self, values: Sequence[Sequence[float]], kind: str, with_bounds: bool = False) -> int:
        flat = [c for v in values for c in v]
        acc = {"bufferView": self._view(_floats(flat), 34962), "componentType": 5126,
               "count": len(values), "type": kind}
        if with_bounds and values:
            n = len(values[0])
            acc["min"] = [min(v[i] for v in values) for i in range(n)]
            acc["max"] = [max(v[i] for v in values) for i in range(n)]
        self.gltf["accessors"].append(acc)
        return len(self.gltf["accessors"]) - 1

    def add_image_png(self, png: bytes) -> int:
        key = hashlib.sha1(png).hexdigest()
        if key in self._images:
            return self._images[key]
        if not self.gltf["samplers"]:
            # linear filtering, repeat (RO texture coordinates may run past 1)
            self.gltf["samplers"].append({"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497})
        self.gltf["images"].append({"bufferView": self._view(png), "mimeType": "image/png"})
        self.gltf["textures"].append({"sampler": 0, "source": len(self.gltf["images"]) - 1})
        self._images[key] = len(self.gltf["textures"]) - 1
        return self._images[key]

    def add_material(self, name: str, texture: Optional[int], alpha_mode: str = "OPAQUE",
                     double_sided: bool = True, unlit: bool = False, alpha: float = 1.0) -> int:
        pbr = {"baseColorFactor": [1.0, 1.0, 1.0, alpha], "metallicFactor": 0.0, "roughnessFactor": 1.0}
        if texture is not None:
            pbr["baseColorTexture"] = {"index": texture}
        mat = {"name": name, "pbrMetallicRoughness": pbr, "alphaMode": alpha_mode, "doubleSided": double_sided}
        if alpha_mode == "MASK":
            mat["alphaCutoff"] = 0.5
        if unlit:
            mat["extensions"] = {"KHR_materials_unlit": {}}
            self._unlit = True
        self.gltf["materials"].append(mat)
        return len(self.gltf["materials"]) - 1

    def add_mesh(self, name: str, primitives: List[dict]) -> int:
        """primitives: {"positions", "uvs", "material", optional "normals", "colors" (RGBA 0-1)}."""
        prims = []
        for p in primitives:
            pos = p["positions"]
            if not pos:
                continue
            attrs = {"POSITION": self._accessor(pos, "VEC3", True),
                     "NORMAL": self._accessor(p.get("normals") or face_normals(pos), "VEC3"),
                     "TEXCOORD_0": self._accessor(p["uvs"], "VEC2")}
            if p.get("colors"):
                attrs["COLOR_0"] = self._accessor(p["colors"], "VEC4")
            prims.append({"attributes": attrs, "material": p["material"], "mode": 4})
            self.triangles += len(pos) // 3
        self.gltf["meshes"].append({"name": name, "primitives": prims})
        return len(self.gltf["meshes"]) - 1

    def add_node(self, name: str, mesh: Optional[int] = None, root: bool = True) -> int:
        node = {"name": name}
        if mesh is not None:
            node["mesh"] = mesh
        self.gltf["nodes"].append(node)
        idx = len(self.gltf["nodes"]) - 1
        if root:
            self.gltf["scenes"][0]["nodes"].append(idx)
        return idx

    def to_bytes(self) -> bytes:
        g = dict(self.gltf)
        while len(self.bin) % 4:
            self.bin.append(0)
        g["buffers"] = [{"byteLength": len(self.bin)}]
        for key in ("images", "textures", "samplers", "materials"):
            if not g[key]:
                del g[key]
        if self._unlit:
            g["extensionsUsed"] = ["KHR_materials_unlit"]
        js = json.dumps(g, separators=(",", ":")).encode("utf-8")
        js += b" " * ((4 - len(js) % 4) % 4)
        total = 12 + 8 + len(js) + 8 + len(self.bin)
        return (struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js
                + struct.pack("<II", len(self.bin), 0x004E4942) + bytes(self.bin))


def read_glb_json(data: bytes) -> dict:
    """The JSON chunk of a GLB (for tests and map-info)."""
    magic, version, total = struct.unpack_from("<III", data, 0)
    if magic != 0x46546C67 or version != 2 or total != len(data):
        raise ValueError("not a GLB 2.0 file")
    length, kind = struct.unpack_from("<II", data, 12)
    if kind != 0x4E4F534A:
        raise ValueError("first GLB chunk is not JSON")
    return json.loads(data[20:20 + length].decode("utf-8"))
