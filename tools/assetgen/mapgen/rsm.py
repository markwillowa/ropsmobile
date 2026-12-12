"""RSM 1.x map models: parse, then bake every node into model space.

Layout per roBrowserLegacy Loaders/Model.js (RSM.load / RSM.Node, versions below 2.2):
"GRSM", i8 major, i8 minor, i32 anim_length, i32 shade_type, (1.4+) u8 alpha, 16 reserved bytes,
i32 texture count + 40-byte names, 40-byte main node name, i32 node count, nodes, (below 1.6)
position keyframes, then optional volume boxes. A node: 40-byte name and parent, i32 texture count
+ i32 indices, 3x3 matrix (column-major), offset, position, rotation angle + axis, scale, vertices,
texture vertices ((1.2+) u32 colour + u, v), faces (3 u16 vertex, 3 u16 texture vertex, u16 texture,
u16 padding, i32 two-sided, (1.2+) i32 smoothing group), (1.6+) scale keyframes, rotation keyframes.

Supported: 1.1 to 1.6. RSM2 (2.x, newer kRO maps) is rejected with UnsupportedVersion. Animated
nodes are baked at their first rotation keyframe, as roBrowser draws a still model.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Dict, List, Optional

from . import mat4
from .binreader import FormatError, Reader, UnsupportedVersion


@dataclass
class Face:
    v: List[int]
    t: List[int]
    texid: int
    two_side: int


@dataclass
class Node:
    name: str
    parent: str
    textures: List[int]
    mat3: List[float]
    offset: List[float]
    pos: List[float]
    rotangle: float
    rotaxis: List[float]
    scale: List[float]
    vertices: List[List[float]]
    tverts: List[tuple]   # (r, g, b, a, u, v)
    faces: List[Face]
    rot_keys: List[List[float]]
    matrix: mat4.Mat = field(default_factory=mat4.identity)


@dataclass
class Rsm:
    version: float
    shade_type: int
    alpha: float
    textures: List[str]
    nodes: List[Node]
    main: Node


def _parse_node(r: Reader, version: float) -> Node:
    name, parent = r.name(40), r.name(40)
    textures = [r.i32() for _ in range(r.count(4))]
    m3 = r.floats(9)
    offset = r.floats(3)
    pos = r.floats(3)
    rotangle = r.f32()
    rotaxis = r.floats(3)
    scale = r.floats(3)
    vertices = [r.floats(3) for _ in range(r.count(12))]
    tverts = []
    for _ in range(r.count(8)):
        if version >= 1.2:
            col = (r.u8() / 255.0, r.u8() / 255.0, r.u8() / 255.0, r.u8() / 255.0)
        else:
            col = (1.0, 1.0, 1.0, 1.0)
        u, v = r.f32(), r.f32()
        tverts.append(col + (u, v))
    faces = []
    for _ in range(r.count(20)):
        vi = [r.u16(), r.u16(), r.u16()]
        ti = [r.u16(), r.u16(), r.u16()]
        texid = r.u16()
        r.u16()
        two_side = r.i32()
        if version >= 1.2:
            r.i32()  # smoothing group (smooth shading is not reproduced)
        if max(vi) >= len(vertices) or max(ti) >= len(tverts) or texid >= len(textures):
            raise FormatError(f"RSM node {name!r}: a face refers to a vertex, texture vertex or texture that does not exist")
        faces.append(Face(vi, ti, texid, two_side))
    if version >= 1.6:
        for _ in range(r.count(20)):
            r.skip(20)
    rot_keys = []
    for _ in range(r.count(20)):
        r.i32()
        rot_keys.append(r.floats(4))
    return Node(name, parent, textures, m3, offset, pos, rotangle, rotaxis, scale, vertices, tverts, faces, rot_keys)


def parse_rsm(data: bytes) -> Rsm:
    r = Reader(data, "RSM")
    magic = r.bytes(4)
    if magic not in (b"GRSM", b"GRSX"):
        raise FormatError("not an RSM file (missing 'GRSM')")
    major, minor = r.i8(), r.i8()
    version = major + minor / 10.0
    if major == 2:
        raise UnsupportedVersion(f"RSM2 (version {major}.{minor}) is not supported yet")
    if major != 1 or not (1 <= minor <= 6):
        raise UnsupportedVersion(f"RSM version {major}.{minor} is not supported (1.1 to 1.6)")
    r.i32()  # animation length
    shade_type = r.i32()
    alpha = r.u8() / 255.0 if version >= 1.4 else 1.0
    r.skip(16)
    textures = [r.name(40) for _ in range(r.count(40, limit=4096))]
    main_name = r.name(40)
    node_count = r.count(1, limit=4096)
    if node_count == 0:
        raise FormatError("RSM has no nodes")
    nodes = [_parse_node(r, version) for _ in range(node_count)]
    for n in nodes:
        for t in n.textures:
            if not (0 <= t < len(textures)):
                raise FormatError(f"RSM node {n.name!r} uses texture {t}, but the model has {len(textures)}")
    main = next((n for n in nodes if n.name == main_name), nodes[0])
    return Rsm(version, shade_type, alpha, textures, nodes, main)


def _node_local(node: Node, only: bool) -> mat4.Mat:
    """node.matrix * T(offset) (unless the model has a single node) * mat3."""
    m = node.matrix
    if not only:
        m = mat4.mul(m, mat4.translation(node.offset))
    return mat4.mul(m, mat4.from_mat3_colmajor(node.mat3))


def _assign_matrices(model: Rsm) -> None:
    """RSM.calcBoundingBox: each node's matrix = parent's * T(pos) * rotation * S(scale)."""
    def visit(node: Node, parent: mat4.Mat, depth: int) -> None:
        if depth > 64:
            raise FormatError("RSM node hierarchy is too deep (a cycle?)")
        m = mat4.mul(parent, mat4.translation(node.pos))
        if node.rot_keys:
            m = mat4.mul(m, mat4.quaternion(node.rot_keys[0]))
        else:
            m = mat4.mul(m, mat4.axis_angle(node.rotangle, node.rotaxis))
        node.matrix = mat4.mul(m, mat4.scaling(node.scale))
        for child in model.nodes:
            if child.parent == node.name and child.name != child.parent and child is not node:
                visit(child, node.matrix, depth + 1)
    visit(model.main, mat4.identity(), 0)


def bake(model: Rsm) -> Dict[int, dict]:
    """Every face in model space, grouped by texture index:
    {tex: {"positions": [...], "uvs": [...], "colors": [...], "two_side": bool}}.

    Model space is roBrowser's: the model is centred on X/Z and its bottom (largest Y, as Y grows
    downwards) is at 0, so it stands on its placement point: T(-centre.x, -max.y, -centre.z) * node local."""
    _assign_matrices(model)
    only = len(model.nodes) == 1
    locals_ = {id(n): _node_local(n, only) for n in model.nodes}
    lo = [float("inf")] * 3
    hi = [float("-inf")] * 3
    for n in model.nodes:
        for v in n.vertices:
            p = mat4.apply(locals_[id(n)], v)
            for i in range(3):
                lo[i] = min(lo[i], p[i])
                hi[i] = max(hi[i], p[i])
    if lo[0] == float("inf"):
        lo = hi = [0.0, 0.0, 0.0]
    center = [(lo[i] + hi[i]) / 2.0 for i in range(3)]
    shift = mat4.translation([-center[0], -hi[1], -center[2]])
    groups: Dict[int, dict] = {}
    for n in model.nodes:
        m = mat4.mul(shift, locals_[id(n)])
        verts = [mat4.apply(m, v) for v in n.vertices]
        for f in n.faces:
            tex = n.textures[f.texid]
            g = groups.setdefault(tex, {"positions": [], "uvs": [], "colors": [], "two_side": False})
            g["two_side"] = g["two_side"] or bool(f.two_side)
            for k in range(3):
                g["positions"].append(verts[f.v[k]])
                tv = n.tverts[f.t[k]]
                g["uvs"].append((tv[4], tv[5]))
                g["colors"].append((1.0, 1.0, 1.0, model.alpha))
    return groups
