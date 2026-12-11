class_name GridCoords
extends RefCounted
## Shared coordinate conversion and RO bit-packed position helpers.
##
## RO server cells use integer (gx, gy) where +X is East and +Y is North.
## Godot 3D world uses +X East and -Z North so increasing gy moves North (-Z).

const CELL_SIZE: float = 1.0


static func grid_to_world(gx: int, gy: int, elevation: float = 0.0) -> Vector3:
	return Vector3((float(gx) + 0.5) * CELL_SIZE, elevation, -(float(gy) + 0.5) * CELL_SIZE)


static func world_to_grid(world_pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(world_pos.x / CELL_SIZE)), int(floor(-world_pos.z / CELL_SIZE)))


static func clamp_grid(cell: Vector2i, width: int, height: int) -> Vector2i:
	var max_x := maxi(width - 1, 0)
	var max_y := maxi(height - 1, 0)
	return Vector2i(clampi(cell.x, 0, max_x), clampi(cell.y, 0, max_y))


static func chebyshev_distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


## Encodes RO 3-byte PosDir (x: 10 bits, y: 10 bits, dir: 4 bits).
## Matches rAthena WBUFPOS / clif_set_pos.
static func encode_pos_dir(x: int, y: int, dir: int = 0) -> PackedByteArray:
	var cx := clampi(x, 0, 1023)
	var cy := clampi(y, 0, 1023)
	var cdir := dir & 0x0F
	var out := PackedByteArray()
	out.resize(3)
	out[0] = (cx >> 2) & 0xFF
	out[1] = ((cx & 0x03) << 6) | ((cy >> 4) & 0x3F)
	out[2] = ((cy & 0x0F) << 4) | cdir
	return out


## Decodes RO 3-byte PosDir into { "x": int, "y": int, "dir": int }.
static func decode_pos_dir(buf: PackedByteArray, offset: int = 0) -> Dictionary:
	if offset < 0 or offset + 3 > buf.size():
		return {"ok": false, "x": 0, "y": 0, "dir": 0}
	var b0 := buf[offset]
	var b1 := buf[offset + 1]
	var b2 := buf[offset + 2]
	var x := (b0 << 2) | (b1 >> 6)
	var y := ((b1 & 0x3F) << 4) | (b2 >> 4)
	var dir := b2 & 0x0F
	return {"ok": true, "x": x, "y": y, "dir": dir}


## Encodes RO 6-byte MoveData (x0, y0, x1, y1, sx0, sy0).
## Matches rAthena WBUFPOS2.
static func encode_move_data(x0: int, y0: int, x1: int, y1: int, sx0: int = 8, sy0: int = 8) -> PackedByteArray:
	var cx0 := clampi(x0, 0, 1023)
	var cy0 := clampi(y0, 0, 1023)
	var cx1 := clampi(x1, 0, 1023)
	var cy1 := clampi(y1, 0, 1023)
	var out := PackedByteArray()
	out.resize(6)
	out[0] = (cx0 >> 2) & 0xFF
	out[1] = ((cx0 & 0x03) << 6) | ((cy0 >> 4) & 0x3F)
	out[2] = ((cy0 & 0x0F) << 4) | ((cx1 >> 6) & 0x0F)
	out[3] = ((cx1 & 0x3F) << 2) | ((cy1 >> 8) & 0x03)
	out[4] = cy1 & 0xFF
	out[5] = ((sx0 & 0x0F) << 4) | (sy0 & 0x0F)
	return out


## Decodes RO 6-byte MoveData into { "ok": bool, "x0", "y0", "x1", "y1", "sx0", "sy0" }.
static func decode_move_data(buf: PackedByteArray, offset: int = 0) -> Dictionary:
	if offset < 0 or offset + 6 > buf.size():
		return {"ok": false}
	var b0 := buf[offset]
	var b1 := buf[offset + 1]
	var b2 := buf[offset + 2]
	var b3 := buf[offset + 3]
	var b4 := buf[offset + 4]
	var b5 := buf[offset + 5]
	return {
		"ok": true,
		"x0": (b0 << 2) | (b1 >> 6),
		"y0": ((b1 & 0x3F) << 4) | (b2 >> 4),
		"x1": ((b2 & 0x0F) << 6) | (b3 >> 2),
		"y1": ((b3 & 0x03) << 8) | b4,
		"sx0": (b5 >> 4) & 0x0F,
		"sy0": b5 & 0x0F,
	}
