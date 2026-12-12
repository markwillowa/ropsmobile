class_name GameHUD
extends Control
## Mobile game HUD: status card and round menu buttons (top left), minimap (top right),
## thumbstick and chat box (bottom left), and bottom right the attack button inside a fan
## of 6 skill buttons (a switch flips them between slots 1-6 and 7-12) with two potion quick slots, plus the reconnect modal.

signal skills_pressed()
signal menu_pressed()
## Log Out (from Settings or the reconnect panel): back to the login screen.
signal disconnect_pressed()
## Character Select (from Settings).
signal character_select_pressed()
signal reconnect_pressed()
signal hotbar_skill_triggered(skill_id: int)
signal attack_pressed()
signal potion_slot_pressed(slot_index: int)
signal chat_submitted(text: String)
signal ground_target_cancelled()
signal joystick_move_step(stick_dir: Vector2)
signal camera_orbit_requested(delta_deg: float)
signal camera_zoom_requested(delta_dist: float)
signal camera_reset_requested()
## Emitted for a tap on open ground, i.e. one no HUD control took (viewport coordinates).
signal world_tapped(screen_pos: Vector2)


var _session: GameSession = null
var _hotbar_buttons: Array[Button] = []
var _potion_buttons: Array[Button] = []
## Which six skill slots the fan shows: page 0 = slots 1-6, page 1 = slots 7-12.
var _skill_page: int = 0
var skill_switch_btn: Button = null
var attack_btn: Button = null
var chat_log_label: RichTextLabel = null
var chat_input: LineEdit = null
var chat_send_btn: Button = null
var _chat_lines: Array[String] = []
var _toast_timer: float = 0.0
var _stick_dir := Vector2.ZERO
var _ping_ms: int = 0
var _camera_yaw_deg: float = 0.0
var _last_cell := Vector2i(156, 191)
var npc_dialog: NpcDialog = null
var settings_panel: SettingsPanel = null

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
	_build_action_fan()
	_build_chat_box()
	_build_npc_dialog()
	_build_settings_panel()
	_add_world_tap_catcher()
	_apply_theme()
	_capture_edge_offsets()
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)

	menu_button.pressed.connect(func(): menu_pressed.emit())
	skills_button.pressed.connect(func(): skills_pressed.emit())
	cam_reset_button.pressed.connect(func(): camera_reset_requested.emit())
	# The old Exit button opens Settings (character details, Character Select, Log Out).
	disconnect_button.pressed.connect(func(): settings_panel.open())
	zoom_in_btn.pressed.connect(func(): minimap_widget.zoom_in())
	zoom_out_btn.pressed.connect(func(): minimap_widget.zoom_out())
	attack_btn.pressed.connect(func(): attack_pressed.emit())
	for i in range(_potion_buttons.size()):
		_potion_buttons[i].pressed.connect(func(): potion_slot_pressed.emit(i))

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

	move_child(toast_panel, -1) # toasts show above Settings and the NPC dialog
	ground_banner.visible = false
	toast_panel.visible = false
	reconnect_overlay.visible = false
	update_potion_slots([], [])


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
	if not _session.potion_slots_updated.is_connected(_refresh_potions):
		_session.potion_slots_updated.connect(_refresh_potions)
	if not _session.inventory_updated.is_connected(_refresh_potions):
		_session.inventory_updated.connect(_refresh_potions)
	if not _session.chat_received.is_connected(add_chat_line):
		_session.chat_received.connect(add_chat_line)
	npc_dialog.bind_session(_session)
	settings_panel.bind_session(_session)
	if not _session.character_select_refused.is_connected(_on_char_select_refused):
		_session.character_select_refused.connect(_on_char_select_refused)


func _on_char_select_refused(message: String) -> void:
	settings_panel.char_select_refused()
	show_toast(message, true)


## Settings sits above every other HUD control (added last).
func _build_settings_panel() -> void:
	settings_panel = SettingsPanel.new()
	settings_panel.name = "SettingsPanel"
	add_child(settings_panel)
	settings_panel.character_select_requested.connect(func(): character_select_pressed.emit())
	settings_panel.logout_requested.connect(func(): disconnect_pressed.emit())


## The NPC talk window: centred at the bottom, above the chat and the action buttons.
func _build_npc_dialog() -> void:
	npc_dialog = NpcDialog.new()
	npc_dialog.name = "NpcDialog"
	add_child(npc_dialog)
	npc_dialog.anchor_left = 0.5
	npc_dialog.anchor_right = 0.5
	npc_dialog.anchor_top = 1.0
	npc_dialog.anchor_bottom = 1.0
	npc_dialog.offset_left = -300.0
	npc_dialog.offset_right = 300.0
	npc_dialog.offset_top = -330.0
	npc_dialog.offset_bottom = -24.0
	npc_dialog.grow_horizontal = Control.GROW_DIRECTION_BOTH
	npc_dialog.grow_vertical = Control.GROW_DIRECTION_BEGIN


func _refresh_potions(_ignored: Array = []) -> void:
	if _session == null:
		return
	var counts: Array = []
	for item_id in _session.potion_slots:
		counts.append(_session.count_item(int(item_id)))
	update_potion_slots(_session.potion_slots, counts)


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
	var offset := _skill_page * SKILLS_PER_PAGE
	for i in range(_hotbar_buttons.size()):
		var sid := int(slots[offset + i]) if offset + i < slots.size() else 0
		var btn := _hotbar_buttons[i]
		if sid <= 0 or _session == null:
			btn.text = "+"
			btn.disabled = false
			RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HUD_BG, Color(RopsTheme.COL_GOLD_BORDER, 0.45))
			continue
		var sk := _session.get_skill(sid)
		if sk.is_empty():
			btn.text = "#%d" % sid
			btn.disabled = false
			continue
		btn.text = "%s\n%d" % [str(sk["short"]), int(sk["level"])]
		btn.disabled = int(sk["level"]) <= 0
		RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HEADER_BG, RopsTheme.COL_ACCENT)


## Potion quick slots: item_ids[i] (0 = empty) and how many are left.
func update_potion_slots(item_ids: Array, counts: Array) -> void:
	for i in range(_potion_buttons.size()):
		var btn := _potion_buttons[i]
		var item_id := int(item_ids[i]) if i < item_ids.size() else 0
		if item_id <= 0:
			btn.text = "+"
			btn.disabled = false
			RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HUD_BG, Color(RopsTheme.COL_GOLD_BORDER, 0.45))
			continue
		var n := int(counts[i]) if i < counts.size() else 0
		btn.text = "%s\n%d" % [ItemCatalog.item_name(item_id).substr(0, 6), n]
		btn.disabled = n <= 0
		RopsTheme.style_circle_action_button(btn, Color(0.30, 0.08, 0.10, 0.80), Color(1.0, 0.55, 0.55, 0.8))


## Bottom-right cluster. Positions are relative to the attack button's centre. Six skill
## buttons sit on two rings (radius 120 / 192) of three, at left, diagonal and straight up;
## the switch button flips them between slots 1-6 and 7-12.
const ATTACK_SIZE := 124.0
const SKILL_SIZE := 62.0
const POTION_SIZE := 54.0
const SWITCH_SIZE := 46.0
const RING_RADII := [120.0, 192.0]
const SKILLS_PER_PAGE := 6
const ACTION_ANCHOR_SIZE := Vector2(480, 480)


func _build_action_fan() -> void:
	var anchor := $RightControlsAnchor as Control
	var center := ACTION_ANCHOR_SIZE - Vector2(ATTACK_SIZE * 0.5 + 6.0, ATTACK_SIZE * 0.5 + 6.0)
	attack_btn = _make_round_button(anchor, "AttackButton", "", ATTACK_SIZE, center, 17)
	attack_btn.tooltip_text = "Attack"
	_add_sword_icon(attack_btn)
	_hotbar_buttons.clear()
	for ring in range(RING_RADII.size()):
		for k in range(3):
			var ang := deg_to_rad(180.0 + 45.0 * k)
			var pos: Vector2 = center + Vector2(cos(ang), sin(ang)) * float(RING_RADII[ring])
			_hotbar_buttons.append(_make_round_button(anchor, "SkillSlot%d" % (ring * 3 + k + 1), "+", SKILL_SIZE, pos, 11))
	skill_switch_btn = _make_round_button(anchor, "SkillSwitch", "", SWITCH_SIZE, center + Vector2(-262.0, 34.0), 11)
	skill_switch_btn.pressed.connect(_on_skill_switch_pressed)
	_potion_buttons.clear()
	for i in range(GameSession.POTION_SLOTS):
		var pos := center + Vector2(-330.0 - 62.0 * i, 34.0)
		_potion_buttons.append(_make_round_button(anchor, "PotionSlot%d" % (i + 1), "+", POTION_SIZE, pos, 11))
	_refresh_switch_label()


func _on_skill_switch_pressed() -> void:
	_skill_page = 1 - _skill_page
	_refresh_switch_label()
	update_hotbar(_session.hotbar_slots if _session != null else [])


func _refresh_switch_label() -> void:
	if skill_switch_btn != null:
		skill_switch_btn.text = "%d-%d" % [_skill_page * SKILLS_PER_PAGE + 1, (_skill_page + 1) * SKILLS_PER_PAGE]


## Attack icon: "Crossed swords" by Lorc (game-icons.net, CC BY 3.0), in assets/ui/icons/attack.svg. The SVG is rendered at run time
## (Image.load_svg_from_string), so it needs no import step and stays sharp at any button size.
const ATTACK_ICON_PATH := "res://assets/ui/icons/attack.svg"
## Width of the SVG's viewBox, and how much of the button's width the icon takes.
const ATTACK_ICON_VIEWBOX := 560.0
const ATTACK_ICON_FRACTION := 0.68


func _add_sword_icon(btn: Button) -> void:
	var f := FileAccess.open(ATTACK_ICON_PATH, FileAccess.READ)
	if f == null:
		btn.text = "ATK"
		return
	var img := Image.new()
	var px := btn.custom_minimum_size.x * ATTACK_ICON_FRACTION
	if img.load_svg_from_string(f.get_as_text(), px / ATTACK_ICON_VIEWBOX) != OK:
		btn.text = "ATK"
		return
	btn.icon = ImageTexture.create_from_image(img)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.expand_icon = false


func _make_round_button(parent: Control, node_name: String, text: String, diameter: float, center: Vector2, font_size: int) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.custom_minimum_size = Vector2(diameter, diameter)
	b.size = Vector2(diameter, diameter)
	b.position = center - Vector2(diameter, diameter) * 0.5
	b.clip_text = true
	b.add_theme_font_size_override("font_size", font_size)
	parent.add_child(b)
	return b


## Bottom-left chat: a see-through log of the last lines, and a round chat button that
## opens a text field with Send.
const CHAT_VISIBLE_LINES := 6
const CHAT_COLORS := {
	"self": "#d8ecff", "public": "#ffffff", "npc": "#9fe3a8",
	"broadcast": "#ffd56b", "broadcast2": "#ffd56b", "system": "#61bdff",
}


func _build_chat_box() -> void:
	var anchor := $ChatAnchor as Control
	var box := VBoxContainer.new()
	box.name = "ChatBox"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_END
	box.add_theme_constant_override("separation", 6)
	anchor.add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var log_panel := PanelContainer.new()
	log_panel.name = "ChatLogPanel"
	log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var sb := RopsTheme.make_panel_style(Color(0.0, 0.02, 0.06, 0.38), Color(1, 1, 1, 0.0), 10, 0)
	sb.shadow_size = 0
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	log_panel.add_theme_stylebox_override("panel", sb)
	box.add_child(log_panel)

	chat_log_label = RichTextLabel.new()
	chat_log_label.name = "ChatLog"
	chat_log_label.bbcode_enabled = true
	chat_log_label.scroll_active = false
	chat_log_label.scroll_following = true
	chat_log_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chat_log_label.add_theme_font_size_override("normal_font_size", 13)
	chat_log_label.add_theme_color_override("default_color", RopsTheme.COL_TEXT_LIGHT)
	chat_log_label.add_theme_color_override("font_outline_color", Color(0, 0.02, 0.06, 0.9))
	chat_log_label.add_theme_constant_override("outline_size", 3)
	log_panel.add_child(chat_log_label)

	var row := HBoxContainer.new()
	row.name = "ChatRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)

	chat_input = LineEdit.new()
	chat_input.name = "ChatInput"
	chat_input.placeholder_text = "Say something..."
	chat_input.max_length = RAthenaPackets.CHAT_TEXT_MAX
	chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chat_input.custom_minimum_size = Vector2(0, 44)
	row.add_child(chat_input)

	chat_send_btn = Button.new()
	chat_send_btn.name = "ChatSend"
	chat_send_btn.text = "Send"
	chat_send_btn.custom_minimum_size = Vector2(72, 44)
	row.add_child(chat_send_btn)
	_chat_row = row

	chat_send_btn.pressed.connect(_submit_chat)
	chat_input.text_submitted.connect(func(_t): _submit_chat())
	chat_input.focus_entered.connect(_refresh_chat_row_look)
	chat_input.focus_exited.connect(_refresh_chat_row_look)
	_refresh_chat_row_look()


## The text field and Send are always on screen. Until the field is tapped they are faded
## (CHAT_IDLE_ALPHA) so they don't stand out; typing in it brings them to full strength.
const CHAT_IDLE_ALPHA := 0.5
var _chat_row: Control = null

func _refresh_chat_row_look() -> void:
	if _chat_row != null and chat_input != null:
		_chat_row.modulate.a = 1.0 if chat_input.has_focus() else CHAT_IDLE_ALPHA


## Focuses the chat field (open) or lets go of it (closed), which also hides the phone keyboard.
func set_chat_input_open(open: bool) -> void:
	if open:
		chat_input.grab_focus()
	else:
		chat_input.release_focus()
	_refresh_chat_row_look()


func is_chat_active() -> bool:
	return chat_input != null and chat_input.has_focus()


func _submit_chat() -> void:
	var t := chat_input.text.strip_edges()
	chat_input.text = ""
	if not t.is_empty():
		chat_submitted.emit(t)
	set_chat_input_open(false)


func add_chat_line(kind: String, text: String) -> void:
	if chat_log_label == null:
		return
	var col: String = CHAT_COLORS.get(kind, "#ffffff")
	_chat_lines.append("[color=%s]%s[/color]" % [col, text.replace("[", "[lb]")])
	while _chat_lines.size() > CHAT_VISIBLE_LINES:
		_chat_lines.pop_front()
	chat_log_label.text = "\n".join(_chat_lines)


func _on_hotbar_slot_pressed(button_idx: int) -> void:
	var slot_idx := _skill_page * SKILLS_PER_PAGE + button_idx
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
	if is_chat_active() and ((event is InputEventScreenTouch and event.pressed) \
			or (event is InputEventMouseButton and event.pressed)):
		set_chat_input_open(false) # a tap outside the chat fades it back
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
	for n in [$TopLeftCluster, $JoystickAnchor, $MenuBar, $ChatAnchor, $TopRightCluster, $RightControlsAnchor]:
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
		var shift := left if (c == $TopLeftCluster or c == $JoystickAnchor or c == $MenuBar or c == $ChatAnchor) else -right
		c.offset_left = base.x + shift
		c.offset_right = base.y + shift


func _apply_theme() -> void:
	RopsTheme.style_hud_panel(status_card)
	level_badge.add_theme_stylebox_override("panel", RopsTheme.make_circle_button_style(RopsTheme.COL_HEADER_BG, RopsTheme.COL_GOLD_BRIGHT, 2))
	RopsTheme.outline_label(level_badge_label, RopsTheme.COL_GOLD_BRIGHT, 4)
	RopsTheme.outline_label(name_label, RopsTheme.COL_GOLD_BRIGHT, 4)
	RopsTheme.outline_label(map_coord_label, RopsTheme.COL_INK_MUTED, 3)
	RopsTheme.style_progress_bar(hp_bar, RopsTheme.COL_HP_FILL)
	RopsTheme.style_progress_bar(sp_bar, RopsTheme.COL_SP_FILL)

	for btn in [menu_button, skills_button, cam_reset_button, disconnect_button]:
		RopsTheme.style_circle_action_button(btn, RopsTheme.COL_HUD_BG)

	RopsTheme.style_hud_panel(telemetry_panel)
	RopsTheme.style_hud_panel(map_badge)
	RopsTheme.style_circle_action_button(zoom_in_btn, RopsTheme.COL_HUD_BG)
	RopsTheme.style_circle_action_button(zoom_out_btn, RopsTheme.COL_HUD_BG)

	RopsTheme.style_circle_action_button(attack_btn, Color(RopsTheme.COL_HEADER_BG, 0.85), RopsTheme.COL_ACCENT)
	attack_btn.add_theme_stylebox_override("normal", _attack_style())
	for b in _hotbar_buttons:
		RopsTheme.style_circle_action_button(b, RopsTheme.COL_HUD_BG, Color(RopsTheme.COL_GOLD_BORDER, 0.45))
	RopsTheme.style_circle_action_button(skill_switch_btn, RopsTheme.COL_HEADER_BG, RopsTheme.COL_ACCENT)
	RopsTheme.style_primary_button(chat_send_btn, 8)

	RopsTheme.style_hud_panel(ground_banner)
	RopsTheme.style_hud_pill_button(ground_cancel_btn)
	RopsTheme.style_hud_panel(toast_panel)
	RopsTheme.style_parchment_panel(reconnect_panel)
	RopsTheme.style_primary_button(reconnect_btn, 6)
	RopsTheme.style_secondary_button(logout_btn, 6)


## Attack button: navy glass with a thick ice-blue rim and a soft blue glow, the one control meant
## to stand out (no red: it reads as an error colour).
func _attack_style() -> StyleBoxFlat:
	var sb := RopsTheme.make_circle_button_style(Color(RopsTheme.COL_HEADER_BG, 0.85), RopsTheme.COL_ACCENT, 3)
	sb.shadow_color = Color(RopsTheme.COL_ACCENT, 0.40)
	sb.shadow_size = 10
	return sb
