class_name MapData
extends RefCounted
## A map's cells from walk.bin (tools/assetgen/mapgen/builder.py): GAT cell type and the four
## corner heights, already in Godot units (+Y up). Used for walkability, the height characters
## stand at, tap picking on the terrain, and the client-side path a walk is drawn along.
## The server stays authoritative: this only decides what the player sees and asks for.
##
## Corner order (as in the GAT): 0 = (x, y), 1 = (x+1, y), 2 = (x, y+1), 3 = (x+1, y+1), with y
## growing north. Heights between corners are interpolated exactly as the terrain mesh is.

const COORD_VERSION := 1      # must match tools/assetgen/mapgen/coords.py
const WALK_VERSION := 1
const WALKABLE := [0, 2, 3, 4, 6]  # rAthena map_gat2cell
const WATER := 3
const DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]

## The map the world currently shows (null on the placeholder ground).
static var current: MapData = null

var map_name := ""
var width := 0
var height := 0
var cell_size := 1.0
var types := PackedByteArray()
var heights := PackedFloat32Array() # 4 per cell


## Reads walk.bin. Returns null (and sets error) when the file is missing or not this version.
static func load_file(path: String, name: String = "") -> MapData:
	var bytes := FileAccess.get_file_as_bytes(path)
	return from_bytes(bytes, name)


static func from_bytes(bytes: PackedByteArray, name: String = "") -> MapData:
	if bytes.size() < 20 or bytes.slice(0, 4).get_string_from_ascii() != "RWLK":
		push_warning("MapData: %s walk.bin is missing or not a walk file" % name)
		return null
	var version := bytes.decode_u16(4)
	var coord_version := bytes.decode_u16(6)
	if version != WALK_VERSION or coord_version != COORD_VERSION:
		push_warning("MapData: %s walk.bin version %d / coordinates %d, this app reads %d / %d"
			% [name, version, coord_version, WALK_VERSION, COORD_VERSION])
		return null
	var w := bytes.decode_u32(8)
	var h := bytes.decode_u32(12)
	if w == 0 or h == 0 or w > 2048 or h > 2048 or bytes.size() != 20 + w * h * 17:
		push_warning("MapData: %s walk.bin size does not match %dx%d" % [name, w, h])
		return null
	var md := MapData.new()
	md.map_name = name
	md.width = w
	md.height = h
	md.cell_size = bytes.decode_float(16)
	md.types.resize(w * h)
	md.heights.resize(w * h * 4)
	var o := 20
	for i in range(w * h):
		md.types[i] = bytes[o]
		md.heights[i * 4] = bytes.decode_float(o + 1)
		md.heights[i * 4 + 1] = bytes.decode_float(o + 5)
		md.heights[i * 4 + 2] = bytes.decode_float(o + 9)
		md.heights[i * 4 + 3] = bytes.decode_float(o + 13)
		o += 17
	return md


func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


func cell_type(cell: Vector2i) -> int:
	return types[cell.x + cell.y * width] if in_bounds(cell) else 1


func walkable(cell: Vector2i) -> bool:
	return in_bounds(cell) and WALKABLE.has(types[cell.x + cell.y * width])


## Height at a point inside a cell: fx, fy in 0..1 from the cell's (x, y) corner.
func height_in_cell(cell: Vector2i, fx: float, fy: float) -> float:
	if not in_bounds(cell):
		return 0.0
	var i := (cell.x + cell.y * width) * 4
	var x1 := heights[i] + (heights[i + 1] - heights[i]) * fx
	var x2 := heights[i + 2] + (heights[i + 3] - heights[i + 2]) * fx
	return x1 + (x2 - x1) * fy


func height_at_cell(cell: Vector2i) -> float:
	return height_in_cell(cell, 0.5, 0.5)


## Terrain height under a Godot world position (GridCoords: x east, -z north).
func height_at_world(x: float, z: float) -> float:
	var gx := x / cell_size
	var gy := -z / cell_size
	var cell := Vector2i(int(floor(gx)), int(floor(gy)))
	return height_in_cell(cell, gx - cell.x, gy - cell.y)


## The cell centre on the terrain.
func cell_to_world(cell: Vector2i) -> Vector3:
	return GridCoords.grid_to_world(cell.x, cell.y, height_at_cell(cell))


## Where a camera ray first meets the terrain (marching, then refining), or null.
func raycast(origin: Vector3, dir: Vector3, max_dist: float = 400.0):
	var step := 0.25 * cell_size
	var prev := origin
	var t := 0.0
	while t < max_dist:
		t += step
		var p := origin + dir * t
		if p.y <= height_at_world(p.x, p.z):
			var lo := prev
			var hi := p
			for _i in range(12):
				var mid := (lo + hi) * 0.5
				if mid.y <= height_at_world(mid.x, mid.z):
					hi = mid
				else:
					lo = mid
			return hi
		prev = p
	return null


## The nearest walkable cell to cell within radius (cell itself first), or (-1, -1).
func nearest_walkable(cell: Vector2i, radius: int = 4) -> Vector2i:
	if walkable(cell):
		return cell
	for r in range(1, radius + 1):
		var best := Vector2i(-1, -1)
		var best_d := INF
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var c := cell + Vector2i(dx, dy)
				var d := float(dx * dx + dy * dy)
				if d < best_d and walkable(c):
					best = c
					best_d = d
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)


## Cells from src to dst (both included) as rAthena walks them: 8 directions, a diagonal only when
## both side cells are walkable, cost 10 straight / 14 diagonal. Empty when there is no path within
## max_nodes expanded cells.
func find_path(src: Vector2i, dst: Vector2i, max_nodes: int = 4000) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if src == dst:
		out.append(src)
		return out
	if not walkable(dst) or not in_bounds(src):
		return out
	var open: Array = [] # binary heap of [f, g, index]
	var came := {}
	var g_cost := {}
	var start := src.x + src.y * width
	var goal := dst.x + dst.y * width
	g_cost[start] = 0
	_heap_push(open, [_h(src, dst), 0, start])
	var expanded := 0
	while not open.is_empty() and expanded < max_nodes:
		var cur: Array = _heap_pop(open)
		var idx: int = cur[2]
		if idx == goal:
			var node := goal
			while node != start:
				@warning_ignore("integer_division")
				out.push_front(Vector2i(node % width, node / width))
				node = came[node]
			out.push_front(src)
			return out
		if cur[1] > g_cost.get(idx, 1 << 30):
			continue
		expanded += 1
		@warning_ignore("integer_division")
		var c := Vector2i(idx % width, idx / width)
		for d in DIRS:
			var n: Vector2i = c + d
			if not walkable(n):
				continue
			if d.x != 0 and d.y != 0 and (not walkable(Vector2i(c.x + d.x, c.y)) or not walkable(Vector2i(c.x, c.y + d.y))):
				continue
			var ng: int = cur[1] + (14 if d.x != 0 and d.y != 0 else 10)
			var ni := n.x + n.y * width
			if ng < g_cost.get(ni, 1 << 30):
				g_cost[ni] = ng
				came[ni] = idx
				_heap_push(open, [ng + _h(n, dst), ng, ni])
	return out


static func _h(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	var dy := absi(a.y - b.y)
	return 10 * maxi(dx, dy) + 4 * mini(dx, dy)


static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		@warning_ignore("integer_division")
		var p := (i - 1) / 2
		if heap[p][0] <= item[0]:
			break
		heap[i] = heap[p]
		i = p
	heap[i] = item


static func _heap_pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last: Array = heap.pop_back()
	if heap.is_empty():
		return top
	var i := 0
	var n := heap.size()
	while true:
		var l := i * 2 + 1
		if l >= n:
			break
		var r := l + 1
		var c := r if r < n and heap[r][0] < heap[l][0] else l
		if heap[c][0] >= last[0]:
			break
		heap[i] = heap[c]
		i = c
	heap[i] = last
	return top
