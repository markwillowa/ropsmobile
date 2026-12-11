class_name CameraRig
extends Node3D
## Classic Ragnarok Online angled overhead perspective camera rig.

@export var follow_speed: float = 10.0
@export var distance: float = 17.5
@export var pitch_deg: float = 46.0
@export var yaw_deg: float = 12.0

var target_node: Node3D = null

@onready var camera: Camera3D = $Camera3D


func _ready() -> void:
	_apply_camera_offset()


func set_target(node: Node3D, snap: bool = false) -> void:
	target_node = node
	if snap and target_node != null:
		global_position = target_node.global_position
		_apply_camera_offset()


func zoom_by(delta_distance: float) -> void:
	distance = clampf(distance + delta_distance, 10.0, 26.0)
	_apply_camera_offset()


func orbit_by(delta_yaw_deg: float) -> void:
	yaw_deg = fmod(yaw_deg + delta_yaw_deg + 360.0, 360.0)
	_apply_camera_offset()


func reset_view() -> void:
	yaw_deg = 12.0
	distance = 17.5
	_apply_camera_offset()


func get_yaw_deg() -> float:
	return yaw_deg


## Maps a 2D joystick vector (x=right, y=down) into RO grid delta (dx, dy)
## aligned with the current camera yaw so "up" on the thumbstick walks into screen.
func joystick_to_grid_step(stick: Vector2, step_cells: int = 3) -> Vector2i:
	if stick.length() < 0.05:
		return Vector2i.ZERO
	var yaw := deg_to_rad(yaw_deg)
	var cam_fwd := Vector2(-sin(yaw), -cos(yaw))
	var cam_right := Vector2(cos(yaw), -sin(yaw))
	var world_dir := (cam_right * stick.x + cam_fwd * (-stick.y)).normalized()
	# RO +X is world +X, RO +Y is world -Z
	var ro_dir := Vector2(world_dir.x, -world_dir.y)
	return Vector2i(int(round(ro_dir.x * step_cells)), int(round(ro_dir.y * step_cells)))


func _process(delta: float) -> void:
	if target_node == null:
		return
	global_position = global_position.lerp(target_node.global_position, clampf(follow_speed * delta, 0.0, 1.0))


func _apply_camera_offset() -> void:
	if camera == null:
		return
	var pitch_rad := deg_to_rad(pitch_deg)
	var yaw_rad := deg_to_rad(yaw_deg)
	var offset := Vector3(
		sin(yaw_rad) * cos(pitch_rad),
		sin(pitch_rad),
		cos(yaw_rad) * cos(pitch_rad)
	) * distance
	camera.transform = Transform3D(Basis.looking_at(-offset, Vector3.UP), offset)
