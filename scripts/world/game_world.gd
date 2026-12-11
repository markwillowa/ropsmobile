class_name GameWorld
extends Node3D
## 3D landscape RO map view with tap-to-move, server reconciliation, and ground targeting.

signal cell_tapped(cell: Vector2i)
signal ground_skill_cell_tapped(cell: Vector2i)

const GROUND_Y := 0.0

var session: GameSession = null
var ground_target_mode: bool = false
var _last_touch_msec: int = 0

@onready var camera_rig: CameraRig = $CameraRig
@onready var player_actor: SpriteActor = $PlayerActor
@onready var ground_body: StaticBody3D = $GroundBody
@onready var ground_mesh: MeshInstance3D = $GroundBody/GroundMesh
@onready var props_root: Node3D = $PropsRoot
@onready var target_marker: MeshInstance3D = $TargetMarker


func _ready() -> void:
	_setup_ground_appearance()
	if target_marker != null:
		target_marker.visible = false
	if camera_rig != null and player_actor != null:
		camera_rig.set_target(player_actor, true)


func bind_session(game_session: GameSession) -> void:
	session = game_session
	if not session.map_entered.is_connected(_on_map_entered):
		session.map_entered.connect(_on_map_entered)
	if not session.player_move_confirmed.is_connected(_on_player_move_confirmed):
		session.player_move_confirmed.connect(_on_player_move_confirmed)
	if not session.player_position_corrected.is_connected(_on_player_position_corrected):
		session.player_position_corrected.connect(_on_player_position_corrected)
	if not session.player_stats_updated.is_connected(_on_player_stats_updated):
		session.player_stats_updated.connect(_on_player_stats_updated)
	if not session.skill_cast_result.is_connected(_on_skill_cast_result):
		session.skill_cast_result.connect(_on_skill_cast_result)


func set_ground_target_mode(active: bool) -> void:
	ground_target_mode = active


func orbit_camera(delta_deg: float) -> void:
	if camera_rig != null:
		camera_rig.orbit_by(delta_deg)


func reset_camera() -> void:
	if camera_rig != null:
		camera_rig.reset_view()


func zoom_camera(delta_dist: float) -> void:
	if camera_rig != null:
		camera_rig.zoom_by(delta_dist)


func get_camera_yaw_deg() -> float:
	return camera_rig.get_yaw_deg() if camera_rig != null else 12.0


func step_move_from_joystick(stick: Vector2) -> void:
	if session == null or session.state != GameSession.State.IN_GAME or camera_rig == null:
		return
	var delta_cell := camera_rig.joystick_to_grid_step(stick, 3)
	if delta_cell == Vector2i.ZERO:
		return
	var target := GridCoords.clamp_grid(session.confirmed_pos + delta_cell, 512, 512)
	_show_target_marker(target)
	session.request_move(target)


func _unhandled_input(event: InputEvent) -> void:
	if session == null or session.state != GameSession.State.IN_GAME:
		return
	# Second line of defense: never interpret a tap over HUD controls as world movement.
	if get_viewport().gui_get_hovered_control() != null:
		return

	var tap_pos := Vector2.ZERO
	var is_tap := false
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and touch.index == 0:
			tap_pos = touch.position
			is_tap = true
			_last_touch_msec = Time.get_ticks_msec()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			# Avoid duplicate trigger when touch emulation synthesizes a mouse event right after ScreenTouch
			if Time.get_ticks_msec() - _last_touch_msec > 80:
				tap_pos = mb.position
				is_tap = true

	if not is_tap:
		return

	var hit_cell := _raycast_to_grid(tap_pos)
	if hit_cell.x < 0 or hit_cell.y < 0:
		return

	_show_target_marker(hit_cell)
	if ground_target_mode:
		ground_target_mode = false
		ground_skill_cell_tapped.emit(hit_cell)
	else:
		cell_tapped.emit(hit_cell)
		session.request_move(hit_cell)


func _raycast_to_grid(screen_pos: Vector2) -> Vector2i:
	if camera_rig == null or camera_rig.camera == null:
		return Vector2i(-1, -1)
	var cam := camera_rig.camera
	var ray_origin := cam.project_ray_origin(screen_pos)
	var ray_dir := cam.project_ray_normal(screen_pos)
	if absf(ray_dir.y) < 0.0001:
		return Vector2i(-1, -1)
	var t := (GROUND_Y - ray_origin.y) / ray_dir.y
	if t <= 0.0:
		return Vector2i(-1, -1)
	var hit := ray_origin + ray_dir * t
	var cell := GridCoords.world_to_grid(hit)
	return GridCoords.clamp_grid(cell, 512, 512)


func _show_target_marker(cell: Vector2i) -> void:
	if target_marker == null:
		return
	target_marker.global_position = GridCoords.grid_to_world(cell.x, cell.y, 0.03)
	target_marker.visible = true


func _on_map_entered(_map_name: String, grid_pos: Vector2i) -> void:
	player_actor.snap_to_cell(grid_pos)
	camera_rig.set_target(player_actor, true)
	if target_marker != null:
		target_marker.visible = false
	_rebuild_plaza_around_spawn(grid_pos)


func _on_player_move_confirmed(src: Vector2i, dst: Vector2i, _move_start_time: int) -> void:
	var spd := int(session.player_stats.get("speed", 150)) if session != null else 150
	player_actor.walk_from_to(src, dst, spd)


func _on_player_position_corrected(pos: Vector2i) -> void:
	player_actor.snap_to_cell(pos)
	if target_marker != null:
		target_marker.visible = false


func _on_player_stats_updated(stats: Dictionary) -> void:
	player_actor.set_actor_name(str(stats.get("name", "Adventurer")))


func _on_skill_cast_result(ok: bool, _skill_id: int, _level: int, _message: String, _target_id: int, _ground_pos: Vector2i) -> void:
	player_actor.trigger_cast_effect(ok)


func _setup_ground_appearance() -> void:
	if ground_mesh == null:
		return
	var tex := _generate_cobble_grid_texture()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.uv1_scale = Vector3(256.0, 256.0, 1.0)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.roughness = 0.92
	ground_mesh.material_override = mat


## Places classic Prontera-style plaza landmarks relative to the spawn cell
## so any server spawn coordinate has recognizable 3D depth and landmarks.
func _rebuild_plaza_around_spawn(spawn: Vector2i) -> void:
	if props_root == null:
		return
	for child in props_root.get_children():
		child.queue_free()

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.68, 0.65, 0.60)
	stone_mat.roughness = 0.9

	var water_mat := StandardMaterial3D.new()
	water_mat.albedo_color = Color(0.24, 0.56, 0.78, 0.88)
	water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mat.roughness = 0.2

	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.42, 0.27, 0.16)

	var leaf_mat := StandardMaterial3D.new()
	leaf_mat.albedo_color = Color(0.23, 0.52, 0.26)

	# Central fountain 7 cells north of spawn
	var fountain_pos := GridCoords.grid_to_world(spawn.x, spawn.y + 7, 0.0)
	_spawn_cylinder(fountain_pos + Vector3(0, 0.3, 0), 2.4, 0.6, stone_mat)
	_spawn_cylinder(fountain_pos + Vector3(0, 0.45, 0), 2.0, 0.35, water_mat)
	_spawn_cylinder(fountain_pos + Vector3(0, 1.2, 0), 0.45, 2.4, stone_mat)

	# Four plaza corner pillars & trees
	var pillar_offsets := [
		Vector2i(-8, 12), Vector2i(8, 12),
		Vector2i(-8, -4), Vector2i(8, -4),
	]
	for off in pillar_offsets:
		var p := GridCoords.grid_to_world(spawn.x + off.x, spawn.y + off.y, 0.0)
		_spawn_box(p + Vector3(0, 1.8, 0), Vector3(1.1, 3.6, 1.1), stone_mat)

	var tree_offsets := [
		Vector2i(-12, 4), Vector2i(12, 4),
		Vector2i(-12, 16), Vector2i(12, 16),
		Vector2i(-6, -10), Vector2i(6, -10),
	]
	for off in tree_offsets:
		var tp := GridCoords.grid_to_world(spawn.x + off.x, spawn.y + off.y, 0.0)
		_spawn_cylinder(tp + Vector3(0, 1.1, 0), 0.35, 2.2, wood_mat)
		_spawn_sphere(tp + Vector3(0, 2.7, 0), 1.65, leaf_mat)


func _spawn_box(pos: Vector3, sz: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	props_root.add_child(mi)


func _spawn_cylinder(pos: Vector3, radius: float, height: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	props_root.add_child(mi)


func _spawn_sphere(pos: Vector3, radius: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	mi.mesh = sm
	mi.material_override = mat
	mi.position = pos
	props_root.add_child(mi)


static func _generate_cobble_grid_texture() -> ImageTexture:
	var sz := 32
	var img := Image.create(sz, sz, false, Image.FORMAT_RGB8)
	var base := Color(0.56, 0.54, 0.47)
	var edge := Color(0.45, 0.43, 0.37)
	var moss := Color(0.48, 0.54, 0.41)
	img.fill(base)
	for i in range(sz):
		img.set_pixel(i, 0, edge)
		img.set_pixel(0, i, edge)
		if i % 5 == 0:
			img.set_pixel(i, 15, moss)
			img.set_pixel(15, i, moss)
	return ImageTexture.create_from_image(img)
