"""RO .act reader: actions -> frames -> layers, anchors and per-action delays.

Layout, as roBrowserLegacy's src/Loaders/Action.js reads it (all little-endian):
  "AC", u8 minor, u8 major            version = major + minor / 10
  u16 action_count, 10 reserved bytes
  per action: u32 frame_count, then per frame:
      32 unknown bytes, u32 layer_count, layers:
          i32 x, i32 y, i32 sprite index, i32 mirror
          version >= 2.0: u8 r, g, b, a; f32 scale_x; f32 scale_y (version > 2.3, else = scale_x);
                          i32 angle (degrees); i32 spr_type (1 = RGBA frame)
          version >= 2.5: i32 width, i32 height
      version >= 2.0: i32 sound index
      version >= 2.3: i32 anchor_count, anchors of (4 unknown, i32 x, i32 y, 4 unknown)
  version >= 2.1: i32 sound_count, 40-byte names
  version >= 2.2: f32 delay per action, x 25 = milliseconds (default 150)

Actions come in groups of 8 directions: action index = group * 8 + direction,
direction 0 = facing the viewer (south), 2 = west/left, 4 = north/back, 6 = east/right.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass, field
from typing import List, Tuple

DEFAULT_DELAY_MS = 150.0


class ActError(Exception):
    pass


@dataclass
class Layer:
    x: int
    y: int
    index: int
    mirror: bool
    color: Tuple[int, int, int, int] = (255, 255, 255, 255)
    scale_x: float = 1.0
    scale_y: float = 1.0
    angle: int = 0
    spr_type: int = 0


@dataclass
class ActFrame:
    layers: List[Layer]
    sound: int = -1
    anchors: List[Tuple[int, int]] = field(default_factory=list)


@dataclass
class Action:
    frames: List[ActFrame]
    delay_ms: float = DEFAULT_DELAY_MS


@dataclass
class Act:
    version: float
    actions: List[Action]
    sounds: List[str]


class _Reader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0

    def take(self, fmt: str):
        try:
            vals = struct.unpack_from("<" + fmt, self.data, self.pos)
        except struct.error as exc:
            raise ActError(f"truncated ACT at byte {self.pos}: {exc}") from exc
        self.pos += struct.calcsize("<" + fmt)
        return vals

    def skip(self, n: int) -> None:
        if self.pos + n > len(self.data):
            raise ActError(f"truncated ACT at byte {self.pos}")
        self.pos += n


def parse_act(data: bytes) -> Act:
    if len(data) < 16 or data[:2] != b"AC":
        raise ActError("not an ACT file (missing 'AC')")
    version = data[3] + data[2] / 10.0
    r = _Reader(data)
    r.pos = 4
    (action_count,) = r.take("H")
    r.skip(10)

    actions: List[Action] = []
    for _ in range(action_count):
        (frame_count,) = r.take("I")
        frames: List[ActFrame] = []
        for _ in range(frame_count):
            r.skip(32)
            (layer_count,) = r.take("I")
            layers: List[Layer] = []
            for _ in range(layer_count):
                x, y, index, mirror = r.take("iiii")
                layer = Layer(x, y, index, mirror != 0)
                if version >= 2.0:
                    layer.color = r.take("BBBB")
                    (layer.scale_x,) = r.take("f")
                    layer.scale_y = r.take("f")[0] if version > 2.3 else layer.scale_x
                    layer.angle, layer.spr_type = r.take("ii")
                    if version >= 2.5:
                        r.skip(8)  # width, height
                layers.append(layer)
            frame = ActFrame(layers)
            if version >= 2.0:
                (frame.sound,) = r.take("i")
            if version >= 2.3:
                (anchor_count,) = r.take("i")
                for _ in range(max(anchor_count, 0)):
                    r.skip(4)
                    ax, ay = r.take("ii")
                    r.skip(4)
                    frame.anchors.append((ax, ay))
            frames.append(frame)
        actions.append(Action(frames))

    sounds: List[str] = []
    if version >= 2.1:
        (sound_count,) = r.take("i")
        for _ in range(max(sound_count, 0)):
            raw = r.data[r.pos:r.pos + 40]
            r.skip(40)
            sounds.append(raw.split(b"\x00", 1)[0].decode("cp949", errors="replace"))
    if version >= 2.2:
        for action in actions:
            (d,) = r.take("f")
            action.delay_ms = d * 25.0 if d > 0 else DEFAULT_DELAY_MS
    return Act(version, actions, sounds)
