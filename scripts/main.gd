class_name Main
extends Node
## Root scene coordinator connecting GameSession, 3D GameWorld, and touch UI screens.

const LOCAL_CONFIG_PATH := "res://config/local_server.cfg"

var session: GameSession
var resource_client: ResourceClient
var asset_cache: AssetCache
var _resource_host_override := ""
var _preload_mode := "all"
var loading_overlay: LoadingOverlay
var map_cache: MapCache
var _map_generation := 0
var download_badge: DownloadBadge
var _pending_ground_skill_id: int = 0

@onready var game_world: GameWorld = $GameWorld
@onready var login_screen: LoginScreen = $UILayer/LoginScreen
@onready var char_select_screen: CharSelectScreen = $UILayer/CharSelectScreen
@onready var game_hud: GameHUD = $UILayer/GameHUD
@onready var skills_panel: SkillsPanel = $UILayer/SkillsPanel
@onready var game_menu: GameMenu = $UILayer/GameMenu


func _ready() -> void:
	_lock_landscape()
	# The screens live under a CanvasLayer, so set the RPG theme on each root too
	# rather than relying on it propagating from the window.
	var rpg_theme := RopsTheme.build_global_theme()
	get_window().theme = rpg_theme
	for screen in [login_screen, char_select_screen, game_hud, skills_panel, game_menu]:
		(screen as Control).theme = rpg_theme

	var cfg_res := ProtocolProfile.load_with_config_file(LOCAL_CONFIG_PATH)
	var profile: ProtocolProfile = cfg_res["profile"]
	var endpoint: Dictionary = cfg_res["endpoint"]
	var config_problem := ""
	if not bool(cfg_res.get("ok", false)):
		config_problem = str(cfg_res.get("error", "config problem"))
		push_warning("Main: %s. Using built-in defaults. Copy config/local_server.example.cfg to %s (README section 3)."
			% [config_problem, LOCAL_CONFIG_PATH])

	_setup_resources(str(endpoint.get("host", "")))

	session = GameSession.new(profile, TcpTransport.new())
	session.auto_select_single_server = false
	session.name = "GameSession"
	add_child(session)

	game_world.bind_session(session)
	game_hud.bind_session(session)
	game_menu.bind_session(session)

	_connect_signals()

	# Loading panel and download badge sit above every screen.
	loading_overlay = LoadingOverlay.new()
	loading_overlay.name = "LoadingOverlay"
	$UILayer.add_child(loading_overlay)
	download_badge = DownloadBadge.new()
	download_badge.name = "DownloadBadge"
	download_badge.overlay = loading_overlay
	$UILayer.add_child(download_badge)

	login_screen.set_defaults(str(endpoint.get("host", "52.63.183.124")), int(endpoint.get("login_port", 6900)), profile)
	_show_only_screen("login")
	if not FileAccess.file_exists(LOCAL_CONFIG_PATH):
		# Shown on screen too: on a phone there is no log to read.
		login_screen.set_status("No config/local_server.cfg in this build: using built-in settings (README 3).", true)
	elif not config_problem.is_empty():
		login_screen.set_status("config/local_server.cfg: %s" % config_problem, true)
	_boot_download()


## Downloads every sprite sheet that is missing or out of date before the login screen
## ([resources] preload = "all", the default). The first launch fetches everything; later
## launches only what changed on the server. On failure the player can retry or carry on with
## what is already on the device.
func _boot_download() -> void:
	if _preload_mode != "all" or not asset_cache.is_enabled():
		return
	login_screen.visible = false
	var on_progress := func(done_bytes: int, total_bytes: int, done_files: int, total_files: int):
		loading_overlay.show_progress("Downloading game data",
			float(done_bytes) / float(maxi(total_bytes, 1)),
			"%s / %s  -  %d / %d files" % [LoadingOverlay.format_mb(done_bytes), LoadingOverlay.format_mb(total_bytes), done_files, total_files])
	asset_cache.preload_progress.connect(on_progress)
	while true:
		loading_overlay.show_progress("Downloading game data", -1.0, "Checking for updates...")
		asset_cache.preload_all()
		var result: Array = await asset_cache.preload_finished
		var failed := int(result[0])
		if failed == 0:
			break
		var detail := ("Could not reach the download server (%s)." % str(result[1])) if failed < 0 \
			else ("%d file(s) could not be downloaded." % failed)
		if not await loading_overlay.ask_retry("Download incomplete", detail + "\nRetry, or continue with what is already downloaded."):
			break
	asset_cache.preload_progress.disconnect(on_progress)
	loading_overlay.close()
	_show_only_screen("login")


## Resource server (sprite downloads): [resources] in config/local_server.cfg. The host
## defaults to the game server the player logs in to; port 7338 and HTTPS by default.
func _setup_resources(default_host: String) -> void:
	var res := {}
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(LOCAL_CONFIG_PATH) and cfg.load(LOCAL_CONFIG_PATH) == OK and cfg.has_section("resources"):
		for key in cfg.get_section_keys("resources"):
			res[key] = cfg.get_value("resources", key)
	_resource_host_override = str(res.get("host", "")).strip_edges()
	res["host"] = _resource_host_override if not _resource_host_override.is_empty() else default_host
	resource_client = ResourceClient.new()
	resource_client.name = "ResourceClient"
	add_child(resource_client)
	resource_client.configure(res)
	asset_cache = AssetCache.new()
	asset_cache.name = "AssetCache"
	asset_cache.client = resource_client
	asset_cache.max_cache_bytes = maxi(int(res.get("max_cache_mb", 0)), 0) * 1024 * 1024
	_preload_mode = str(res.get("preload", "all")).to_lower()
	asset_cache.verbose = bool(res.get("verbose", false))
	add_child(asset_cache)
	map_cache = MapCache.new()
	map_cache.name = "MapCache"
	map_cache.client = resource_client
	map_cache.max_cache_mb = maxi(int(res.get("max_map_cache_mb", 0)), 0)
	add_child(map_cache)
	_warn_if_resource_host_is_ip()


## HTTPS certificates are issued for names, so a resource host given as an IP address always
## fails the certificate check (the server logs "TLS handshake failed ... BAD_CERTIFICATE").
func _warn_if_resource_host_is_ip() -> void:
	if resource_client.is_enabled() and resource_client.scheme == "https" and resource_client.host.is_valid_ip_address():
		push_warning(("[ResourceClient] Sprite downloads use https://%s, an IP address. HTTPS certificates are for "
			+ "domain names, so downloads will fail. Set [resources] host to the certificate's domain in "
			+ "config/local_server.cfg, or log in with the domain name (README 12.6).") % resource_client.host)


## The export already pins sensor-landscape via project settings; this repeats it
## at runtime so a device rotation lock or OS default can never put the UI in portrait.
func _lock_landscape() -> void:
	if OS.has_feature("mobile"):
		DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE)


func _connect_signals() -> void:
	login_screen.login_requested.connect(_on_login_requested)
	login_screen.server_selected.connect(func(idx: int):
		session.connect_to_char_server(idx)
	)
	login_screen.server_select_cancelled.connect(_on_back_to_login)
	char_select_screen.character_selected.connect(_on_character_selected)
	char_select_screen.back_requested.connect(_on_back_to_login)
	char_select_screen.create_character_requested.connect(func(slot: int, char_name: String, hair_style: int, hair_color: int, sex: int):
		session.request_create_character(char_name, slot, hair_style, hair_color, sex)
	)

	game_hud.skills_pressed.connect(_on_open_skills)
	game_hud.menu_pressed.connect(func(): game_menu.open_page(GameMenu.Page.STATUS))
	game_menu.skills_requested.connect(_on_open_skills)
	game_menu.raise_stat_requested.connect(func(sp_id: int): session.request_raise_stat(sp_id))
	game_menu.use_item_requested.connect(func(idx: int): session.request_use_item(idx))
	game_menu.equip_item_requested.connect(func(idx: int): session.request_equip_item(idx))
	game_menu.unequip_item_requested.connect(func(idx: int): session.request_unequip_item(idx))
	session.item_action_result.connect(func(ok: bool, msg: String): game_hud.show_toast(msg, not ok))
	game_hud.disconnect_pressed.connect(_on_back_to_login)
	game_hud.reconnect_pressed.connect(_on_back_to_login)
	game_hud.hotbar_skill_triggered.connect(_on_trigger_skill_cast)
	game_hud.joystick_move_step.connect(func(dir: Vector2):
		game_world.step_move_from_joystick(dir)
	)
	game_hud.world_tapped.connect(game_world.handle_screen_tap)
	game_hud.camera_orbit_requested.connect(func(delta_deg: float):
		game_world.orbit_camera(delta_deg)
		game_hud.set_camera_yaw(game_world.get_camera_yaw_deg())
	)
	game_hud.camera_zoom_requested.connect(func(delta_dist: float):
		game_world.zoom_camera(delta_dist)
	)
	game_hud.camera_reset_requested.connect(func():
		game_world.reset_camera()
		game_hud.set_camera_yaw(game_world.get_camera_yaw_deg())
	)
	game_hud.ground_target_cancelled.connect(func():
		_pending_ground_skill_id = 0
		game_world.set_ground_target_mode(false)
	)

	game_world.ground_skill_cell_tapped.connect(_on_ground_skill_cell_tapped)

	skills_panel.assign_slot_requested.connect(func(slot_idx: int, skill_id: int):
		session.assign_skill_to_hotbar(slot_idx, skill_id)
	)
	skills_panel.upgrade_skill_requested.connect(func(skill_id: int):
		session.request_upgrade_skill(skill_id)
	)
	skills_panel.cast_skill_requested.connect(_on_trigger_skill_cast)

	session.state_changed.connect(_on_session_state_changed)
	session.login_failed.connect(_on_login_failed)
	session.session_error.connect(_on_session_error)
	session.char_servers_received.connect(_on_char_servers_received)
	session.character_list_received.connect(_on_character_list_received)
	session.character_create_result.connect(func(ok: bool, msg: String, slot: int):
		char_select_screen.on_create_result(ok, msg, slot)
	)
	session.map_entered.connect(_on_map_entered)
	session.skills_updated.connect(_on_skills_updated)
	session.skill_cast_result.connect(_on_skill_cast_result)
	session.reconnect_prompted.connect(_on_reconnect_prompted)


func _on_login_requested(host: String, port: int, username: String, password: String) -> void:
	login_screen.set_busy(true)
	if _resource_host_override.is_empty() and resource_client.host != host.strip_edges():
		resource_client.host = host.strip_edges()
		asset_cache.server_changed()
		print("[ResourceClient] Resource server %s" % resource_client.base_url())
		_warn_if_resource_host_is_ip()
	session.begin_login(host, port, username, password)


func _on_character_selected(slot: int) -> void:
	session.select_character(slot)


func _on_back_to_login() -> void:
	_pending_ground_skill_id = 0
	game_world.set_ground_target_mode(false)
	game_hud.hide_ground_target_prompt()
	skills_panel.visible = false
	game_menu.visible = false
	session.disconnect_session("Disconnected.")
	login_screen.hide_server_select()
	login_screen.set_busy(false)
	login_screen.set_status("Ready to connect.", false)
	_show_only_screen("login")


func _on_open_skills() -> void:
	game_menu.visible = false
	skills_panel.set_skills_data(session.skills, int(session.player_stats.get("skill_point", 0)))
	skills_panel.visible = true


func _on_trigger_skill_cast(skill_id: int) -> void:
	var sk := session.get_skill(skill_id)
	if sk.is_empty():
		game_hud.show_toast("Skill not learned on character.", true)
		return
	var target_type := int(sk.get("target_type", SkillCatalog.TargetType.PASSIVE))
	if target_type == SkillCatalog.TargetType.GROUND:
		skills_panel.visible = false
		_pending_ground_skill_id = skill_id
		game_world.set_ground_target_mode(true)
		game_hud.show_ground_target_prompt(str(sk["name"]))
		return
	skills_panel.visible = false
	session.request_cast_skill(skill_id)


func _on_ground_skill_cell_tapped(cell: Vector2i) -> void:
	game_hud.hide_ground_target_prompt()
	if _pending_ground_skill_id <= 0:
		return
	var sid := _pending_ground_skill_id
	_pending_ground_skill_id = 0
	session.request_cast_skill(sid, 0, cell)


func _on_session_state_changed(new_state: int, status_text: String) -> void:
	if login_screen.visible:
		login_screen.set_status(status_text, new_state == GameSession.State.ERROR)
	if new_state == GameSession.State.DISCONNECTED or new_state == GameSession.State.ERROR:
		login_screen.set_busy(false)
		login_screen.hide_server_select()


func _on_login_failed(message: String) -> void:
	login_screen.set_busy(false)
	login_screen.hide_server_select()
	login_screen.set_status(message, true)
	_show_only_screen("login")


func _on_session_error(message: String) -> void:
	login_screen.set_busy(false)
	if game_hud.visible:
		game_hud.show_toast(message, true)
	else:
		login_screen.hide_server_select()
		login_screen.set_status(message, true)
		_show_only_screen("login")


func _on_char_servers_received(servers: Array) -> void:
	login_screen.show_server_select(servers)


func _on_character_list_received(characters: Array) -> void:
	# Sheets for every character on the account, and the Create Character defaults.
	var stems: Array = [SpriteSheet.player_stem(0, 1, 1), SpriteSheet.player_stem(0, 0, 1)]
	for ch in characters:
		var sex := int(ch.get("sex", -1))
		stems.append(SpriteSheet.player_stem(int(ch.get("job", 0)), sex if sex >= 0 else session.sex,
			int(ch.get("head", 1)), maxi(int(ch.get("headpalette", 0)), 0)))
	await loading_overlay.load_stems(stems, "Loading characters")
	if session.state != GameSession.State.CHAR_LIST_READY:
		return # disconnected while loading
	login_screen.hide_server_select()
	char_select_screen.account_sex = session.sex
	char_select_screen.set_characters(characters)
	_show_only_screen("char_select")


## Before the world shows: the player's sprite, then the map (downloaded on demand from the resource
## server, then built). A newer map change while this runs makes it stop (_map_generation).
func _on_map_entered(map_name: String, grid_pos: Vector2i) -> void:
	_map_generation += 1
	var gen := _map_generation
	var title := "Entering %s" % map_name.get_basename()
	var ch := session.selected_character
	var sex := int(ch.get("sex", -1))
	await loading_overlay.load_stems(SpriteSheet.player_wanted_stems(int(session.player_stats.get("job", ch.get("job", 0))),
		sex if sex >= 0 else session.sex, int(ch.get("head", 1)), maxi(int(ch.get("headpalette", 0)), 0)), title)
	if gen != _map_generation or session.state != GameSession.State.IN_GAME:
		return
	var map_note := ""
	if map_cache != null and map_cache.client != null and resource_client.is_enabled():
		var got := await _download_map(map_name.get_basename().to_lower(), gen)
		if gen != _map_generation or session.state != GameSession.State.IN_GAME:
			return
		if got.is_empty():
			var on_build := func(fraction: float, stage: String):
				loading_overlay.show_progress(title, fraction, stage)
			game_world.map_loader.build_progress.connect(on_build)
			var shown: bool = await game_world.show_map(map_name)
			if game_world.map_loader.build_progress.is_connected(on_build):
				game_world.map_loader.build_progress.disconnect(on_build)
			if gen != _map_generation:
				return
			if not shown:
				map_note = " (map files could not be read; plain ground)"
		else:
			map_note = " (%s; plain ground)" % got
	loading_overlay.close()
	if session.state != GameSession.State.IN_GAME:
		return
	_show_only_screen("in_game")
	game_hud.update_map_coords(map_name, grid_pos)
	game_hud.show_toast("Entered %s (%d, %d)%s" % [map_name, grid_pos.x, grid_pos.y, map_note], not map_note.is_empty())


## Downloads a map with a byte progress bar. Returns "" when it is on the device, else the reason
## (after the player chose Continue). Retry starts the download again.
func _download_map(map_id: String, gen: int) -> String:
	var title := "Preparing %s" % map_id
	while true:
		var result := [null]
		var on_progress := func(name: String, done: int, total: int, stage: String):
			if name == map_id:
				loading_overlay.show_progress(title, float(done) / float(total) if total > 0 else -1.0,
					"%s  %s / %s" % [stage, LoadingOverlay.format_mb(done), LoadingOverlay.format_mb(total)] if total > 0 else stage)
		var on_ready := func(name: String):
			if name == map_id:
				result[0] = ""
		var on_failed := func(name: String, reason: String):
			if name == map_id:
				result[0] = reason
		map_cache.map_progress.connect(on_progress)
		map_cache.map_ready.connect(on_ready)
		map_cache.map_failed.connect(on_failed)
		loading_overlay.show_progress(title, -1.0, "Checking cached resources...")
		map_cache.request_map(map_id)
		while result[0] == null and gen == _map_generation:
			await get_tree().process_frame
		map_cache.map_progress.disconnect(on_progress)
		map_cache.map_ready.disconnect(on_ready)
		map_cache.map_failed.disconnect(on_failed)
		if gen != _map_generation:
			map_cache.cancel()
			return "cancelled"
		if str(result[0]).is_empty():
			return ""
		print("[MapCache] %s: %s" % [map_id, result[0]])
		if not await loading_overlay.ask_retry("Could not load %s" % map_id,
				"%s\nRetry, or continue on plain ground." % str(result[0])):
			return str(result[0])
	return ""


func _on_skills_updated(skills: Array, skill_points: int) -> void:
	skills_panel.set_skills_data(skills, skill_points)


func _on_skill_cast_result(ok: bool, _skill_id: int, _level: int, message: String, _target_id: int, _ground_pos: Vector2i) -> void:
	game_hud.show_toast(message, not ok)


func _on_reconnect_prompted(reason: String) -> void:
	skills_panel.visible = false
	game_menu.visible = false
	game_hud.hide_ground_target_prompt()
	game_hud.show_reconnect_prompt(reason)


func _show_only_screen(mode: String) -> void:
	login_screen.visible = (mode == "login")
	char_select_screen.visible = (mode == "char_select")
	game_hud.visible = (mode == "in_game")
	if mode != "in_game":
		skills_panel.visible = false
		game_menu.visible = false
