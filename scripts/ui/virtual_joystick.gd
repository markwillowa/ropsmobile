class_name VirtualJoystick
extends Control
## Multi-touch-safe virtual thumbstick for mobile movement.
## Consumes touch/drag events within its bounds so it never triggers tap-to-move.

signal direction_changed(dir: Vector2)
signal stick_released()

@export var deadzone: float = 0.16
@export var knob_radius_ratio: float = 0.28

var output_vector := Vector2.ZERO
var _active_touch_idx: int = -1
var _mouse_dragging: bool = false
var _knob_offset := Vector2.ZERO


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(148, 148)


func _gui_input(event: InputEvent) -> void:
	var center := size * 0.5
	var max_dist := maxf(minf(size.x, size.y) * 0.42, 16.0)

	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed and _active_touch_idx == -1:
			if t.position.distance_to(center) <= maxf(size.x, size.y) * 0.55:
				_active_touch_idx = t.index
				_update_stick(t.position - center, max_dist)
				accept_event()
		elif not t.pressed and t.index == _active_touch_idx:
			_reset_stick()
			accept_event()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _active_touch_idx:
			_update_stick(d.position - center, max_dist)
			accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.position.distance_to(center) <= maxf(size.x, size.y) * 0.55:
				_mouse_dragging = true
				_update_stick(mb.position - center, max_dist)
				accept_event()
			elif not mb.pressed and _mouse_dragging:
				_reset_stick()
				accept_event()
	elif event is InputEventMouseMotion and _mouse_dragging:
		_update_stick((event as InputEventMouseMotion).position - center, max_dist)
		accept_event()


func _update_stick(delta_vec: Vector2, max_dist: float) -> void:
	var len_v := delta_vec.length()
	var clamped := delta_vec.normalized() * minf(len_v, max_dist) if len_v > 0.001 else Vector2.ZERO
	_knob_offset = clamped
	var norm := clamped / max_dist
	if norm.length() < deadzone:
		output_vector = Vector2.ZERO
	else:
		output_vector = norm
	direction_changed.emit(output_vector)
	queue_redraw()


func _reset_stick() -> void:
	_active_touch_idx = -1
	_mouse_dragging = false
	_knob_offset = Vector2.ZERO
	output_vector = Vector2.ZERO
	stick_released.emit()
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var base_r := minf(size.x, size.y) * 0.45
	var knob_r := base_r * knob_radius_ratio * 1.45

	# Outer translucent disc & brass border
	draw_circle(center, base_r, Color(0.09, 0.06, 0.04, 0.58))
	draw_arc(center, base_r, 0.0, TAU, 48, Color(0.76, 0.62, 0.31, 0.85), 2.5, true)
	draw_arc(center, base_r * 0.62, 0.0, TAU, 36, Color(0.85, 0.82, 0.72, 0.20), 1.0, true)

	# Cardinal chevron ticks
	var tick_col := Color(0.88, 0.82, 0.65, 0.55)
	for angle in [0.0, PI * 0.5, PI, PI * 1.5]:
		var dir := Vector2(cos(angle), sin(angle))
		var p1 := center + dir * (base_r * 0.78)
		var p2 := center + dir * (base_r * 0.90)
		draw_line(p1, p2, tick_col, 2.0, true)

	# Thumb knob
	var knob_pos := center + _knob_offset
	var active := _active_touch_idx != -1 or _mouse_dragging
	var knob_fill := Color(0.64, 0.17, 0.13, 0.94) if active else Color(0.45, 0.11, 0.09, 0.90)
	draw_circle(knob_pos, knob_r, knob_fill)
	draw_arc(knob_pos, knob_r, 0.0, TAU, 32, Color(0.94, 0.82, 0.49, 0.95), 2.5, true)
	draw_circle(knob_pos, knob_r * 0.35, Color(0.95, 0.92, 0.82, 0.32))
