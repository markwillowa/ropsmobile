class_name GameWorld
extends Node3D
## 3D landscape RO map view with tap-to-move, server reconciliation, and ground targeting.

signal cell_tapped(cell: Vector2i)
signal ground_skill_cell_tapped(cell: Vector2i)

const GROUND_Y := 0.0

var session: GameSession = null
var ground_target_mode: bool = false

## Monsters, NPCs and other players in sight: server id -> SpriteActor.
var _unit_actors: Dictionary = {}
var _units_root: Node3D = null

## ZC_NOTIFY_ACT actions that are hits (0 hit, 4 endure, 8 multi-hit, 9 multi-hit endure, 10 critical).
const HIT_ACTIONS := [0, 4, 8, 9, 10]
const DEATH_FADE_SECONDS := 1.6
const PLAYER_LOOK_TYPES := [RAthenaPackets.UNIT_PC, RAthenaPackets.UNIT_NPC_PC_LOOK]
const MOB_LOOK_TYPES := [RAthenaPackets.UNIT_MOB, RAthenaPackets.UNIT_PET,
	RAthenaPackets.UNIT_HOMUN, RAthenaPackets.UNIT_MERC, RAthenaPackets.UNIT_ELEMENTAL]
## Units the player can talk to by tapping them.
const NPC_TYPES := [RAthenaPackets.UNIT_NPC, RAthenaPackets.UNIT_NPC_PC_LOOK, RAthenaPackets.UNIT_NPC_MOB_LOOK]
## rAthena NPC sprite classes (src/map/npc.hpp e_job_types).
const NPC_CLASS_WARP := 45          # JT_WARPNPC: drawn as a portal
const NPC_CLASSES_HIDDEN := [111, 139, 32767]  # JT_HIDDEN_NPC, JT_HIDDEN_WARP_NPC, JT_INVISIBLE
## A tap this close (in screen pixels) to an NPC's body or talk bubble talks to it instead of walking.
const NPC_TAP_RADIUS_PX := 64.0
## The talk bubble shows over NPCs within this many cells of the player.
const TALK_ICON_CELLS := 5
## rAthena answers a click from up to AREA_SIZE + 1 cells (npc_checknear, area_size 14). A tapped
## NPC further away makes the player walk up first, then the talk starts by itself.
const NPC_TALK_CELLS := 15
const TALK_ICON_REFRESH_SEC := 0.2

var _talk_icon_timer := 0.0
## An NPC tapped from too far: talk once the player is close enough (0 = none).
var _pending_talk_npc := 0

@onready var camera_rig: CameraRig = $CameraRig
@onready var player_actor: SpriteActor = $PlayerActor
@onready var ground_body: StaticBody3D = $GroundBody
@onready var ground_mesh: MeshInstance3D = $GroundBody/GroundMesh
@onready var props_root: Node3D = $PropsRoot
@onready var target_marker: MeshInstance3D = $TargetMarker
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun_light: DirectionalLight3D = $SunLight

## The real map (terrain, objects, walkability), once downloaded. Until then the placeholder ground.
var map_loader: MapLoader = null
var _default_environment: Environment = null


func _ready() -> void:
	_setup_ground_appearance()
	if target_marker != null:
		target_marker.visible = false
	_units_root = Node3D.new()
	_units_root.name = "Units"
	add_child(_units_root)
	map_loader = MapLoader.new()
	map_loader.name = "Map"
	add_child(map_loader)
	if world_env != null:
		_default_environment = world_env.environment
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
	if not session.unit_appeared.is_connected(_on_unit_appeared):
		session.unit_appeared.connect(_on_unit_appeared)
	if not session.unit_moved.is_connected(_on_unit_moved):
		session.unit_moved.connect(_on_unit_moved)
	if not session.unit_stopped.is_connected(_on_unit_stopped):
		session.unit_stopped.connect(_on_unit_stopped)
	if not session.unit_vanished.is_connected(_on_unit_vanished):
		session.unit_vanished.connect(_on_unit_vanished)
	if not session.unit_acted.is_connected(_on_unit_acted):
		session.unit_acted.connect(_on_unit_acted)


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
	return camera_rig.get_yaw_deg() if camera_rig != null else CameraRig.DEFAULT_YAW_DEG


## Joystick walking goes one cell at a time (a tap on the ground walks the whole way to that cell).
## The HUD calls this every frame while the stick is held. The next cell is asked for shortly before
## the current step ends (half the ping plus a margin), so a held stick walks without stopping, and
## a change of direction takes effect on the very next cell.
const JOY_LEAD_SEC := 0.08
const JOY_CONFIRM_TIMEOUT_MS := 700
## The eight neighbour steps, clockwise from east, for sliding along walls.
const JOY_DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1),
	Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1)]

var _joy_pending := Vector2i(-1, -1)
var _joy_sent_msec := 0


func step_move_from_joystick(stick: Vector2) -> void:
	_pending_talk_npc = 0
	if session == null or session.state != GameSession.State.IN_GAME or camera_rig == null:
		return
	var v := camera_rig.joystick_to_grid_step(stick, 1000)
	if v == Vector2i.ZERO:
		return
	# Snap to the nearest of the 8 directions (45° sectors), so a stick slightly off a diagonal
	# still walks straight.
	var dir: Vector2i = JOY_DIRS[posmod(roundi(atan2(float(v.y), float(v.x)) / (PI / 4.0)), 8)]
	var now := Time.get_ticks_msec()
	if _joy_pending.x >= 0:
		# Wait for the server to confirm the last step (or give up on it after a while).
		if session.confirmed_pos != _joy_pending and now - _joy_sent_msec < JOY_CONFIRM_TIMEOUT_MS:
			return
		_joy_pending = Vector2i(-1, -1)
	var lead := JOY_LEAD_SEC + float(session.ping_ms) / 2000.0
	if player_actor != null and player_actor.walk_time_left() > lead:
		return
	var target := _joystick_cell(session.confirmed_pos, dir)
	if target.x < 0:
		return
	_joy_pending = target
	_joy_sent_msec = now
	session.request_move(target)


## The neighbour cell in direction dir, or the nearest of the two next to it (sliding along a
## wall), or (-1, -1) when all three are blocked.
func _joystick_cell(from: Vector2i, dir: Vector2i) -> Vector2i:
	var md := MapData.current
	if md == null:
		return GridCoords.clamp_grid(from + dir, 1024, 1024)
	var i := JOY_DIRS.find(dir)
	for d in [dir, JOY_DIRS[(i + 1) % 8], JOY_DIRS[(i + 7) % 8]]:
		if _can_step(md, from, d):
			return from + d
	return Vector2i(-1, -1)


## One cell step as rAthena allows it: the cell is walkable and, for a diagonal, both cells beside it.
static func _can_step(md: MapData, from: Vector2i, d: Vector2i) -> bool:
	var to := from + d
	if not md.in_bounds(to) or not md.walkable(to):
		return false
	if d.x != 0 and d.y != 0:
		return md.walkable(Vector2i(from.x + d.x, from.y)) and md.walkable(Vector2i(from.x, from.y + d.y))
	return true


## Called by the HUD for a tap on open ground (screen_pos in viewport coordinates).
func handle_screen_tap(screen_pos: Vector2) -> void:
	if session == null or session.state != GameSession.State.IN_GAME:
		return
	if not ground_target_mode:
		if session.npc_dialog_id != 0:
			return # the dialog is open: the RO client ignores the world until it closes
		var npc_id := npc_at_screen(screen_pos)
		if npc_id != 0:
			_talk_or_walk_to(npc_id)
			return
	_pending_talk_npc = 0
	var hit_cell := _raycast_to_grid(screen_pos)
	if hit_cell.x < 0 or hit_cell.y < 0:
		return
	var md := MapData.current
	if md != null and not ground_target_mode:
		hit_cell = md.nearest_walkable(hit_cell, 2) # tapping a wall walks next to it, as the RO client does
		if hit_cell.x < 0:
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
	var md := MapData.current
	if md != null:
		var p = md.raycast(ray_origin, ray_dir)
		if p == null:
			return Vector2i(-1, -1)
		var c := GridCoords.world_to_grid(p)
		return c if md.in_bounds(c) else Vector2i(-1, -1)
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
	var h := MapData.current.height_at_cell(cell) if MapData.current != null else 0.0
	target_marker.global_position = GridCoords.grid_to_world(cell.x, cell.y, h + 0.03)
	target_marker.visible = true


func _on_map_entered(map_name: String, grid_pos: Vector2i) -> void:
	_clear_units()
	# A different map: drop the old one now (Main loads the new one with show_map()).
	if map_loader != null and map_loader.map_name != _map_id(map_name):
		map_loader.clear()
		_use_placeholder_ground(true)
	if session != null:
		var job := int(session.player_stats.get("job", 0))
		var hair := int(session.selected_character.get("head", 1))
		var hair_color := int(session.selected_character.get("headpalette", 0))
		var sex := int(session.selected_character.get("sex", -1))
		if sex < 0:
			sex = session.sex # older packets carry no per-character sex; use the account's
		if not player_actor.apply_look(job, sex, hair, hair_color):
			var waiting := SpriteSheet.is_downloading(SpriteSheet.player_stem(job, sex, hair))
			print("SpriteActor: no RO sprite sheet for job %d, sex %d, hair %d; using the placeholder%s"
				% [job, sex, hair, " until the download finishes" if waiting else ""])
	player_actor.snap_to_cell(grid_pos)
	camera_rig.set_target(player_actor, true)
	if target_marker != null:
		target_marker.visible = false
	if MapData.current == null:
		_rebuild_plaza_around_spawn(grid_pos)


## "prontera.gat" -> "prontera": the name maps are stored under.
static func _map_id(server_name: String) -> String:
	return server_name.get_basename().to_lower()


## Builds the downloaded map (user://maps/<map>) in the world. True when it is shown; false keeps
## the placeholder ground. Re-places the player and units on the terrain afterwards.
func show_map(server_map_name: String) -> bool:
	var id := _map_id(server_map_name)
	if map_loader.map_name == id and MapData.current != null:
		return true
	var ok := await map_loader.build(id, MapCache.map_dir(id))
	if not ok:
		map_loader.clear()
		_use_placeholder_ground(true)
		return false
	_use_placeholder_ground(false)
	if world_env != null and map_loader.environment != null:
		world_env.environment = map_loader.environment
	if session != null:
		player_actor.snap_to_cell(session.confirmed_pos)
	for id2 in _unit_actors:
		var actor = _unit_actors[id2]
		if is_instance_valid(actor):
			actor.snap_to_cell(actor.current_cell)
	return true


func _use_placeholder_ground(on: bool) -> void:
	if ground_body != null:
		ground_body.visible = on
		ground_body.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
	if props_root != null:
		props_root.visible = on
		if not on:
			for child in props_root.get_children():
				child.queue_free()
	if sun_light != null:
		sun_light.visible = on
	if on and world_env != null and _default_environment != null:
		world_env.environment = _default_environment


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


func _clear_units() -> void:
	for id in _unit_actors:
		var actor = _unit_actors[id]
		if is_instance_valid(actor):
			actor.queue_free()
	_unit_actors.clear()
	# Sheets of the old map's units are released once those actors are gone.
	call_deferred("_prune_sheets")


func _prune_sheets() -> void:
	SpriteSheet.prune_unused()


func _on_unit_appeared(unit: Dictionary) -> void:
	if _units_root == null:
		return
	var id := int(unit["id"])
	var actor = _unit_actors.get(id, null)
	if not is_instance_valid(actor):
		actor = SpriteActor.new()
		actor.name = "Unit_%d" % id
		_units_root.add_child(actor)
		_unit_actors[id] = actor
		_apply_unit_look(actor, unit)
	var unit_name := str(unit.get("name", ""))
	if int(unit.get("object_type", -1)) in NPC_TYPES:
		unit_name = NpcDialog.display_name(unit_name)
	actor.set_actor_name(unit_name)
	actor.snap_to_cell(Vector2i(int(unit["x"]), int(unit["y"])))
	actor.face_server_dir(int(unit.get("dir", 0)))


## Which sheet family a unit's class (job) id belongs to, as rAthena splits them:
## "npc" for NPC sprite classes (npcdb_checkid), "player" for job classes, "mob" for the rest
## (monster classes 1001-3999 and 20000+). "warp" and "hidden" are NPC classes with no sprite.
static func look_family(job: int) -> String:
	if job == NPC_CLASS_WARP:
		return "warp"
	if job in NPC_CLASSES_HIDDEN or job < 0:
		return "hidden"
	if (job > 44 and job < 126) or (job > 400 and job < 1000) or (job > 10000 and job < 20000):
		return "npc"
	if job < 45 or (job >= 4001 and job < 10000):
		return "player"
	return "mob"


## Picks the sprite for a unit. Players use player sheets. Monsters, pets, homunculi, mercenaries
## and elementals use mob sheets (their job is a mob class id). NPCs use the sheet family of
## their class: rAthena sends NPCs with a player or monster look as plain NPC units (type 6)
## too, so the class decides. Warps show a portal ring; hidden NPCs are not drawn.
func _apply_unit_look(actor: SpriteActor, unit: Dictionary) -> void:
	var job := int(unit.get("job", 0))
	var object_type := int(unit.get("object_type", -1))
	var family := "player" if object_type == RAthenaPackets.UNIT_PC else ("mob" if object_type in MOB_LOOK_TYPES else look_family(job))
	match family:
		"player":
			if not actor.apply_look(job, int(unit.get("sex", 0)), int(unit.get("head", 1)), maxi(int(unit.get("head_palette", 0)), 0)):
				actor.set_placeholder_tint(Color(0.85, 0.95, 1.0))
		"mob":
			if not actor.apply_mob_look(job):
				print("GameWorld: no sheet mob%d (%s); using the placeholder" % [job, str(unit.get("name", ""))])
				actor.set_placeholder_tint(Color(1.0, 0.55, 0.5))
		"npc":
			if not actor.apply_npc_look(job):
				print("GameWorld: no sheet npc%d (%s); using the placeholder" % [job, str(unit.get("name", ""))])
				actor.set_placeholder_tint(Color(1.0, 0.95, 0.6))
		"warp":
			actor.show_as_warp_portal()
		_:
			actor.visible = false


## Cells between the player and a unit (the larger of the x and y distances, as rAthena counts).
func _cells_to_unit(unit: Dictionary) -> int:
	var me := player_actor.current_cell if player_actor != null else session.confirmed_pos
	return maxi(absi(int(unit.get("x", 0)) - me.x), absi(int(unit.get("y", 0)) - me.y))


## Talks to an NPC now when the server will accept it, or walks next to it first.
func _talk_or_walk_to(npc_id: int) -> void:
	var unit: Dictionary = session.units.get(npc_id, {})
	if unit.is_empty():
		return
	if _cells_to_unit(unit) <= NPC_TALK_CELLS:
		_pending_talk_npc = 0
		session.talk_to_npc(npc_id)
		return
	var cell := Vector2i(int(unit["x"]), int(unit["y"]))
	var md := MapData.current
	if md != null:
		cell = md.nearest_walkable(cell, 3)
		if cell.x < 0:
			return
	_pending_talk_npc = npc_id
	_show_target_marker(cell)
	session.request_move(cell)


func _process(delta: float) -> void:
	if session == null or session.state != GameSession.State.IN_GAME:
		return
	_talk_icon_timer -= delta
	if _talk_icon_timer > 0.0:
		return
	_talk_icon_timer = TALK_ICON_REFRESH_SEC
	refresh_talk_icons()
	if _pending_talk_npc != 0:
		var unit: Dictionary = session.units.get(_pending_talk_npc, {})
		if unit.is_empty():
			_pending_talk_npc = 0
		elif _cells_to_unit(unit) <= NPC_TALK_CELLS and session.npc_dialog_id == 0:
			var id := _pending_talk_npc
			_pending_talk_npc = 0
			session.talk_to_npc(id)


## Shows the talk bubble over each talkable NPC within TALK_ICON_CELLS (none while a dialog is open).
func refresh_talk_icons() -> void:
	for id in _unit_actors:
		var actor = _unit_actors[id]
		if not is_instance_valid(actor):
			continue
		var unit: Dictionary = session.units.get(id, {})
		var talkable := not unit.is_empty() and int(unit.get("object_type", -1)) in NPC_TYPES \
			and look_family(int(unit.get("job", 0))) not in ["warp", "hidden"]
		var near := talkable and session.npc_dialog_id == 0 and _cells_to_unit(unit) <= TALK_ICON_CELLS
		if near or actor.is_talk_icon_visible():
			actor.set_talk_icon_visible(near)


## The NPC whose body is drawn nearest a screen point (within NPC_TAP_RADIUS_PX), or 0.
## Warps and hidden NPCs are not picked: tapping them walks there, as on the RO client.
func npc_at_screen(screen_pos: Vector2) -> int:
	if session == null or camera_rig == null or camera_rig.camera == null:
		return 0
	var cam := camera_rig.camera
	var best_id := 0
	var best_d := NPC_TAP_RADIUS_PX
	for id in _unit_actors:
		var actor = _unit_actors[id]
		var unit: Dictionary = session.units.get(id, {})
		if not is_instance_valid(actor) or not actor.visible or unit.is_empty():
			continue
		if not (int(unit.get("object_type", -1)) in NPC_TYPES):
			continue
		if look_family(int(unit.get("job", 0))) in ["warp", "hidden"]:
			continue
		# Test against the feet, the middle of the body and the talk bubble, whichever is closest.
		var points: Array[Vector3] = [Vector3.ZERO, Vector3(0.0, 0.9, 0.0)]
		if actor.is_talk_icon_visible():
			points.append(actor.talk_icon_offset())
		for off in points:
			var p: Vector3 = actor.global_position + off
			if cam.is_position_behind(p):
				continue
			var d := cam.unproject_position(p).distance_to(screen_pos)
			if d < best_d:
				best_d = d
				best_id = int(id)
	return best_id


func _on_unit_moved(id: int, src: Vector2i, dst: Vector2i, speed_ms_per_cell: int) -> void:
	var actor = _unit_actors.get(id, null)
	if not is_instance_valid(actor):
		return
	if actor.current_cell != src:
		actor.snap_to_cell(src)
	actor.walk_from_to(src, dst, speed_ms_per_cell)


func _on_unit_stopped(id: int, pos: Vector2i) -> void:
	var actor = _unit_actors.get(id, null)
	if is_instance_valid(actor):
		actor.snap_to_cell(pos)


## vanish_type 1 = died: play the death animation, then remove. Other types remove at once.
func _on_unit_vanished(id: int, vanish_type: int) -> void:
	var actor = _unit_actors.get(id, null)
	_unit_actors.erase(id)
	if not is_instance_valid(actor):
		return
	if vanish_type == 1:
		actor.play_action("dead", true)
		get_tree().create_timer(DEATH_FADE_SECONDS).timeout.connect(actor.queue_free)
	else:
		actor.queue_free()


func _actor_for_id(id: int) -> SpriteActor:
	if session != null and id == session.account_id:
		return player_actor
	var actor = _unit_actors.get(id, null)
	return actor if is_instance_valid(actor) else null


func _on_unit_acted(act: Dictionary) -> void:
	if not HIT_ACTIONS.has(int(act.get("action", -1))):
		return
	var src := _actor_for_id(int(act.get("src_id", 0)))
	var target := _actor_for_id(int(act.get("target_id", 0)))
	if src != null:
		if target != null:
			src.face_toward(target.global_position)
		src.play_action("attack")
	if target != null and int(act.get("damage", 0)) > 0:
		target.play_action("hurt")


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
