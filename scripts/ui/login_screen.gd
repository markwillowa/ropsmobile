class_name LoginScreen
extends Control
## Scenic fantasy login screen with compact settings drawer and server select modal.
## Remember username persists only non-secret host/port/username preferences, never passwords.

signal login_requested(host: String, port: int, username: String, password: String)
signal server_selected(server_index: int)
signal server_select_cancelled()

const PREFS_PATH := "user://client_prefs.cfg"

var _host: String = "52.63.183.124"
var _port: int = 6900
var _profile: ProtocolProfile = null
var _servers: Array = []
var _selected_server_idx: int = 0

@onready var settings_btn: Button = $TopLeftBar/SettingsButton
@onready var status_pill: Label = $TopRightPanel/Margin/FpsLabel
@onready var card_panel: PanelContainer = $CenterBox/LoginCard
@onready var user_input: LineEdit = $CenterBox/LoginCard/Margin/VBox/UserInput
@onready var pass_input: LineEdit = $CenterBox/LoginCard/Margin/VBox/PassInput
@onready var remember_check: CheckBox = $CenterBox/LoginCard/Margin/VBox/RememberCheck
@onready var connect_button: Button = $CenterBox/LoginCard/Margin/VBox/ButtonRow/ConnectButton
@onready var exit_button: Button = $CenterBox/LoginCard/Margin/VBox/ButtonRow/ExitButton
@onready var status_label: Label = $CenterBox/StatusLabel
@onready var card_header: Label = $CenterBox/LoginCard/Margin/VBox/CardHeader
@onready var super_title: Label = $TitleBox/SuperTitle
@onready var main_title: Label = $TitleBox/MainTitle
@onready var tagline: Label = $TitleBox/Tagline

@onready var settings_overlay: Control = $SettingsOverlay
@onready var settings_panel: PanelContainer = $SettingsOverlay/CenterContainer/SettingsPanel
@onready var host_input: LineEdit = $SettingsOverlay/CenterContainer/SettingsPanel/Margin/VBox/Form/HostInput
@onready var port_input: LineEdit = $SettingsOverlay/CenterContainer/SettingsPanel/Margin/VBox/Form/PortInput
@onready var profile_info_label: Label = $SettingsOverlay/CenterContainer/SettingsPanel/Margin/VBox/ProfileInfoLabel
@onready var settings_save_btn: Button = $SettingsOverlay/CenterContainer/SettingsPanel/Margin/VBox/Buttons/SaveButton
@onready var settings_close_btn: Button = $SettingsOverlay/CenterContainer/SettingsPanel/Margin/VBox/Buttons/CloseButton

@onready var server_overlay: Control = $ServerSelectOverlay
@onready var server_panel: PanelContainer = $ServerSelectOverlay/CenterContainer/ServerPanel
@onready var server_list: VBoxContainer = $ServerSelectOverlay/CenterContainer/ServerPanel/VBox/Body/Margin/VBox/Scroll/ServerList
@onready var server_ok_btn: Button = $ServerSelectOverlay/CenterContainer/ServerPanel/VBox/Body/Margin/VBox/Buttons/OkButton
@onready var server_cancel_btn: Button = $ServerSelectOverlay/CenterContainer/ServerPanel/VBox/Body/Margin/VBox/Buttons/CancelButton


func _ready() -> void:
	_apply_theme()
	pass_input.secret = true
	settings_overlay.visible = false
	server_overlay.visible = false
	# The server list takes the login card's place (same spot, same width) instead of opening
	# over it: after logging in the card is hidden and the list is shown where it was.
	server_panel.get_parent().remove_child(server_panel)
	$CenterBox.add_child(server_panel)
	$CenterBox.move_child(server_panel, card_panel.get_index() + 1)
	server_panel.visible = false

	# The server address now comes only from config/local_server.cfg (README 3), so there is no
	# in-app server setting any more.
	settings_btn.visible = false
	settings_save_btn.pressed.connect(_save_settings)
	settings_close_btn.pressed.connect(func(): settings_overlay.visible = false)
	connect_button.pressed.connect(_on_connect_pressed)
	exit_button.pressed.connect(func(): get_tree().quit())
	server_ok_btn.pressed.connect(_on_server_ok)
	server_cancel_btn.pressed.connect(_on_server_cancel)
	_load_prefs()


func _process(_delta: float) -> void:
	if status_pill != null and visible:
		var pv := _profile.effective_packetver if _profile != null else 0
		status_pill.text = "%d FPS | PV %d" % [Engine.get_frames_per_second(), pv]


func set_defaults(host: String, port: int, profile: ProtocolProfile) -> void:
	_host = host
	_port = port
	_profile = profile
	_load_prefs()
	if host_input != null:
		host_input.text = _host
	if port_input != null:
		port_input.text = str(_port)
	if profile_info_label != null and _profile != null:
		var mode := "Pre-Renewal" if _profile.is_pre_renewal else "Renewal"
		var obf := "ON" if _profile.obfuscation_enabled else "OFF"
		var tag := "VERIFIED" if _profile.is_verified_against_user_server else "CLONE TARGET"
		profile_info_label.text = "Revision: %s\nPACKETVER: %d (%s) | Obfuscation: %s [%s]" % [
			_profile.pinned_rathena_revision.left(12),
			_profile.effective_packetver,
			mode,
			obf,
			tag,
		]


func set_status(text: String, is_error: bool = false) -> void:
	if status_label == null:
		return
	status_label.text = text
	status_label.modulate = Color(1.0, 0.35, 0.35) if is_error else Color(0.95, 0.94, 0.90)


func set_busy(busy: bool) -> void:
	if connect_button != null:
		connect_button.disabled = busy


func show_server_select(servers: Array) -> void:
	_servers = servers
	_selected_server_idx = 0
	for c in server_list.get_children():
		c.queue_free()

	for i in range(servers.size()):
		var srv: Dictionary = servers[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 42)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s  (%d online)" % [str(srv.get("name", "Server")), int(srv.get("users", 0))]
		btn.pressed.connect(_on_server_row_tapped.bind(i))
		server_list.add_child(btn)

	_refresh_server_row_highlight()
	server_ok_btn.disabled = servers.is_empty()
	settings_overlay.visible = false
	card_panel.visible = false
	server_panel.visible = true


## Puts the login card back (server chosen, cancelled, or back to login).
func hide_server_select() -> void:
	server_panel.visible = false
	card_panel.visible = true


func _on_server_row_tapped(idx: int) -> void:
	_selected_server_idx = idx
	_refresh_server_row_highlight()


func _refresh_server_row_highlight() -> void:
	var idx := 0
	for child in server_list.get_children():
		if child is Button:
			var b := child as Button
			if idx == _selected_server_idx:
				RopsTheme.style_primary_button(b, 4)
			else:
				RopsTheme.style_secondary_button(b, 4)
			idx += 1


func _on_server_ok() -> void:
	server_ok_btn.disabled = true # one tap only; the next screen replaces this one
	server_selected.emit(_selected_server_idx)


func _on_server_cancel() -> void:
	hide_server_select()
	set_busy(false)
	server_select_cancelled.emit()


func _open_settings() -> void:
	host_input.text = _host
	port_input.text = str(_port)
	settings_overlay.visible = true


func _save_settings() -> void:
	var h := host_input.text.strip_edges()
	var p := int(port_input.text.strip_edges())
	if not h.is_empty():
		_host = h
	if p > 0:
		_port = p
	_save_prefs()
	settings_overlay.visible = false
	set_status("Endpoint set to %s:%d" % [_host, _port], false)


func _on_connect_pressed() -> void:
	var username := user_input.text.strip_edges()
	var password := pass_input.text
	pass_input.text = "" # Clear password input immediately
	_save_prefs()
	login_requested.emit(_host, _port, username, password)


func _save_prefs() -> void:
	var cfg := ConfigFile.new()
	var rem := remember_check.button_pressed if remember_check != null else false
	cfg.set_value("login", "remember_id", rem)
	cfg.set_value("login", "saved_id", user_input.text.strip_edges() if rem else "")
	cfg.save(PREFS_PATH)


func _load_prefs() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PREFS_PATH) != OK:
		return
	# Older builds saved a server address here from the Settings panel. It is ignored now, so
	# config/local_server.cfg is always what the app connects to.
	var rem := bool(cfg.get_value("login", "remember_id", false))
	if remember_check != null:
		remember_check.button_pressed = rem
	if rem and user_input != null and user_input.text.is_empty():
		user_input.text = str(cfg.get_value("login", "saved_id", ""))


func _apply_theme() -> void:
	RopsTheme.style_title_label(super_title, 26, Color(0.86, 0.30, 0.20))
	RopsTheme.style_title_label(main_title, 64)
	RopsTheme.style_title_label(tagline, 20, RopsTheme.COL_TEXT_LIGHT)
	RopsTheme.style_title_label(card_header, 24, RopsTheme.COL_INK_DARK)
	card_header.add_theme_constant_override("outline_size", 0)
	card_header.add_theme_constant_override("shadow_offset_y", 0)
	RopsTheme.outline_label(status_label, RopsTheme.COL_TEXT_LIGHT, 4)
	RopsTheme.style_hud_panel($TopRightPanel)
	RopsTheme.style_hud_pill_button(settings_btn)
	RopsTheme.style_parchment_panel(card_panel)
	RopsTheme.style_parchment_input(user_input)
	RopsTheme.style_parchment_input(pass_input)
	RopsTheme.style_primary_button(connect_button, 6)
	RopsTheme.style_secondary_button(exit_button, 6)

	RopsTheme.style_parchment_panel(settings_panel)
	RopsTheme.style_parchment_input(host_input)
	RopsTheme.style_parchment_input(port_input)
	RopsTheme.style_primary_button(settings_save_btn, 6)
	RopsTheme.style_secondary_button(settings_close_btn, 6)

	RopsTheme.style_parchment_panel(server_panel)
	RopsTheme.style_primary_button(server_ok_btn, 5)
	RopsTheme.style_secondary_button(server_cancel_btn, 5)


static func _is_loopback(h: String) -> bool:
	var host := h.strip_edges().to_lower()
	return host == "localhost" or host == "::1" or host.begins_with("127.")
