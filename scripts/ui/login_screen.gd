class_name LoginScreen
extends Control
## Login screen for private rAthena test endpoint.
## Displays pinned compatibility status and warns if server target is not yet pinned.

signal login_requested(host: String, port: int, username: String, password: String)

@onready var host_input: LineEdit = $CenterContainer/Panel/Margin/VBox/FormGrid/HostInput
@onready var port_input: LineEdit = $CenterContainer/Panel/Margin/VBox/FormGrid/PortInput
@onready var user_input: LineEdit = $CenterContainer/Panel/Margin/VBox/FormGrid/UserInput
@onready var pass_input: LineEdit = $CenterContainer/Panel/Margin/VBox/FormGrid/PassInput
@onready var profile_label: Label = $CenterContainer/Panel/Margin/VBox/ProfileInfoLabel
@onready var status_label: Label = $CenterContainer/Panel/Margin/VBox/StatusLabel
@onready var connect_button: Button = $CenterContainer/Panel/Margin/VBox/ConnectButton


func _ready() -> void:
	connect_button.pressed.connect(_on_connect_pressed)
	pass_input.secret = true


func set_defaults(host: String, port: int, profile: ProtocolProfile) -> void:
	if host_input != null:
		host_input.text = host
	if port_input != null:
		port_input.text = str(port)
	if profile_label != null and profile != null:
		var mode := "Pre-Renewal" if profile.is_pre_renewal else "Renewal"
		var obf := "ON" if profile.obfuscation_enabled else "OFF"
		var verified_tag := "VERIFIED" if profile.is_verified_against_user_server else "UNPINNED/UNVERIFIED"
		profile_label.text = "Target: %s | PACKETVER: %d (%s) | Obfuscation: %s [%s]" % [
			profile.pinned_rathena_revision,
			profile.effective_packetver,
			mode,
			obf,
			verified_tag,
		]


func set_status(text: String, is_error: bool = false) -> void:
	if status_label == null:
		return
	status_label.text = text
	status_label.modulate = Color(1.0, 0.45, 0.45) if is_error else Color(0.82, 0.90, 1.0)


func set_busy(busy: bool) -> void:
	if connect_button != null:
		connect_button.disabled = busy


func _on_connect_pressed() -> void:
	var host := host_input.text.strip_edges()
	var port := int(port_input.text.strip_edges())
	var username := user_input.text.strip_edges()
	var password := pass_input.text
	pass_input.text = "" # Clear password input immediately
	login_requested.emit(host, port, username, password)
