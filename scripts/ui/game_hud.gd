class_name GameHUD
extends Control
## Mobile game HUD combining classic RO status, circular minimap, virtual thumbstick,
## radial skill hotbar arc, camera orbit/zoom controls, and reconnect modal.

signal skills_pressed()
signal menu_pressed()
signal disconnect_pressed()
signal reconnect_pressed()
signal hotbar_skill_triggered(skill_id: int)
signal ground_target_cancelled()
signal joystick_move_step(stick_dir: Vector2)
signal camera_orbit_requested(delta_deg: float)
signal camera_zoom_requested(delta_dist: float)
signal camera_reset_requested()
## Emitted for a tap on open ground, i.e. one no HUD control took (viewport coordinates).
signal world_tapped(screen_pos: Vector2)


var _session: GameSession = null
var _hotbar_buttons: Array[Button] = []
var _toast_timer: float = 0.0
var _stick_dir := Vector2.ZERO
var _ping_ms: int = 0
var _camera_yaw_deg: float = 0.0
var _last_cell := Vector2i(156, 191)

@onready var status_card: PanelContainer = $TopLeftCluster/StatusCard
@onready var level_badge: PanelContainer = $TopLeftCluster/StatusCard/Margin/HBox/BadgeCol/LevelBadge
@onready var level_badge_label: Label = $TopLeftCluster/StatusCard/Margin/HBox/BadgeCol/LevelBadge/Label
@onready var name_label: Label = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/NameLabel
@onready var hp_bar: ProgressBar = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/HPBar
@onready var hp_label: Label = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/HPBar/HPLabel
@onready var sp_bar: ProgressBar = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/SPBar
@onready var sp_label: Label = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/SPBar/SPLabel
@onready var map_coord_label: Label = $TopLeftCluster/StatusCard/Margin/HBox/BarsCol/MapCoordLabel

@onready var menu_button: Button = $MenuBar/MenuButton
@onready var skills_button: Button = $MenuBar/SkillsButton
@onready var cam_reset_button: Button = $MenuBar/CamResetButton
@onready var disconnect_button: Button = $MenuBar/DisconnectButton

@onready var telemetry_panel: PanelContainer = $TopRightCluster/TelemetryPanel
@onready var telemetry_label: Label = $TopRightCluster/TelemetryPanel/Margin/TelemetryLabel
@onready var minimap_widget: MinimapWidget = $TopRightCluster/MinimapFrame/MinimapWidget
@onready var zoom_out_btn: Button = $TopRightCluster/MinimapFrame/ZoomOutBtn
@onready var zoom_in_btn: Button = $TopRightCluster/MinimapFrame/ZoomInBtn
@onready var minimap_map_label: Label = $TopRightCluster/MapBadge/Margin/MapLabel
@onready var map_badge: PanelContainer = $TopRightCluster/MapBadge

@onready var joystick: VirtualJoystick = $JoystickAnchor/VirtualJoystick

@onready var orbit_left_btn: Button = $RightControlsAnchor/OrbitLeftBtn
@onready var orbit_right_btn: Button = $RightControlsAnchor/OrbitRightBtn
@onready var primary_action_btn: Button = $RightControlsAnchor/PrimaryActionBtn
@onready var skill_pad_0: Button = $RightControlsAnchor/SkillPad0
@onready var skill_pad_1: Button = $RightControlsAnchor/SkillPad1
@onready var skill_pad_2: Button = $RightControlsAnchor/SkillPad2
@onready var skill_pad_3: Button = $RightControlsAnchor/SkillPad3
@onready var skill_pad_4: Button = $RightControlsAnchor/SkillPad4
@onready var skill_pad_5: Button = $RightControlsAnchor/SkillPad5

@onready var ground_banner: PanelContainer = $GroundTargetBanner
@onready var ground_banner_label: Label = $GroundTargetBanner/Margin/HBox/Label
@onready var ground_cancel_btn: Button = $GroundTargetBanner/Margin/HBox/CancelButton
@onready var toast_panel: PanelContainer = $ToastPanel
@onready var toast_label: Label = $ToastPanel/Margin/ToastLabel

@onready var reconnect_overlay: Control = $ReconnectOverlay
@onready var reconnect_panel: PanelContainer = $ReconnectOverlay/CenterContainer/Panel
@onready var reconnect_reason_label: Label = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ReasonLabel
@onready var reconnect_btn: Button = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ButtonRow/ReconnectButton
@onready var logout_btn: Button = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ButtonRow/BackToLoginButton


func _ready() -> void:
	_hotbar_buttons = [skill_pad_0, skill_pad_1, skill_pad_2, skill_pad_3, skill_pad_4, skill_pad_5]
	_add_world_tap_catcher()
	_apply_theme()
	_capture_edge_offsets()
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)

	menu_button.pressed.connect(func(): menu_pressed.emit())
	skills_button.pressed.connect(func(): skills_pressed.emit())
	cam_reset_button.pressed.connect(func(): camera_reset_requested.emit())
	disconnect_button.pressed.connect(func(): disconnect_pressed.emit())
	orbit_left_btn.pressed.connect(func(): camera_orbit_requested.emit(-22.5))
	orbit_right_btn.pressed.connect(func(): camera_orbit_requested.emit(22.5))
	zoom_in_btn.pressed.connect(func(): minimap_widget.zoom_in())
	zoom_out_btn.pressed.connect(func(): minimap_widget.zoom_out())
	primary_action_btn.pressed.connect(_on_primary_action_pressed)

	joystick.direction_changed.connect(_on_joystick_dir)
	joystick.stick_released.connect(_on_joystick_released)

	for i in range(_hotbar_buttons.size()):
		var btn := _hotbar_buttons[i]
		btn.pressed.connect(_on_hotbar_slot_pressed.bind(i))

	ground_cancel_btn.pressed.connect(func():
		hide_ground_target_prompt()
		ground_target_cancelled.emit()
	)
	reconnect_btn.pressed.connect(func():
		reconnect_overlay.visible = false
		reconnect_pressed.emit()
	)
	logout_btn.pressed.connect(func():
		reconnect_overlay.visible = false
		disconnect_pressed.emit()
	)

	ground_banner.visible = false
	toast_panel.visible = false
	reconnect_overlay.visible = false
	_refresh_primary_action_label()


func bind_session(game_session: GameSession) -> void:
	_session = game_session
	if not _session.player_stats_updated.is_connected(update_stats):
		_session.player_stats_updated.connect(update_stats)
	if not _session.map_entered.is_connected(func(m, p): update_map_coords(m, p)):
		_session.map_entered.connect(func(m, p): update_map_coords(m, p))
	if not _session.player_move_confirmed.is_connected(_on_session_move):
		_session.player_move_confirmed.connect(_on_session_move)
	if not _session.player_position_corrected.is_connected(_on_session_pos_fix):
		_session.player_position_corrected.connect(_on_session_pos_fix)
	if not _session.hotbar_updated.is_connected(update_hotbar):
		_session.hotbar_updated.connect(update_hotbar)
	if not _session.skills_updated.is_connected(_on_session_skills_updated):
		_session.skills_updated.connect(_on_session_skills_updated)
	if not _session.ping_updated.is_connected(func(ms): _ping_ms = ms):
		_session.ping_updated.connect(func(ms): _ping_ms = ms)


func _on_session_move(_src: Vector2i, dst: Vector2i, _t: int) -> void:
	if _session != null:
		update_map_coords(_session.current_map, dst)


func _on_session_pos_fix(pos: Vector2i) -> void:
	if _session != null:
		update_map_coords(_session.current_map, pos)


func _on_session_skills_updated(_sk: Array, _pts: int) -> void:
	if _session != null:
		update_hotbar(_session.hotbar_slots)


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and toast_panel != null:
			toast_panel.visible = false

	if visible and telemetry_label != null:
		var ping_str := ("%d ms" % _ping_ms) if _ping_ms > 0 else "-- ms"
		telemetry_label.text = "%d FPS  %s" % [Engine.get_frames_per_second(), ping_str]

	# GameWorld decides when the next cell is due (one cell at a time), so ask every frame.
	if _stick_dir != Vector2.ZERO:
		joystick_move_step.emit(_stick_dir)


func set_camera_yaw(yaw_deg: float) -> void:
	_camera_yaw_deg = yaw_deg
	if minimap_widget != null:
		minimap_widget.set_player_state(_last_cell, Vector2i(300, 300), _camera_yaw_deg)


func update_stats(stats: Dictionary) -> void:
	var cname := str(stats.get("name", "Adventurer"))
	var blv := int(stats.get("base_level", 1))
	var jlv := int(stats.get("job_level", 1))
	name_label.text = "%s  ·  %s" % [cname, JobCatalog.job_name(int(stats.get("job", 0)))]
	level_badge_label.text = "%d\nJ%d" % [blv, jlv]

	var hp := int(stats.get("hp", 0))
	var max_hp := maxi(int(stats.get("max_hp", 1)), 1)
	hp_bar.max_value = max_hp
	hp_bar.value = clampi(hp, 0, max_hp)
	hp_label.text = "HP %d / %d" % [hp, int(stats.get("max_hp", 0))]

	var sp := int(stats.get("sp", 0))
	var max_sp := maxi(int(stats.get("max_sp", 1)), 1)
	sp_bar.max_value = max_sp
	sp_bar.value = clampi(sp, 0, max_sp)
	sp_label.text = "SP %d / %d" % [sp, int(stats.get("max_sp", 0))]


## Puts the current map's picture on the minimap ("" = none).
func set_minimap_image(png_path: String) -> void:
	if minimap_widget != null:
		minimap_widget.set_map_image(png_path)


func update_map_coords(map_name: String, pos: Vector2i) -> void:
	_last_cell = pos
	map_coord_label.text = "%s (%d, %d)" % [map_name, pos.x, pos.y]
	if minimap_map_label != null:
		minimap_map_label.text = map_name.replace(".gat", "")
	if minimap_widget != null:
		minimap_widget.set_player_state(pos, Vector2i(300, 300), _camera_yaw_deg)


func update_hotbar(slots: Array) -> void:
	for i in range(mini(slots.size(), _hotbar_buttons.size())):
		var sid := int(slots[i])
		var btn := _hotbar_buttons[i]
		if sid <= 0 or _session == null:
			btn.text = "+"
			btn.disabled = false
			RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HUD_BG, RopsTheme.COL_BRONZE_DARK)
			continue
		var sk := _session.get_skill(sid)
		if sk.is_empty():
			btn.text = "#%d" % sid
			btn.disabled = false
			continue
		btn.text = "%s\nLv%d\n%dSP" % [str(sk["short"]), int(sk["level"]), int(sk["sp"])]
		var can_cast := int(sk["level"]) > 0
		btn.disabled = not can_cast
		RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HEADER_BG, RopsTheme.COL_GOLD_BRIGHT)
	_refresh_primary_action_label()


func _refresh_primary_action_label() -> void:
	if primary_action_btn == null:
		return
	var first_sid := _get_first_assigned_skill_id()
	if first_sid > 0 and _session != null:
		var sk := _session.get_skill(first_sid)
		if not sk.is_empty():
			primary_action_btn.text = "CAST\n%s" % str(sk["short"])
			return
	primary_action_btn.text = "SKILLS"


func _get_first_assigned_skill_id() -> int:
	if _session == null:
		return 0
	for sid in _session.hotbar_slots:
		if int(sid) > 0:
			return int(sid)
	return 0


func _on_primary_action_pressed() -> void:
	var sid := _get_first_assigned_skill_id()
	if sid > 0:
		hotbar_skill_triggered.emit(sid)
	else:
		skills_pressed.emit()


func _on_hotbar_slot_pressed(slot_idx: int) -> void:
	if _session == null or slot_idx < 0 or slot_idx >= _session.hotbar_slots.size():
		return
	var sid := int(_session.hotbar_slots[slot_idx])
	if sid > 0:
		hotbar_skill_triggered.emit(sid)
	else:
		# Empty slot opens Skills so the player can inspect & assign directly.
		skills_pressed.emit()


## A transparent full-screen control placed behind every other HUD child. Godot's GUI
## only delivers a press to it when no button, panel or joystick sits on top, so it
## replaces the old hover check in GameWorld (hover is stale after a touch, because a
## tap emulates a mouse press without a mouse motion, which made taps get dropped).
func _add_world_tap_catcher() -> void:
	var catcher := Control.new()
	catcher.name = "WorldTapCatcher"
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(catcher)
	move_child(catcher, 0)
	catcher.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	catcher.gui_input.connect(_on_world_tap_input)
	_tap_catcher = catcher


## Hand gestures on open ground (not on a button or the joystick):
## - one finger: a tap walks to that tile, sent when the finger lifts (so starting a pinch never
##   walks); a finger that moved more than TAP_SLOP_PX or was held longer than TAP_MAX_MS is no tap;
## - two fingers: pinch to zoom the camera, twist to rotate it, both at once.
## Desktop: left click walks, the mouse wheel zooms, right-drag rotates.
const TAP_SLOP_PX := 24.0
const TAP_MAX_MS := 600
const PINCH_ZOOM_PER_PX := 0.045
var _tap_catcher: Control = null
var _touches: Dictionary = {}      # touch index -> position (viewport coordinates)
var _touch_start := {}             # touch index -> [position, ticks_msec]
var _gesture_used := false
var _pinch_dist := 0.0
var _pinch_angle := 0.0
var _right_dragging := false


func _on_world_tap_input(event: InputEvent) -> void:
	var origin := _tap_catcher.get_global_rect().position if _tap_catcher != null else Vector2.ZERO
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		var pos := origin + t.position
		if t.pressed:
			_touches[t.index] = pos
			_touch_start[t.index] = [pos, Time.get_ticks_msec()]
			if _touches.size() >= 2:
				_gesture_used = true
				_start_pinch()
		else:
			var start = _touch_start.get(t.index)
			_touches.erase(t.index)
			_touch_start.erase(t.index)
			if _touches.size() == 1:
				_start_pinch() # one finger left: keep a later second finger working from here
			if _touches.is_empty():
				if not _gesture_used and start != null and pos.distance_to(start[0]) <= TAP_SLOP_PX \
						and Time.get_ticks_msec() - int(start[1]) <= TAP_MAX_MS:
					world_tapped.emit(start[0])
				_gesture_used = false
		accept_event()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if not _touches.has(d.index):
			return
		_touches[d.index] = origin + d.position
		var start = _touch_start.get(d.index)
		if start != null and _touches[d.index].distance_to(start[0]) > TAP_SLOP_PX:
			_gesture_used = true
		if _touches.size() >= 2:
			_update_pinch()
		accept_event()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return # a touch, already handled above
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			world_tapped.emit(mb.global_position)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			camera_zoom_requested.emit(-1.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			camera_zoom_requested.emit(1.0)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_right_dragging = mb.pressed
	elif event is InputEventMouseMotion and _right_dragging:
		var mm := event as InputEventMouseMotion
		if mm.device != InputEvent.DEVICE_ID_EMULATION:
			camera_orbit_requested.emit(-mm.relative.x * 0.4)


func _two_touches() -> Array:
	var keys := _touches.keys()
	keys.sort()
	return [_touches[keys[0]], _touches[keys[1]]]


func _start_pinch() -> void:
	if _touches.size() < 2:
		return
	var p := _two_touches()
	_pinch_dist = (p[0] as Vector2).distance_to(p[1])
	_pinch_angle = ((p[1] as Vector2) - (p[0] as Vector2)).angle()


func _update_pinch() -> void:
	var p := _two_touches()
	var dist := (p[0] as Vector2).distance_to(p[1])
	var angle := ((p[1] as Vector2) - (p[0] as Vector2)).angle()
	var dz := (_pinch_dist - dist) * PINCH_ZOOM_PER_PX # fingers apart = closer
	if absf(dz) > 0.001:
		camera_zoom_requested.emit(dz)
	var da := rad_to_deg(wrapf(angle - _pinch_angle, -PI, PI))
	if absf(da) > 0.01:
		camera_orbit_requested.emit(-da) # the map turns with the fingers
	_pinch_dist = dist
	_pinch_angle = angle


func _on_joystick_dir(dir: Vector2) -> void:
	_stick_dir = dir
	if dir != Vector2.ZERO:
		joystick_move_step.emit(_stick_dir)


func _on_joystick_released() -> void:
	_stick_dir = Vector2.ZERO


func show_ground_target_prompt(skill_name: String) -> void:
	ground_banner_label.text = "Tap a map tile to cast %s" % skill_name
	ground_banner.visible = true


func hide_ground_target_prompt() -> void:
	ground_banner.visible = false


func show_toast(message: String, is_error: bool = false) -> void:
	toast_label.text = message
	toast_label.modulate = Color(1.0, 0.50, 0.48) if is_error else RopsTheme.COL_GOLD_BRIGHT
	toast_panel.visible = true
	_toast_timer = 3.2


func show_reconnect_prompt(reason: String) -> void:
	reconnect_reason_label.text = reason
	reconnect_btn.visible = true
	reconnect_overlay.visible = true


## Automatic reconnect in progress: the panel shows the progress and only Log Out (to stop trying).
func show_reconnecting(text: String) -> void:
	reconnect_reason_label.text = text
	reconnect_btn.visible = false
	reconnect_overlay.visible = true


func hide_reconnecting() -> void:
	reconnect_overlay.visible = false
	reconnect_btn.visible = true


## Landscape phones put the notch / camera cut-out on the left or right edge.
## Shift edge-anchored clusters inward by the display's unsafe inset so nothing
## sits under it, whichever way the phone is turned.
var _edge_base: Dictionary = {}

func _capture_edge_offsets() -> void:
	for n in [$TopLeftCluster, $JoystickAnchor, $MenuBar, $TopRightCluster, $RightControlsAnchor]:
		var c := n as Control
		_edge_base[c] = Vector2(c.offset_left, c.offset_right)


func _apply_safe_area() -> void:
	var win := DisplayServer.window_get_size()
	if win.x <= 0 or win.y <= 0:
		return
	var safe := DisplayServer.get_display_safe_area()
	var px_to_ui := get_viewport_rect().size.x / float(win.x)
	var left := maxf(float(safe.position.x), 0.0) * px_to_ui
	var right := maxf(float(win.x - safe.end.x), 0.0) * px_to_ui
	if safe.size.x <= 0:
		left = 0.0
		right = 0.0
	for c in _edge_base:
		var base: Vector2 = _edge_base[c]
		var shift := left if (c == $TopLeftCluster or c == $JoystickAnchor) else -right
		c.offset_left = base.x + shift
		c.offset_right = base.y + shift


func _apply_theme() -> void:
	RopsTheme.style_hud_panel(status_card)
	level_badge.add_theme_stylebox_override("panel", RopsTheme.make_circle_button_style(RopsTheme.COL_PRIMARY_BTN, RopsTheme.COL_GOLD_BRIGHT, 3))
	RopsTheme.outline_label(level_badge_label, RopsTheme.COL_GOLD_BRIGHT, 4)
	RopsTheme.outline_label(name_label, RopsTheme.COL_GOLD_BRIGHT, 4)
	RopsTheme.outline_label(map_coord_label, Color(0.86, 0.80, 0.68), 3)
	RopsTheme.style_progress_bar(hp_bar, RopsTheme.COL_HP_FILL)
	RopsTheme.style_progress_bar(sp_bar, RopsTheme.COL_SP_FILL)

	RopsTheme.style_hud_pill_button(menu_button)
	RopsTheme.style_hud_pill_button(skills_button)
	RopsTheme.style_hud_pill_button(cam_reset_button)
	RopsTheme.style_hud_pill_button(disconnect_button)

	RopsTheme.style_hud_panel(telemetry_panel)
	RopsTheme.style_hud_panel(map_badge)
	RopsTheme.style_circle_action_button(zoom_in_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(zoom_out_btn, RopsTheme.COL_HEADER_BG)

	RopsTheme.style_circle_action_button(orbit_left_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(orbit_right_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(primary_action_btn, RopsTheme.COL_PRIMARY_BTN, RopsTheme.COL_GOLD_BRIGHT)
	for b in _hotbar_buttons:
		RopsTheme.style_circle_action_button(b, RopsTheme.COL_HUD_BG, RopsTheme.COL_BRONZE_DARK)

	RopsTheme.style_hud_panel(ground_banner)
	RopsTheme.style_hud_pill_button(ground_cancel_btn)
	RopsTheme.style_hud_panel(toast_panel)
	RopsTheme.style_parchment_panel(reconnect_panel)
	RopsTheme.style_primary_button(reconnect_btn, 6)
	RopsTheme.style_secondary_button(logout_btn, 6)
