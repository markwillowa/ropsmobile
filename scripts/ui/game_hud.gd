class_name GameHUD
extends Control
## Classic compact RO mobile HUD with character status, Skills button,
## 6-slot touch hotbar, ground-target prompt, cast feedback, and reconnect modal.

signal skills_pressed()
signal disconnect_pressed()
signal reconnect_pressed()
signal hotbar_skill_triggered(skill_id: int)
signal ground_target_cancelled()

var _session: GameSession = null
var _hotbar_buttons: Array[Button] = []
var _toast_timer: float = 0.0

@onready var name_label: Label = $TopLeftPanel/Margin/VBox/NameLabel
@onready var hp_bar: ProgressBar = $TopLeftPanel/Margin/VBox/HPBar
@onready var hp_label: Label = $TopLeftPanel/Margin/VBox/HPBar/HPLabel
@onready var sp_bar: ProgressBar = $TopLeftPanel/Margin/VBox/SPBar
@onready var sp_label: Label = $TopLeftPanel/Margin/VBox/SPBar/SPLabel
@onready var map_coord_label: Label = $TopLeftPanel/Margin/VBox/MapCoordLabel

@onready var skills_button: Button = $TopRightRow/SkillsButton
@onready var disconnect_button: Button = $TopRightRow/DisconnectButton

@onready var hotbar_row: HBoxContainer = $BottomHotbarPanel/Margin/HotbarRow
@onready var ground_banner: PanelContainer = $GroundTargetBanner
@onready var ground_banner_label: Label = $GroundTargetBanner/Margin/HBox/Label
@onready var ground_cancel_btn: Button = $GroundTargetBanner/Margin/HBox/CancelButton
@onready var toast_panel: PanelContainer = $ToastPanel
@onready var toast_label: Label = $ToastPanel/Margin/ToastLabel

@onready var reconnect_overlay: Control = $ReconnectOverlay
@onready var reconnect_reason_label: Label = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ReasonLabel
@onready var reconnect_btn: Button = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ButtonRow/ReconnectButton
@onready var logout_btn: Button = $ReconnectOverlay/CenterContainer/Panel/Margin/VBox/ButtonRow/BackToLoginButton


func _ready() -> void:
	skills_button.pressed.connect(func(): skills_pressed.emit())
	disconnect_button.pressed.connect(func(): disconnect_pressed.emit())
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
	_build_hotbar()
	ground_banner.visible = false
	toast_panel.visible = false
	reconnect_overlay.visible = false


func bind_session(game_session: GameSession) -> void:
	_session = game_session
	if not _session.player_stats_updated.is_connected(update_stats):
		_session.player_stats_updated.connect(update_stats)
	if not _session.map_entered.is_connected(func(m, p): update_map_coords(m, p)):
		_session.map_entered.connect(func(m, p): update_map_coords(m, p))
	if not _session.player_move_confirmed.is_connected(func(_s, dst, _t):
		if _session != null:
			update_map_coords(_session.current_map, dst)
	):
		_session.player_move_confirmed.connect(func(_s, dst, _t):
			if _session != null:
				update_map_coords(_session.current_map, dst)
		)
	if not _session.player_position_corrected.is_connected(func(pos):
		if _session != null:
			update_map_coords(_session.current_map, pos)
	):
		_session.player_position_corrected.connect(func(pos):
			if _session != null:
				update_map_coords(_session.current_map, pos)
		)
	if not _session.hotbar_updated.is_connected(update_hotbar):
		_session.hotbar_updated.connect(update_hotbar)
	if not _session.skills_updated.is_connected(func(_sk, _pts):
		if _session != null:
			update_hotbar(_session.hotbar_slots)
	):
		_session.skills_updated.connect(func(_sk, _pts):
			if _session != null:
				update_hotbar(_session.hotbar_slots)
		)


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and toast_panel != null:
			toast_panel.visible = false


func update_stats(stats: Dictionary) -> void:
	var cname := str(stats.get("name", "Adventurer"))
	var blv := int(stats.get("base_level", 1))
	var jlv := int(stats.get("job_level", 1))
	name_label.text = "%s  Lv.%d / %d" % [cname, blv, jlv]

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
	map_coord_label.text = "%s (%d, %d)" % [map_name, pos.x, pos.y]


func update_hotbar(slots: Array) -> void:
	for i in range(mini(slots.size(), _hotbar_buttons.size())):
		var sid := int(slots[i])
		var btn := _hotbar_buttons[i]
		if sid <= 0 or _session == null:
			btn.text = "%d\nEmpty" % (i + 1)
			btn.disabled = true
			continue
		var sk := _session.get_skill(sid)
		if sk.is_empty():
			btn.text = "%d\n#%d" % [i + 1, sid]
			btn.disabled = true
			continue
		btn.text = "%d: %s\nLv.%d (%d)" % [i + 1, str(sk["short"]), int(sk["level"]), int(sk["sp"])]
		btn.disabled = int(sk["level"]) <= 0


func show_ground_target_prompt(skill_name: String) -> void:
	ground_banner_label.text = "Tap a map tile to cast %s" % skill_name
	ground_banner.visible = true


func hide_ground_target_prompt() -> void:
	ground_banner.visible = false


func show_toast(message: String, is_error: bool = false) -> void:
	toast_label.text = message
	toast_label.modulate = Color(1.0, 0.50, 0.48) if is_error else Color(0.85, 0.96, 1.0)
	toast_panel.visible = true
	_toast_timer = 3.2


func show_reconnect_prompt(reason: String) -> void:
	reconnect_reason_label.text = reason
	reconnect_overlay.visible = true


func _build_hotbar() -> void:
	for i in range(GameSession.HOTBAR_SIZE):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(88, 68)
		btn.text = "%d\nEmpty" % (i + 1)
		btn.disabled = true
		btn.mouse_filter = Control.MOUSE_FILTER_STOP
		btn.pressed.connect(_on_hotbar_slot_pressed.bind(i))
		hotbar_row.add_child(btn)
		_hotbar_buttons.append(btn)


func _on_hotbar_slot_pressed(slot_idx: int) -> void:
	if _session == null or slot_idx < 0 or slot_idx >= _session.hotbar_slots.size():
		return
	var sid := int(_session.hotbar_slots[slot_idx])
	if sid > 0:
		hotbar_skill_triggered.emit(sid)
