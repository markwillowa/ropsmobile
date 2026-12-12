class_name SpriteActor
extends Node3D
## 2D billboarded character sprite inside the 3D RO world.
## Reconciles walk interpolation with authoritative server confirmations and stop-move corrections.
##
## Uses a RO body + head sheet built by `tools/assetgen/assetgen.py sprite` when one is found
## (user://sprites/ first, then res://assets/sprites/), with 8 directions picked relative to the
## camera like roBrowser does. Without one it draws the procedural placeholder.

const SPRITE_DIRS: Array[String] = ["user://sprites", "res://assets/sprites"]
const MAX_HAIR_ID := 40

enum AnimState {
	IDLE,
	WALK,
	CAST,
	ACTION, # a one-shot sheet action (attack, hurt, dead) named by _action_name
}

var current_cell := Vector2i.ZERO
var _move_start_world := Vector3.ZERO
var _move_target_world := Vector3.ZERO
var _move_progress: float = 1.0
var _move_duration: float = 0.15
var _anim_state: int = AnimState.IDLE
var _anim_timer: float = 0.0
var _cast_flash_timer: float = 0.0
var _facing_left: bool = false

var _sprite: Sprite3D
var _shadow: MeshInstance3D
var _cast_ring: MeshInstance3D
var _name_label: Label3D

# RO sheet state (empty _ro_meta = placeholder mode)
var _ro_meta: Dictionary = {}
var _ro_cell := Vector2i.ZERO
var _ro_columns: int = 1
var _heading := Vector2(0.0, 1.0)  # world XZ direction the character faces; +Z = toward the default camera
var _walk_ms_per_cell: float = 150.0
var _last_action := ""
var _last_dir := -1
var _action_name := ""
var _action_hold := false # keep the last frame (dead) instead of returning to idle


func _ready() -> void:
	_build_visuals()


func _build_visuals() -> void:
	_shadow = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 0.36
	disc.bottom_radius = 0.36
	disc.height = 0.02
	_shadow.mesh = disc
	var shadow_mat := StandardMaterial3D.new()
	shadow_mat.albedo_color = Color(0.04, 0.05, 0.08, 0.55)
	shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow.material_override = shadow_mat
	_shadow.position = Vector3(0.0, 0.015, 0.0)
	add_child(_shadow)

	_cast_ring = MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.45
	ring_mesh.outer_radius = 0.58
	_cast_ring.mesh = ring_mesh
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.35, 0.78, 1.0, 0.85)
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(0.35, 0.78, 1.0)
	ring_mat.emission_energy_multiplier = 1.8
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cast_ring.material_override = ring_mat
	_cast_ring.position = Vector3(0.0, 0.04, 0.0)
	_cast_ring.visible = false
	add_child(_cast_ring)

	_sprite = Sprite3D.new()
	_sprite.texture = _generate_placeholder_sheet()
	_sprite.hframes = 4
	_sprite.vframes = 3
	_sprite.frame = 0
	_sprite.pixel_size = 0.036
	_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_sprite.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	_sprite.position = Vector3(0.0, 0.88, 0.0)
	add_child(_sprite)

	_name_label = Label3D.new()
	_name_label.text = "Adventurer"
	_name_label.font_size = 26
	_name_label.outline_size = 6
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.position = Vector3(0.0, 1.95, 0.0)
	add_child(_name_label)


## Loads the RO sprite for this look. Returns true when a sheet was found.
## sex: 1 = male, 0 = female (rAthena). Falls back to the Novice sheet, then to any hair.
func apply_look(job: int, sex: int, hair: int) -> bool:
	var s := "m" if sex == 1 else "f"
	var candidates: Array[String] = []
	for j in ([job, 0] if job != 0 else [0]):
		candidates.append("job%d_%s_hair%d" % [j, s, hair])
		for h in range(1, MAX_HAIR_ID + 1):
			candidates.append("job%d_%s_hair%d" % [j, s, h])
	for stem in candidates:
		for dir_path in SPRITE_DIRS:
			if _try_load_sheet(dir_path, stem):
				return true
	return false


## Loads a monster sheet (mob<id>.png/.json from `assetgen.py mob`). Returns true when found.
func apply_mob_look(mob_id: int) -> bool:
	for dir_path in SPRITE_DIRS:
		if _try_load_sheet(dir_path, "mob%d" % mob_id):
			return true
	return false


## Tints the procedural placeholder (used for units without a sheet).
func set_placeholder_tint(tint: Color) -> void:
	if _sprite != null and _ro_meta.is_empty():
		_sprite.modulate = tint


## Plays a sheet action once (attack, hurt, dead, pickup...). hold keeps the last frame.
## Without a sheet only "dead" has an effect: the placeholder fades out.
func play_action(action_name: String, hold: bool = false) -> void:
	if _ro_meta.is_empty():
		if action_name == "dead" and _sprite != null:
			_sprite.modulate.a = 0.35
		return
	var actions: Dictionary = _ro_meta.get("actions", {})
	if not actions.has(action_name):
		return
	_action_name = action_name
	_action_hold = hold
	_anim_state = AnimState.ACTION
	_last_action = ""


## Faces a RO server direction: 0 = north, counter-clockwise, 2 = west, 4 = south, 6 = east.
func face_server_dir(dir: int) -> void:
	var steps := [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1),
		Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1)]
	var g: Vector2i = steps[posmod(dir, 8)]
	# RO +Y (north) is world -Z
	_heading = Vector2(g.x, -g.y).normalized()
	if g.x != 0:
		_facing_left = g.x < 0


## Turns to look at a world position (e.g. the target of an attack).
func face_toward(world_pos: Vector3) -> void:
	var d := Vector2(world_pos.x - global_position.x, world_pos.z - global_position.z)
	if d.length() > 0.02:
		_heading = d.normalized()
		if absf(d.x) > 0.02:
			_facing_left = d.x < 0.0


func _try_load_sheet(dir_path: String, stem: String) -> bool:
	if _sprite == null:
		return false
	var json_path := "%s/%s.json" % [dir_path, stem]
	var png_path := "%s/%s.png" % [dir_path, stem]
	if not FileAccess.file_exists(json_path):
		return false
	var meta = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if typeof(meta) != TYPE_DICTIONARY or str(meta.get("format", "")) != "rops-sprite-1":
		push_warning("SpriteActor: %s is not a rops-sprite-1 sheet" % json_path)
		return false
	var tex: Texture2D = null
	if png_path.begins_with("res://"):
		if ResourceLoader.exists(png_path):
			tex = load(png_path) as Texture2D
	elif FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		push_warning("SpriteActor: %s has no loadable %s" % [json_path, png_path])
		return false

	var cell: Array = meta.get("cell", [0, 0])
	var origin: Array = meta.get("origin", [0, 0])
	_ro_cell = Vector2i(int(cell[0]), int(cell[1]))
	_ro_columns = maxi(int(meta.get("columns", 1)), 1)
	_ro_meta = meta
	_last_action = ""
	_last_dir = -1
	var px_per_cell := float(meta.get("pixels_per_cell", 35.0))

	_sprite.texture = tex
	_sprite.hframes = 1
	_sprite.vframes = 1
	_sprite.frame = 0
	_sprite.flip_h = false
	_sprite.region_enabled = true
	_sprite.centered = true
	_sprite.pixel_size = GridCoords.CELL_SIZE / px_per_cell
	# Put the feet pixel (origin) on the node origin. Sprite3D offset is in pixels, +Y up.
	_sprite.offset = Vector2(_ro_cell.x * 0.5 - float(origin[0]), float(origin[1]) - _ro_cell.y * 0.5)
	_sprite.position = Vector3.ZERO
	_name_label.position = Vector3(0.0, float(origin[1]) * _sprite.pixel_size + 0.3, 0.0)
	_set_ro_frame(0)
	return true


func set_actor_name(actor_name: String) -> void:
	if _name_label != null:
		_name_label.text = actor_name if not actor_name.is_empty() else "Adventurer"


func snap_to_cell(cell: Vector2i) -> void:
	current_cell = cell
	var world_pos := GridCoords.grid_to_world(cell.x, cell.y, 0.0)
	global_position = world_pos
	_move_start_world = world_pos
	_move_target_world = world_pos
	_move_progress = 1.0
	if _cast_flash_timer <= 0.0 and not (_anim_state == AnimState.ACTION and _action_hold):
		_anim_state = AnimState.IDLE


func walk_from_to(src: Vector2i, dst: Vector2i, speed_ms_per_cell: int = 150) -> void:
	current_cell = dst
	_move_start_world = global_position
	_move_target_world = GridCoords.grid_to_world(dst.x, dst.y, 0.0)
	var cells := maxi(GridCoords.chebyshev_distance(src, dst), 1)
	_move_duration = maxf((float(cells) * float(maxi(speed_ms_per_cell, 50))) / 1000.0, 0.12)
	_move_progress = 0.0
	if absf(_move_target_world.x - _move_start_world.x) > 0.02:
		_facing_left = _move_target_world.x < _move_start_world.x
	var step := Vector2(_move_target_world.x - _move_start_world.x, _move_target_world.z - _move_start_world.z)
	if step.length() > 0.02:
		_heading = step.normalized()
	_walk_ms_per_cell = float(maxi(speed_ms_per_cell, 50))
	if _anim_state == AnimState.ACTION and _action_hold:
		return
	_anim_state = AnimState.WALK


func trigger_cast_effect(success: bool) -> void:
	_cast_flash_timer = 0.55
	_anim_state = AnimState.CAST
	if _cast_ring != null:
		_cast_ring.visible = success


func _process(delta: float) -> void:
	if _move_progress < 1.0:
		_move_progress = minf(_move_progress + delta / _move_duration, 1.0)
		global_position = _move_start_world.lerp(_move_target_world, _move_progress)
		if _move_progress >= 1.0 and _cast_flash_timer <= 0.0 and _anim_state == AnimState.WALK:
			_anim_state = AnimState.IDLE

	if _cast_flash_timer > 0.0:
		_cast_flash_timer -= delta
		if _cast_ring != null:
			_cast_ring.rotate_y(delta * 4.5)
		if _cast_flash_timer <= 0.0:
			if _cast_ring != null:
				_cast_ring.visible = false
			_anim_state = AnimState.WALK if _move_progress < 1.0 else AnimState.IDLE

	_update_sprite_frame(delta)


func _update_sprite_frame(delta: float) -> void:
	if _sprite == null:
		return
	_anim_timer += delta
	if not _ro_meta.is_empty():
		_update_ro_frame()
		return
	_sprite.flip_h = _facing_left
	var row := 0
	var fps := 4.0
	match _anim_state:
		AnimState.IDLE:
			row = 0
			fps = 2.5
		AnimState.WALK:
			row = 1
			fps = 8.0
		AnimState.CAST:
			row = 2
			fps = 7.0
	var col := int(floor(_anim_timer * fps)) % 4
	_sprite.frame = row * 4 + col


func _update_ro_frame() -> void:
	var action := "idle"
	match _anim_state:
		AnimState.WALK:
			action = "walk"
		AnimState.CAST:
			action = "cast"
		AnimState.ACTION:
			action = _action_name
	var actions: Dictionary = _ro_meta.get("actions", {})
	if not actions.has(action):
		action = "idle"
	if not actions.has(action):
		return
	var dir := _screen_direction()
	if action != _last_action:
		_anim_timer = 0.0
		_last_action = action
	_last_dir = dir
	var entry: Dictionary = actions[action]
	var dirs: Array = entry.get("dirs", [])
	if dir >= dirs.size():
		return
	var frames: Array = dirs[dir]
	if frames.is_empty():
		return
	var delay_ms := maxf(float(entry.get("delay_ms", 150.0)), 10.0)
	if action == "walk":
		# roBrowser: walk delay scales with move speed (150 ms per cell is the base)
		delay_ms = maxf(delay_ms * _walk_ms_per_cell / 150.0, 10.0)
	var step := int(floor(_anim_timer * 1000.0 / delay_ms))
	if _anim_state == AnimState.ACTION:
		if step >= frames.size():
			if _action_hold:
				_set_ro_frame(int(frames[frames.size() - 1]))
				return
			_anim_state = AnimState.WALK if _move_progress < 1.0 else AnimState.IDLE
			return
		_set_ro_frame(int(frames[step]))
		return
	_set_ro_frame(int(frames[step % frames.size()]))


func _set_ro_frame(cell_index: int) -> void:
	var col := cell_index % _ro_columns
	@warning_ignore("integer_division")
	var row := cell_index / _ro_columns
	_sprite.region_rect = Rect2(col * _ro_cell.x, row * _ro_cell.y, _ro_cell.x, _ro_cell.y)


## RO sprite direction relative to the camera: 0 = toward the viewer, 2 = screen left,
## 4 = away, 6 = screen right (odd values are the diagonals in between).
func _screen_direction() -> int:
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return 0
	var right := Vector2(cam.global_basis.x.x, cam.global_basis.x.z).normalized()
	var toward_viewer := Vector2(cam.global_basis.z.x, cam.global_basis.z.z).normalized()
	var x := _heading.dot(right)
	var y := _heading.dot(toward_viewer)
	var octant := int(round(atan2(-x, y) / (PI / 4.0)))
	return posmod(octant, 8)


## Generates a crisp 4x3 frame sprite sheet (48x48 per cell) at runtime so
## no external binary asset is required for the playable baseline.
static func _generate_placeholder_sheet() -> ImageTexture:
	var fw := 32
	var fh := 44
	var img := Image.create(fw * 4, fh * 3, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))

	var outline := Color(0.11, 0.12, 0.16, 1.0)
	var skin := Color(0.96, 0.80, 0.67, 1.0)
	var hair := Color(0.32, 0.20, 0.14, 1.0)
	var tunic := Color(0.24, 0.45, 0.78, 1.0)
	var cape := Color(0.76, 0.24, 0.24, 1.0)
	var boots := Color(0.28, 0.20, 0.15, 1.0)

	for row in range(3):
		for col in range(4):
			var ox := col * fw
			var oy := row * fh
			var bob := 0
			var leg_l := 0
			var leg_r := 0
			var arm_raise := 0
			if row == 0:
				bob = 1 if (col % 2 == 1) else 0
			elif row == 1:
				bob = -1 if (col % 2 == 1) else 0
				leg_l = -2 if col == 1 else (2 if col == 3 else 0)
				leg_r = 2 if col == 1 else (-2 if col == 3 else 0)
			elif row == 2:
				bob = -1
				arm_raise = 5 if (col % 2 == 1) else 3

			# Cape behind torso
			_fill_rect(img, ox + 10, oy + 19 + bob, 12, 13, cape)
			# Head
			_fill_rect(img, ox + 10, oy + 6 + bob, 12, 12, outline)
			_fill_rect(img, ox + 11, oy + 7 + bob, 10, 10, skin)
			_fill_rect(img, ox + 10, oy + 5 + bob, 12, 5, hair)
			# Eyes
			_set_px(img, ox + 13, oy + 12 + bob, outline)
			_set_px(img, ox + 18, oy + 12 + bob, outline)
			# Torso
			_fill_rect(img, ox + 10, oy + 18 + bob, 12, 12, outline)
			_fill_rect(img, ox + 11, oy + 19 + bob, 10, 10, tunic)
			# Arms
			_fill_rect(img, ox + 7, oy + 19 + bob - arm_raise, 3, 7, skin)
			_fill_rect(img, ox + 22, oy + 19 + bob - arm_raise, 3, 7, skin)
			# Legs
			_fill_rect(img, ox + 11, oy + 30 + bob + leg_l, 4, 8, boots)
			_fill_rect(img, ox + 17, oy + 30 + bob + leg_r, 4, 8, boots)

	return ImageTexture.create_from_image(img)


static func _fill_rect(img: Image, x: int, y: int, w: int, h: int, c: Color) -> void:
	for py in range(y, y + h):
		for px in range(x, x + w):
			_set_px(img, px, py, c)


static func _set_px(img: Image, x: int, y: int, c: Color) -> void:
	if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
		img.set_pixel(x, y, c)
