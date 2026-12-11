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


func zoom_by(delta_distance: float) -> void:
	distance = clampf(distance + delta_distance, 10.0, 26.0)
	_apply_camera_offset()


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
	camera.position = offset
	camera.look_at(Vector3.ZERO, Vector3.UP)
