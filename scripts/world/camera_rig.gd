class_name CameraRig
extends Node3D
## Ragnarok Online style 3D camera: by default it looks straight north (no sideways slant) from
## above and behind, with the player in the middle of the screen. The rotate buttons orbit it in 3D
## and Camera (reset_view) brings it back to straight north.

const DEFAULT_YAW_DEG := 0.0
const DEFAULT_DISTANCE := 17.5
## Height above the player's feet the camera looks at, so the sprite (not its feet) is centred.
const LOOK_HEIGHT := 1.0

@export var follow_speed: float = 10.0
@export var distance: float = DEFAULT_DISTANCE
@export var pitch_deg: float = 50.0
@export var yaw_deg: float = DEFAULT_YAW_DEG

var target_node: Node3D = null

@onready var camera: Camera3D = $Camera3D


func _ready() -> void:
	_apply_camera_offset()


func set_target(node: Node3D, snap: bool = false) -> void:
	target_node = node
	if snap and target_node != null:
		global_position = target_node.global_position + Vector3(0.0, LOOK_HEIGHT, 0.0)
		_apply_camera_offset()


func zoom_by(delta_distance: float) -> void:
	distance = clampf(distance + delta_distance, 10.0, 26.0)
	_apply_camera_offset()


func orbit_by(delta_yaw_deg: float) -> void:
	yaw_deg = fmod(yaw_deg + delta_yaw_deg + 360.0, 360.0)
	_apply_camera_offset()


func reset_view() -> void:
	yaw_deg = DEFAULT_YAW_DEG
	distance = DEFAULT_DISTANCE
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
	var goal := target_node.global_position + Vector3(0.0, LOOK_HEIGHT, 0.0)
	global_position = global_position.lerp(goal, clampf(follow_speed * delta, 0.0, 1.0))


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
