class_name GameHUD
extends Control
## Mobile game HUD combining classic RO status, circular minimap, virtual thumbstick,
## radial skill hotbar arc, camera orbit/zoom controls, and reconnect modal.

signal skills_pressed()
signal disconnect_pressed()
signal reconnect_pressed()
signal hotbar_skill_triggered(skill_id: int)
signal ground_target_cancelled()
signal joystick_move_step(stick_dir: Vector2)
signal camera_orbit_requested(delta_deg: float)
signal camera_zoom_requested(delta_dist: float)
signal camera_reset_requested()

const JOYSTICK_STEP_INTERVAL := 0.18

var _session: GameSession = null
var _hotbar_buttons: Array[Button] = []
var _toast_timer: float = 0.0
var _stick_dir := Vector2.ZERO
var _stick_step_timer: float = 0.0
var _ping_ms: int = 0
var _camera_yaw_deg: float = 12.0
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

@onready var skills_button: Button = $TopLeftCluster/QuickMenuRow/SkillsButton
@onready var cam_reset_button: Button = $TopLeftCluster/QuickMenuRow/CamResetButton
@onready var disconnect_button: Button = $TopLeftCluster/QuickMenuRow/DisconnectButton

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
	_apply_theme()

	skills_button.pressed.connect(func(): skills_pressed.emit())
	cam_reset_button.pressed.connect(func(): camera_reset_requested.emit())
	disconnect_button.pressed.connect(func(): disconnect_pressed.emit())
	orbit_left_btn.pressed.connect(func(): camera_orbit_requested.emit(-22.5))
	orbit_right_btn.pressed.connect(func(): camera_orbit_requested.emit(22.5))
	zoom_in_btn.pressed.connect(func(): camera_zoom_requested.emit(-2.5))
	zoom_out_btn.pressed.connect(func(): camera_zoom_requested.emit(2.5))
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

	if _stick_dir.length() >= 0.16:
		_stick_step_timer -= delta
		if _stick_step_timer <= 0.0:
			_stick_step_timer = JOYSTICK_STEP_INTERVAL
			joystick_move_step.emit(_stick_dir)


func set_camera_yaw(yaw_deg: float) -> void:
	_camera_yaw_deg = yaw_deg
	if minimap_widget != null:
		minimap_widget.set_player_state(_last_cell, Vector2i(300, 300), _camera_yaw_deg)


func update_stats(stats: Dictionary) -> void:
	var cname := str(stats.get("name", "Adventurer"))
	var blv := int(stats.get("base_level", 1))
	var jlv := int(stats.get("job_level", 1))
	name_label.text = "%s" % cname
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
			RopsTheme.style_circle_action_button(btn, Color(0.06, 0.11, 0.14, 0.78), Color(0.55, 0.47, 0.28, 0.85))
			continue
		var sk := _session.get_skill(sid)
		if sk.is_empty():
			btn.text = "#%d" % sid
			btn.disabled = false
			continue
		btn.text = "%s\nLv%d\n%dSP" % [str(sk["short"]), int(sk["level"]), int(sk["sp"])]
		var can_cast := int(sk["level"]) > 0
		btn.disabled = not can_cast
		RopsTheme.style_circle_action_button(btn, RopsTheme.COL_PRIMARY_BTN, RopsTheme.COL_GOLD_BRIGHT)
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


func _on_joystick_dir(dir: Vector2) -> void:
	var was_zero := _stick_dir.length() < 0.16
	_stick_dir = dir
	if was_zero and dir.length() >= 0.16:
		_stick_step_timer = JOYSTICK_STEP_INTERVAL
		joystick_move_step.emit(_stick_dir)


func _on_joystick_released() -> void:
	_stick_dir = Vector2.ZERO
	_stick_step_timer = 0.0


func show_ground_target_prompt(skill_name: String) -> void:
	ground_banner_label.text = "Tap a map tile to cast %s" % skill_name
	ground_banner.visible = true


func hide_ground_target_prompt() -> void:
	ground_banner.visible = false


func show_toast(message: String, is_error: bool = false) -> void:
	toast_label.text = message
	toast_label.modulate = Color(1.0, 0.50, 0.48) if is_error else Color(0.88, 0.96, 0.92)
	toast_panel.visible = true
	_toast_timer = 3.2


func show_reconnect_prompt(reason: String) -> void:
	reconnect_reason_label.text = reason
	reconnect_overlay.visible = true


func _apply_theme() -> void:
	RopsTheme.style_hud_panel(status_card)
	level_badge.add_theme_stylebox_override("panel", RopsTheme.make_circle_button_style(RopsTheme.COL_PRIMARY_BTN, RopsTheme.COL_GOLD_BRIGHT, 2))
	RopsTheme.style_progress_bar(hp_bar, Color(0.19, 0.67, 0.36, 1.0))
	RopsTheme.style_progress_bar(sp_bar, Color(0.20, 0.49, 0.84, 1.0))

	RopsTheme.style_hud_pill_button(skills_button)
	RopsTheme.style_hud_pill_button(cam_reset_button)
	RopsTheme.style_hud_pill_button(disconnect_button)

	RopsTheme.style_hud_panel(telemetry_panel)
	RopsTheme.style_hud_panel(map_badge)
	RopsTheme.style_circle_action_button(zoom_in_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(zoom_out_btn, RopsTheme.COL_HEADER_BG)

	RopsTheme.style_circle_action_button(orbit_left_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(orbit_right_btn, RopsTheme.COL_HEADER_BG)
	RopsTheme.style_circle_action_button(primary_action_btn, Color(0.50, 0.35, 0.13, 0.94), RopsTheme.COL_GOLD_BRIGHT)
	for b in _hotbar_buttons:
		RopsTheme.style_circle_action_button(b, Color(0.06, 0.11, 0.14, 0.78), Color(0.55, 0.47, 0.28, 0.85))

	RopsTheme.style_hud_panel(ground_banner)
	RopsTheme.style_hud_pill_button(ground_cancel_btn)
	RopsTheme.style_hud_panel(toast_panel)
	RopsTheme.style_parchment_panel(reconnect_panel)
	RopsTheme.style_primary_button(reconnect_btn, 6)
	RopsTheme.style_secondary_button(logout_btn, 6)
