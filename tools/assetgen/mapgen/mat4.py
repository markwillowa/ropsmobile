"""Tiny 4x4 matrix helpers, row-major M[r][c] acting on column vectors (v' = M v).

They mirror the gl-matrix calls roBrowserLegacy uses: translate/rotate/scale post-multiply
(m = m * T), as gl-matrix does.
"""

from __future__ import annotations

import math
from typing import List

Mat = List[List[float]]


def identity() -> Mat:
    return [[1.0 if r == c else 0.0 for c in range(4)] for r in range(4)]


def mul(a: Mat, b: Mat) -> Mat:
    return [[sum(a[r][k] * b[k][c] for k in range(4)) for c in range(4)] for r in range(4)]


def translation(v) -> Mat:
    m = identity()
    m[0][3], m[1][3], m[2][3] = v[0], v[1], v[2]
    return m


def scaling(v) -> Mat:
    m = identity()
    m[0][0], m[1][1], m[2][2] = v[0], v[1], v[2]
    return m


def axis_angle(angle: float, axis) -> Mat:
    """gl-matrix mat4.rotate: identity when the axis has no length."""
    x, y, z = axis
    n = math.sqrt(x * x + y * y + z * z)
    if n < 1e-6:
        return identity()
    x, y, z = x / n, y / n, z / n
    s, c = math.sin(angle), math.cos(angle)
    t = 1.0 - c
    return [[x * x * t + c, x * y * t - z * s, x * z * t + y * s, 0.0],
            [y * x * t + z * s, y * y * t + c, y * z * t - x * s, 0.0],
            [z * x * t - y * s, z * y * t + x * s, z * z * t + c, 0.0],
            [0.0, 0.0, 0.0, 1.0]]


def rot_x(deg: float) -> Mat:
    return axis_angle(math.radians(deg), (1.0, 0.0, 0.0))


def rot_y(deg: float) -> Mat:
    return axis_angle(math.radians(deg), (0.0, 1.0, 0.0))


def rot_z(deg: float) -> Mat:
    return axis_angle(math.radians(deg), (0.0, 0.0, 1.0))


def quaternion(q) -> Mat:
    """roBrowser's mat4.rotateQuat: q = (x, y, z, w), normalised first."""
    a, b, c, d = q
    n = math.sqrt(a * a + b * b + c * c + d * d) or 1.0
    a, b, c, d = a / n, b / n, c / n, d / n
    return [[1 - 2 * (b * b + c * c), 2 * (a * b - c * d), 2 * (a * c + b * d), 0.0],
            [2 * (a * b + c * d), 1 - 2 * (a * a + c * c), 2 * (b * c - a * d), 0.0],
            [2 * (a * c - b * d), 2 * (b * c + a * d), 1 - 2 * (a * a + b * b), 0.0],
            [0.0, 0.0, 0.0, 1.0]]


def from_mat3_colmajor(m3) -> Mat:
    """gl-matrix mat3.toMat4 of a column-major 3x3 (as stored in RSM nodes)."""
    m = identity()
    for r in range(3):
        for c in range(3):
            m[r][c] = m3[c * 3 + r]
    return m


def apply(m: Mat, v) -> List[float]:
    x, y, z = v
    return [m[r][0] * x + m[r][1] * y + m[r][2] * z + m[r][3] for r in range(3)]
