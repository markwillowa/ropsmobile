"""Build a player sprite sheet (body + head) from RO .spr/.act pairs.

Compositing follows roBrowserLegacy's EntityRender/SpriteRenderer:
  * the body is drawn first, then the head;
  * each layer is centred on (layer.x, layer.y) relative to the character's feet,
    scaled by (scale_x, scale_y), mirrored when the layer says so (the image flips,
    the position does not), rotated by layer.angle degrees, and multiplied by layer.color;
  * the head is moved by body.anchors[0] - head.anchors[0] when both frames have anchors;
  * action index = group * 8 + direction;
  * for idle and sit the body frame is the head direction (0 = looking ahead) and the head
    uses the first of its three thirds; for other actions body frame i is drawn with head
    frame i mod the head's frame count.

The sheet is a grid of equal cells. Every cell has the character's feet at the same pixel
(origin), so the app only swaps regions. Identical frames share one cell.
"""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass
from typing import Dict, List, Optional, Tuple

from act import Act, ActFrame
from spr import Frame, Sprite

# Player action groups (x8 directions), as rAthena / roBrowser number them.
GROUP_NAMES = ["idle", "walk", "sit", "pickup", "ready", "attack", "hurt", "freeze",
               "dead", "freeze2", "attack2", "attack3", "cast"]
HEAD_DIRECTION_GROUPS = {0, 2}  # idle and sit pick frames by head direction, not time
# Monster action groups (x8 directions). Monsters have no head and animate idle over time.
MOB_GROUP_NAMES = ["idle", "walk", "attack", "hurt", "dead"]

PIXELS_PER_CELL = 35  # roBrowser: 35 sprite pixels = one map cell (2D path, 175 / 5 in 3D)
MAX_SHEET_WIDTH = 2048


@dataclass
class Part:
    spr: Sprite
    act: Act
    is_main: bool  # body (writes the anchor); head and hats read it


@dataclass
class DrawOp:
    frame: Frame
    cx: float
    cy: float
    sx: float
    sy: float
    angle: float
    color: Tuple[int, int, int, int]


def _ops_for(parts: List[Tuple[Part, ActFrame]]) -> List[DrawOp]:
    ops: List[DrawOp] = []
    ref = (0, 0)
    for part, aframe in parts:
        if part.is_main:
            off = (0, 0)
            if aframe.anchors:
                ref = aframe.anchors[0]
        else:
            off = (ref[0] - aframe.anchors[0][0], ref[1] - aframe.anchors[0][1]) if aframe.anchors else (0, 0)
        for layer in aframe.layers:
            if layer.index < 0:
                continue
            frame = part.spr.frame(layer.index, layer.spr_type)
            if frame is None or frame.width == 0 or frame.height == 0:
                continue
            ops.append(DrawOp(frame, layer.x + off[0], layer.y + off[1],
                              -layer.scale_x if layer.mirror else layer.scale_x, layer.scale_y,
                              float(layer.angle), tuple(layer.color)))
    return ops


def _op_bounds(op: DrawOp) -> Tuple[float, float, float, float]:
    w, h = op.frame.width, op.frame.height
    xs, ys = [], []
    rad = math.radians(op.angle)
    c, s = math.cos(rad), math.sin(rad)
    for lx in (-(w // 2), w - w // 2):
        for ly in (-(h // 2), h - h // 2):
            x, y = lx * op.sx, ly * op.sy
            xs.append(op.cx + x * c - y * s)
            ys.append(op.cy + x * s + y * c)
    return min(xs), min(ys), max(xs), max(ys)


def _draw(canvas: bytearray, cw: int, ch: int, ox: int, oy: int, op: DrawOp) -> None:
    w, h, src = op.frame.width, op.frame.height, op.frame.rgba
    x0, y0, x1, y1 = _op_bounds(op)
    px0, py0 = max(int(math.floor(x0)) + ox, 0), max(int(math.floor(y0)) + oy, 0)
    px1, py1 = min(int(math.ceil(x1)) + ox, cw), min(int(math.ceil(y1)) + oy, ch)
    rad = math.radians(op.angle)
    c, s = math.cos(rad), math.sin(rad)
    hw, hh = w // 2, h // 2
    cr, cg, cb, ca = op.color
    tint = (cr, cg, cb, ca) != (255, 255, 255, 255)
    for py in range(py0, py1):
        dy = py - oy + 0.5 - op.cy
        for px in range(px0, px1):
            dx = px - ox + 0.5 - op.cx
            rx, ry = (dx * c + dy * s, -dx * s + dy * c) if op.angle else (dx, dy)
            u = int(math.floor(rx / op.sx + hw))
            v = int(math.floor(ry / op.sy + hh))
            if u < 0 or v < 0 or u >= w or v >= h:
                continue
            si = (v * w + u) * 4
            sa = src[si + 3]
            if sa == 0:
                continue
            sr, sg, sb = src[si], src[si + 1], src[si + 2]
            if tint:
                sr, sg, sb, sa = sr * cr // 255, sg * cg // 255, sb * cb // 255, sa * ca // 255
                if sa == 0:
                    continue
            di = (py * cw + px) * 4
            da = canvas[di + 3]
            if sa == 255 or da == 0:
                canvas[di:di + 4] = bytes((sr, sg, sb, sa))
                continue
            a = sa / 255.0
            inv = da / 255.0 * (1.0 - a)
            out_a = a + inv
            canvas[di] = int((sr * a + canvas[di] * inv) / out_a + 0.5)
            canvas[di + 1] = int((sg * a + canvas[di + 1] * inv) / out_a + 0.5)
            canvas[di + 2] = int((sb * a + canvas[di + 2] * inv) / out_a + 0.5)
            canvas[di + 3] = int(out_a * 255 + 0.5)


def _frame_parts(body: Part, head: Optional[Part], group: int, direction: int,
                 head_dir_groups=frozenset()) -> List[List[Tuple[Part, ActFrame]]]:
    """Per output frame, the (part, act frame) list to draw, body first."""
    out: List[List[Tuple[Part, ActFrame]]] = []
    b_actions = body.act.actions
    if not b_actions:
        return out
    b_frames = b_actions[(group * 8 + direction) % len(b_actions)].frames
    if not b_frames:
        return out
    h_frames: List[ActFrame] = []
    if head is not None and head.act.actions:
        h_frames = head.act.actions[(group * 8 + direction) % len(head.act.actions)].frames
    if group in head_dir_groups:
        drawn = [(body, b_frames[0])]
        if h_frames:
            drawn.append((head, h_frames[0]))
        return [drawn]
    for i, bf in enumerate(b_frames):
        drawn = [(body, bf)]
        if h_frames:
            drawn.append((head, h_frames[i % len(h_frames)]))
        out.append(drawn)
    return out


def build_sheet(body: Part, head: Optional[Part], groups: Optional[List[int]] = None,
                group_names: Optional[List[str]] = None, head_dir_groups=None):
    """Returns (width, height, rgba bytes, metadata dict).

    Defaults are for players (13 groups, idle/sit by head direction). For a monster pass
    head=None, group_names=MOB_GROUP_NAMES and head_dir_groups=frozenset().
    """
    if group_names is None:
        group_names = GROUP_NAMES
    if head_dir_groups is None:
        head_dir_groups = HEAD_DIRECTION_GROUPS
    if groups is None:
        groups = list(range(min(len(group_names), (len(body.act.actions) + 7) // 8)))

    plan: Dict[int, Tuple[float, List[List[List[DrawOp]]]]] = {}
    minx = miny = math.inf
    maxx = maxy = -math.inf
    for g in groups:
        if (g * 8) >= len(body.act.actions):
            continue
        delay = body.act.actions[g * 8].delay_ms
        dirs = []
        for d in range(8):
            frames_ops = [_ops_for(parts) for parts in _frame_parts(body, head, g, d, head_dir_groups)]
            for ops in frames_ops:
                for op in ops:
                    x0, y0, x1, y1 = _op_bounds(op)
                    minx, miny, maxx, maxy = min(minx, x0), min(miny, y0), max(maxx, x1), max(maxy, y1)
            dirs.append(frames_ops)
        plan[g] = (delay, dirs)
    if minx is math.inf:
        raise ValueError("the body sprite has no drawable frames")

    pad = 1
    ox = int(math.ceil(-minx)) + pad
    oy = int(math.ceil(-miny)) + pad
    cw = ox + int(math.ceil(maxx)) + pad
    ch = oy + int(math.ceil(maxy)) + pad
    # centre the feet horizontally so the app can mirror or centre the cell
    half = max(ox, cw - ox)
    ox, cw = half, 2 * half

    cells: List[bytes] = []
    seen: Dict[str, int] = {}
    actions_meta: Dict[str, dict] = {}
    for g, (delay, dirs) in plan.items():
        dir_ids = []
        for frames_ops in dirs:
            ids = []
            for ops in frames_ops:
                canvas = bytearray(cw * ch * 4)
                for op in ops:
                    _draw(canvas, cw, ch, ox, oy, op)
                key = hashlib.sha1(canvas).hexdigest()
                if key not in seen:
                    seen[key] = len(cells)
                    cells.append(bytes(canvas))
                ids.append(seen[key])
            dir_ids.append(ids)
        actions_meta[group_names[g] if g < len(group_names) else f"group{g}"] = {
            "group": g, "delay_ms": round(delay, 2), "dirs": dir_ids}

    columns = max(1, min(len(cells), MAX_SHEET_WIDTH // cw))
    rows = (len(cells) + columns - 1) // columns
    sw, sh = columns * cw, rows * ch
    sheet = bytearray(sw * sh * 4)
    for i, cell in enumerate(cells):
        cx, cy = (i % columns) * cw, (i // columns) * ch
        for y in range(ch):
            d = ((cy + y) * sw + cx) * 4
            sheet[d:d + cw * 4] = cell[y * cw * 4:(y + 1) * cw * 4]

    meta = {
        "format": "rops-sprite-1",
        "cell": [cw, ch],
        "origin": [ox, oy],
        "columns": columns,
        "frame_count": len(cells),
        "pixels_per_cell": PIXELS_PER_CELL,
        "actions": actions_meta,
    }
    return sw, sh, bytes(sheet), meta
