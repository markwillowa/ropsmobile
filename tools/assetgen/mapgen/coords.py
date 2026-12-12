"""The one place that converts RO map space to Godot space. Must match scripts/world/grid_coords.gd
and scripts/world/map_data.gd (COORD_VERSION is written into every generated map and checked there).

RO space here is roBrowserLegacy's: X = GAT cell x (a cell spans x .. x+1), Z = GAT cell y, Y =
height growing downwards, all in GAT cell units (RO units / 5). GND tile (x, y) spans GAT cells
2x .. 2x+2, so terrain and cells share one origin. RSW positions are relative to the map centre,
which is (gnd.width, gnd.height) in these units.

Godot (GridCoords): +X east, -Z north, +Y up, one GAT cell = CELL_SIZE. So
    godot = (x * CELL, -y * CELL, -z * CELL)
a 180 degree turn about X (and a scale), which keeps triangle winding. Cell (gx, gy) has its centre
at ((gx + 0.5) * CELL, h, -(gy + 0.5) * CELL), as GridCoords.grid_to_world.
"""

from __future__ import annotations

import math
from typing import List

from . import mat4

CELL_SIZE = 1.0
COORD_VERSION = 1

# diag(1, -1, -1): RO model space -> Godot model space (no scale; models keep RO units)
FLIP = [[1.0, 0.0, 0.0, 0.0], [0.0, -1.0, 0.0, 0.0], [0.0, 0.0, -1.0, 0.0], [0.0, 0.0, 0.0, 1.0]]
TO_WORLD = [[CELL_SIZE, 0.0, 0.0, 0.0], [0.0, -CELL_SIZE, 0.0, 0.0], [0.0, 0.0, -CELL_SIZE, 0.0], [0.0, 0.0, 0.0, 1.0]]


def to_godot(p) -> List[float]:
    return [p[0] * CELL_SIZE, -p[1] * CELL_SIZE, -p[2] * CELL_SIZE]


def model_to_godot(p) -> List[float]:
    """A model vertex (RO model units) into the model's Godot-space GLB."""
    return [p[0], -p[1], -p[2]]


def cell_center(gx: int, gy: int, height_up: float = 0.0) -> List[float]:
    return [(gx + 0.5) * CELL_SIZE, height_up, -(gy + 0.5) * CELL_SIZE]


def instance_matrix_ro(position, rotation, scale, gnd_width: int, gnd_height: int) -> mat4.Mat:
    """roBrowser RSM.createInstance for RSM 1.x."""
    m = mat4.translation([position[0] + gnd_width, position[1], position[2] + gnd_height])
    m = mat4.mul(m, mat4.rot_z(rotation[2]))
    m = mat4.mul(m, mat4.rot_x(rotation[0]))
    m = mat4.mul(m, mat4.rot_y(rotation[1]))
    return mat4.mul(m, mat4.scaling(scale))


def instance_xform_godot(position, rotation, scale, gnd_width: int, gnd_height: int) -> List[float]:
    """The instance transform in Godot space, for a model GLB already in Godot model space:
    TO_WORLD * instance_ro * FLIP. Returned as Godot's Transform3D order: basis columns x, y, z,
    then origin (12 floats)."""
    m = mat4.mul(mat4.mul(TO_WORLD, instance_matrix_ro(position, rotation, scale, gnd_width, gnd_height)), FLIP)
    return [m[0][0], m[1][0], m[2][0], m[0][1], m[1][1], m[2][1], m[0][2], m[1][2], m[2][2],
            m[0][3], m[1][3], m[2][3]]


def light_direction(longitude: float, latitude: float) -> List[float]:
    """roBrowser MapRenderer: -(Ry(longitude) * Rx(latitude) * (0, 1, 0)), then into Godot space."""
    m = mat4.mul(mat4.rot_y(longitude), mat4.rot_x(latitude))
    d = mat4.apply(m, [0.0, 1.0, 0.0])
    d = [-d[0], -d[1], -d[2]]
    g = [d[0], -d[1], -d[2]]
    n = math.sqrt(sum(c * c for c in g)) or 1.0
    return [c / n for c in g]
