class_name MinimapWidget
extends Control
## Round minimap: the map's own picture (maps/<map>/minimap.png, north up) centred on the player and
## zoomed in, with an arrow for the camera direction. + / - change how many cells it shows. Without
## a map picture it draws the plain radar.

const ZOOM_STEPS: Array[int] = [16, 24, 36, 52, 80, 120]  # cells from the centre to the edge
const DEFAULT_ZOOM := 2

var player_cell := Vector2i(156, 191)
var map_bounds := Vector2i(300, 300)
var camera_yaw_deg: float = 0.0
var zoom_index: int = DEFAULT_ZOOM
var _map_tex: Texture2D = null
var _map_size := Vector2i.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(124, 124)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func set_player_state(cell: Vector2i, bounds: Vector2i = Vector2i(300, 300), yaw_deg: float = 0.0) -> void:
	player_cell = cell
	map_bounds = Vector2i(maxi(bounds.x, 32), maxi(bounds.y, 32))
	camera_yaw_deg = yaw_deg
	queue_redraw()


## Shows the picture of the current map (a PNG with one pixel per cell, north at the top), or none.
func set_map_image(png_path: String) -> void:
	_map_tex = null
	_map_size = Vector2i.ZERO
	if not png_path.is_empty() and FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			_map_tex = ImageTexture.create_from_image(img)
			_map_size = img.get_size()
			map_bounds = _map_size
	queue_redraw()


func zoom_in() -> void:
	zoom_index = maxi(zoom_index - 1, 0)
	queue_redraw()


func zoom_out() -> void:
	zoom_index = mini(zoom_index + 1, ZOOM_STEPS.size() - 1)
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var r := minf(size.x, size.y) * 0.46

	draw_circle(center, r, Color(0.20, 0.15, 0.09, 0.92))
	if _map_tex != null:
		_draw_map(center, r)
		_draw_marker(center)
	else:
		draw_circle(center, r * 0.68, Color(0.36, 0.29, 0.18, 0.55))
		draw_line(center + Vector2(-r * 0.85, 0), center + Vector2(r * 0.85, 0), Color(0.75, 0.72, 0.60, 0.18), 1.0)
		draw_line(center + Vector2(0, -r * 0.85), center + Vector2(0, r * 0.85), Color(0.75, 0.72, 0.60, 0.18), 1.0)
		var nx := clampf(float(player_cell.x) / float(map_bounds.x) - 0.5, -0.45, 0.45)
		var ny := clampf(0.5 - float(player_cell.y) / float(map_bounds.y), -0.45, 0.45)
		_draw_marker(center + Vector2(nx, ny) * (r * 1.65))

	draw_arc(center, r + 2.0, 0.0, TAU, 48, Color(0.08, 0.05, 0.03, 1.0), 3.0, true)
	draw_arc(center, r, 0.0, TAU, 48, Color(0.76, 0.62, 0.31, 0.95), 3.0, true)


## The map picture inside the circle: a textured polygon whose UVs are the cells around the player.
func _draw_map(center: Vector2, r: float) -> void:
	var cells := float(ZOOM_STEPS[zoom_index])
	var w := float(_map_size.x)
	var h := float(_map_size.y)
	# Pixel (x, h-1-y) is cell (x, y); +0.5 puts the player in the middle of his cell.
	var cu := (float(player_cell.x) + 0.5) / w
	var cv := (h - float(player_cell.y) - 0.5) / h
	var pts := PackedVector2Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	for i in range(48):
		var a := TAU * float(i) / 48.0
		var d := Vector2(cos(a), sin(a))
		pts.append(center + d * r)
		uvs.append(Vector2(cu + d.x * cells / w, cv + d.y * cells / h))
		cols.append(Color(1, 1, 1, 0.95))
	draw_polygon(pts, cols, uvs, _map_tex)


func _draw_marker(dot: Vector2) -> void:
	var rad := deg_to_rad(camera_yaw_deg) - PI * 0.5
	var fwd := Vector2(cos(rad), sin(rad)) * 9.0
	var side := Vector2(-fwd.y, fwd.x) * 0.55
	var tri := PackedVector2Array([dot + fwd, dot - fwd * 0.4 + side, dot - fwd * 0.4 - side])
	draw_colored_polygon(tri, Color(0.97, 0.86, 0.44, 0.96))
	draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), Color(0.1, 0.05, 0.02, 0.9), 1.5, true)
