class_name MinimapWidget
extends Control
## Circular radar minimap showing player position, orientation, and grid ticks.

var player_cell := Vector2i(156, 191)
var map_bounds := Vector2i(300, 300)
var camera_yaw_deg: float = 12.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(124, 124)


func set_player_state(cell: Vector2i, bounds: Vector2i = Vector2i(300, 300), yaw_deg: float = 12.0) -> void:
	player_cell = cell
	map_bounds = Vector2i(maxi(bounds.x, 32), maxi(bounds.y, 32))
	camera_yaw_deg = yaw_deg
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var r := minf(size.x, size.y) * 0.46

	# Background & subtle terrain grid
	draw_circle(center, r, Color(0.20, 0.15, 0.09, 0.92))
	draw_circle(center, r * 0.68, Color(0.36, 0.29, 0.18, 0.55))
	draw_line(center + Vector2(-r * 0.85, 0), center + Vector2(r * 0.85, 0), Color(0.75, 0.72, 0.60, 0.18), 1.0)
	draw_line(center + Vector2(0, -r * 0.85), center + Vector2(0, r * 0.85), Color(0.75, 0.72, 0.60, 0.18), 1.0)

	# Player position mapped relative to map bounds
	var nx := clampf(float(player_cell.x) / float(map_bounds.x) - 0.5, -0.45, 0.45)
	var ny := clampf(0.5 - float(player_cell.y) / float(map_bounds.y), -0.45, 0.45)
	var dot := center + Vector2(nx, ny) * (r * 1.65)

	# Directional cone & player marker
	var rad := deg_to_rad(camera_yaw_deg) - PI * 0.5
	var fwd := Vector2(cos(rad), sin(rad)) * 9.0
	var side := Vector2(-fwd.y, fwd.x) * 0.55
	var tri := PackedVector2Array([dot + fwd, dot - fwd * 0.4 + side, dot - fwd * 0.4 - side])
	draw_colored_polygon(tri, Color(0.97, 0.86, 0.44, 0.96))

	# Outer gold ring
	draw_arc(center, r + 2.0, 0.0, TAU, 48, Color(0.08, 0.05, 0.03, 1.0), 3.0, true)
	draw_arc(center, r, 0.0, TAU, 48, Color(0.76, 0.62, 0.31, 0.95), 3.0, true)
