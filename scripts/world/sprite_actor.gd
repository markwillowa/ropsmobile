class_name SpriteActor
extends Node3D
## 2D billboarded character sprite inside the 3D RO world.
## Reconciles walk interpolation with authoritative server confirmations and stop-move corrections.
##
## Uses a RO body + head sheet built by `tools/assetgen/assetgen.py sprite` when one is found
## (user://sprites/ first, then res://assets/sprites/), with 8 directions picked relative to the
## camera like roBrowser does. Without one it draws the procedural placeholder, and when the
## resource server delivers the sheet (AssetCache.sprite_ready) it switches to it on its own.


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

# RO sheet (null = procedural placeholder)
var _sheet: SpriteSheet = null
var _heading := Vector2(0.0, 1.0)  # world XZ direction the character faces; +Z = toward the default camera
var _walk_ms_per_cell: float = 150.0
var _last_action := ""
var _last_dir := -1
var _action_name := ""
var _action_hold := false # keep the last frame (dead) instead of returning to idle

# What apply_look / apply_mob_look asked for, so a sheet that finishes downloading later can be
# picked up. Only stems of the current look are watched, so an old download never wins.
# Walking along a map path (MapData.find_path): world points and the time each segment takes.
var _path_points: Array[Vector3] = []
var _path_times: Array[float] = []
var _path_seg := 0
var _path_t := 0.0

var _look_kind := ""          # "player", "mob", "npc" or ""
var _look_args: Array = []
var _watched: Array[String] = []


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


## Loads the RO sprite for this look (SpriteSheet.find_player). Returns true when a sheet is
## shown now; a missing or newer sheet may still arrive from the resource server.
## sex: 1 = male, 0 = female (rAthena).
func apply_look(job: int, sex: int, hair: int, hair_color: int = 0) -> bool:
	_look_kind = "player"
	_look_args = [job, sex, hair, hair_color]
	var sheet := SpriteSheet.find_player(job, sex, hair, hair_color)
	_watch(SpriteSheet.player_wanted_stems(job, sex, hair, hair_color), sheet)
	return _use_sheet(sheet)


## Loads a monster sheet (mob<id> from `assetgen.py mob`). Returns true when shown now.
func apply_mob_look(mob_id: int) -> bool:
	_look_kind = "mob"
	_look_args = [mob_id]
	var sheet := SpriteSheet.find_mob(mob_id)
	var stems: Array[String] = ["mob%d" % mob_id]
	_watch(stems, sheet)
	return _use_sheet(sheet)


## Loads an NPC sheet (npc<class> from `assetgen.py npc`). Returns true when shown now.
func apply_npc_look(npc_class: int) -> bool:
	_look_kind = "npc"
	_look_args = [npc_class]
	var sheet := SpriteSheet.find_npc(npc_class)
	var stems: Array[String] = ["npc%d" % npc_class]
	_watch(stems, sheet)
	return _use_sheet(sheet)


## Speech bubble over an NPC the player is close to: tap it (or the NPC) to talk.
var _talk_icon: Sprite3D = null
static var _talk_texture: ImageTexture = null

func set_talk_icon_visible(shown: bool) -> void:
	if not shown and _talk_icon == null:
		return
	if _talk_icon == null:
		_talk_icon = Sprite3D.new()
		_talk_icon.name = "TalkIcon"
		_talk_icon.texture = _make_talk_texture()
		_talk_icon.pixel_size = 0.012
		_talk_icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_talk_icon.no_depth_test = true
		_talk_icon.render_priority = 2
		_talk_icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		add_child(_talk_icon)
	_talk_icon.position = talk_icon_offset()
	_talk_icon.visible = shown


func is_talk_icon_visible() -> bool:
	return _talk_icon != null and _talk_icon.visible


## Where the bubble sits, above the name.
func talk_icon_offset() -> Vector3:
	var name_y := _name_label.position.y if _name_label != null else 1.95
	return Vector3(0.0, name_y + 0.42, 0.0)


## A white rounded speech bubble with three dots, drawn once and shared.
static func _make_talk_texture() -> ImageTexture:
	if _talk_texture != null:
		return _talk_texture
	var w := 56
	var h := 48
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var body_h := 36
	var edge := Color(0.05, 0.10, 0.20, 1.0)
	var fill := Color(1, 1, 1, 0.97)
	for y in range(h):
		for x in range(w):
			var inside := false
			var near_edge := false
			if y < body_h:
				# rounded rectangle, radius 12
				var r := 12.0
				var cx := clampf(x, r, w - 1 - r)
				var cy := clampf(y, r, body_h - 1 - r)
				var d := Vector2(x - cx, y - cy).length()
				inside = d <= r
				near_edge = d > r - 2.5
			else:
				# tail: a small triangle under the middle
				var t := y - body_h
				inside = absi(x - w / 2) <= 9 - t
				near_edge = absi(x - w / 2) > 9 - t - 2.5
			if inside:
				img.set_pixel(x, y, edge if near_edge else fill)
	for k in range(3):
		var dot_x := 16 + k * 12
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				if dx * dx + dy * dy <= 9:
					img.set_pixel(dot_x + dx, 18 + dy, Color(0.15, 0.40, 0.85))
	_talk_texture = ImageTexture.create_from_image(img)
	return _talk_texture


## A warp portal (rAthena's JT_WARPNPC): no sprite, a glowing ring on the ground instead,
## as the RO client draws a light effect there.
func show_as_warp_portal() -> void:
	_look_kind = ""
	if _sprite != null:
		_sprite.visible = false
	if _shadow != null:
		_shadow.visible = false
	if _name_label != null:
		_name_label.visible = false
	var ring := MeshInstance3D.new()
	ring.name = "WarpPortal"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.30
	torus.outer_radius = 0.55
	ring.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.55, 0.85, 1.0, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(0.45, 0.80, 1.0)
	ring.material_override = mat
	ring.position = Vector3(0.0, 0.05, 0.0)
	add_child(ring)


## Remembers which sheets could still improve this look (all of them; the exact one may also be
## replaced by a newer version) and listens for them.
func _watch(stems: Array[String], _current: SpriteSheet) -> void:
	_watched = stems
	var cache := AssetCache.instance
	if cache != null and not cache.sprite_ready.is_connected(_on_sprite_ready):
		cache.sprite_ready.connect(_on_sprite_ready)


func _on_sprite_ready(sheet_stem: String) -> void:
	if not _watched.has(sheet_stem) or not is_inside_tree():
		return
	var sheet: SpriteSheet = null
	match _look_kind:
		"player":
			sheet = SpriteSheet.find_player(int(_look_args[0]), int(_look_args[1]), int(_look_args[2]), int(_look_args[3]))
		"mob":
			sheet = SpriteSheet.find_mob(int(_look_args[0]))
		"npc":
			sheet = SpriteSheet.find_npc(int(_look_args[0]))
	if sheet != null and sheet != _sheet:
		var state := _anim_state
		_use_sheet(sheet)
		_anim_state = state
		print("[SpriteActor] Character sprite refreshed: %s" % sheet.stem)


## Tints the procedural placeholder (used for units without a sheet).
func set_placeholder_tint(tint: Color) -> void:
	if _sprite != null and _sheet == null:
		_sprite.modulate = tint


## Plays a sheet action once (attack, hurt, dead, pickup...). hold keeps the last frame.
## Without a sheet only "dead" has an effect: the placeholder fades out.
func play_action(action_name: String, hold: bool = false) -> void:
	if _sheet == null:
		if action_name == "dead" and _sprite != null:
			_sprite.modulate.a = 0.35
		return
	if not _sheet.has_action(action_name):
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


func _use_sheet(sheet: SpriteSheet) -> bool:
	if sheet == null or _sprite == null:
		return false
	_sheet = sheet
	_last_action = ""
	_last_dir = -1
	_sprite.texture = sheet.texture
	_sprite.hframes = 1
	_sprite.vframes = 1
	_sprite.frame = 0
	_sprite.flip_h = false
	_sprite.modulate = Color.WHITE
	_sprite.region_enabled = true
	_sprite.centered = true
	_sprite.pixel_size = GridCoords.CELL_SIZE / sheet.pixels_per_cell
	# Put the feet pixel (origin) on the node origin. Sprite3D offset is in pixels, +Y up.
	_sprite.offset = Vector2(sheet.cell.x * 0.5 - sheet.origin.x, sheet.origin.y - sheet.cell.y * 0.5)
	_sprite.position = Vector3.ZERO
	_name_label.position = Vector3(0.0, sheet.origin.y * _sprite.pixel_size + 0.3, 0.0)
	if _talk_icon != null:
		_talk_icon.position = talk_icon_offset()
	_set_ro_frame(0)
	return true


func set_actor_name(actor_name: String) -> void:
	if _name_label != null:
		_name_label.text = actor_name if not actor_name.is_empty() else "Adventurer"


func snap_to_cell(cell: Vector2i) -> void:
	current_cell = cell
	_path_points.clear()
	var md := MapData.current
	var world_pos := md.cell_to_world(cell) if md != null else GridCoords.grid_to_world(cell.x, cell.y, 0.0)
	global_position = world_pos
	_move_start_world = world_pos
	_move_target_world = world_pos
	_move_progress = 1.0
	if _cast_flash_timer <= 0.0 and not (_anim_state == AnimState.ACTION and _action_hold):
		_anim_state = AnimState.IDLE


func walk_from_to(src: Vector2i, dst: Vector2i, speed_ms_per_cell: int = 150) -> void:
	current_cell = dst
	_path_points.clear()
	var md := MapData.current
	if md != null:
		# Walk the cells the server walks (8 directions round walls), on the terrain's height.
		var path := md.find_path(src, dst)
		if path.size() >= 2:
			var ms := float(maxi(speed_ms_per_cell, 50))
			_path_points.append(global_position)
			_path_times.clear()
			for i in range(1, path.size()):
				var c: Vector2i = path[i]
				var prev: Vector3 = _path_points[_path_points.size() - 1]
				var next := md.cell_to_world(c)
				var cells := Vector2(next.x - prev.x, next.z - prev.z).length() / md.cell_size
				_path_points.append(next)
				_path_times.append(maxf(cells * ms / 1000.0, 0.02))
			_path_seg = 0
			_path_t = 0.0
			_move_progress = 1.0
			_walk_ms_per_cell = ms
			_set_heading_to(_path_points[1])
			if not (_anim_state == AnimState.ACTION and _action_hold):
				_anim_state = AnimState.WALK
			return
	_move_start_world = global_position
	_move_target_world = md.cell_to_world(dst) if md != null else GridCoords.grid_to_world(dst.x, dst.y, 0.0)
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


func _set_heading_to(world_target: Vector3) -> void:
	var step := Vector2(world_target.x - global_position.x, world_target.z - global_position.z)
	if step.length() > 0.02:
		_heading = step.normalized()
		if absf(step.x) > 0.02:
			_facing_left = step.x < 0.0


## Seconds until the current walk reaches its last cell (0 when standing).
func walk_time_left() -> float:
	if not _path_points.is_empty():
		var left := -_path_t
		for i in range(_path_seg, _path_times.size()):
			left += _path_times[i]
		return maxf(left, 0.0)
	if _move_progress < 1.0:
		return (1.0 - _move_progress) * _move_duration
	return 0.0


func _follow_path(delta: float) -> void:
	_path_t += delta
	while _path_seg < _path_times.size() and _path_t >= _path_times[_path_seg]:
		_path_t -= _path_times[_path_seg]
		_path_seg += 1
		if _path_seg < _path_times.size():
			_set_heading_to(_path_points[_path_seg + 1])
	if _path_seg >= _path_times.size():
		global_position = _path_points[_path_points.size() - 1]
		_path_points.clear()
		if _cast_flash_timer <= 0.0 and _anim_state == AnimState.WALK:
			_anim_state = AnimState.IDLE
		return
	var a: Vector3 = _path_points[_path_seg]
	var b: Vector3 = _path_points[_path_seg + 1]
	var p := a.lerp(b, _path_t / _path_times[_path_seg])
	var md := MapData.current
	if md != null:
		p.y = md.height_at_world(p.x, p.z)
	global_position = p


func _process(delta: float) -> void:
	if not _path_points.is_empty():
		_follow_path(delta)
	elif _move_progress < 1.0:
		_move_progress = minf(_move_progress + delta / _move_duration, 1.0)
		var p := _move_start_world.lerp(_move_target_world, _move_progress)
		var md := MapData.current
		if md != null:
			p.y = md.height_at_world(p.x, p.z)
		global_position = p
		if _move_progress >= 1.0 and _cast_flash_timer <= 0.0 and _anim_state == AnimState.WALK:
			_anim_state = AnimState.IDLE

	if _cast_flash_timer > 0.0:
		_cast_flash_timer -= delta
		if _cast_ring != null:
			_cast_ring.rotate_y(delta * 4.5)
		if _cast_flash_timer <= 0.0:
			if _cast_ring != null:
				_cast_ring.visible = false
			_anim_state = AnimState.WALK if (_move_progress < 1.0 or not _path_points.is_empty()) else AnimState.IDLE

	_update_sprite_frame(delta)


func _update_sprite_frame(delta: float) -> void:
	if _sprite == null:
		return
	_anim_timer += delta
	if _sheet != null:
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
	if not _sheet.has_action(action):
		action = "idle"
	if not _sheet.has_action(action):
		return
	var dir := _screen_direction()
	if action != _last_action:
		_anim_timer = 0.0
		_last_action = action
	_last_dir = dir
	var frames := _sheet.frames(action, dir)
	if frames.is_empty():
		return
	var delay_ms := _sheet.delay_ms(action)
	if action == "walk":
		# roBrowser: walk delay scales with move speed (150 ms per cell is the base)
		delay_ms = maxf(delay_ms * _walk_ms_per_cell / 150.0, 10.0)
	var step := int(floor(_anim_timer * 1000.0 / delay_ms))
	if _anim_state == AnimState.ACTION:
		if step >= frames.size():
			if _action_hold:
				_set_ro_frame(int(frames[frames.size() - 1]))
				return
			_anim_state = AnimState.WALK if (_move_progress < 1.0 or not _path_points.is_empty()) else AnimState.IDLE
			return
		_set_ro_frame(int(frames[step]))
		return
	_set_ro_frame(int(frames[step % frames.size()]))


func _set_ro_frame(cell_index: int) -> void:
	_sprite.region_rect = _sheet.cell_rect(cell_index)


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
