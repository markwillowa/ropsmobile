class_name SettingsPanel
extends Control
## In-game Settings: the character's details, then Character Select and Log Out.
## Opened from the HUD's Settings button (it replaced Exit). Built in code, full-screen dimmer
## with a centred window; a tap outside the window or on Close hides it.

signal character_select_requested()
signal logout_requested()

var _session: GameSession = null
var _rows: Dictionary = {}   # field -> value Label
var _char_select_btn: Button


func _ready() -> void:
	visible = false
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var dim := ColorRect.new()
	dim.color = Color(0, 0.01, 0.03, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(ev: InputEvent):
		if (ev is InputEventMouseButton and ev.pressed) or (ev is InputEventScreenTouch and ev.pressed):
			close())
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(420, 0)
	RopsTheme.style_parchment_panel(panel)
	center.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	panel.add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	margin.add_child(col)

	var title := Label.new()
	title.text = "Settings"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	RopsTheme.style_title_label(title, 24)
	col.add_child(title)

	var heading := Label.new()
	heading.text = "Character"
	RopsTheme.outline_label(heading, RopsTheme.COL_GOLD_BRIGHT, 3)
	col.add_child(heading)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 6)
	col.add_child(grid)
	for field in [["name", "Name"], ["job", "Job"], ["level", "Level"], ["hp", "HP"], ["sp", "SP"],
			["zeny", "Zeny"], ["map", "Map"]]:
		var key := Label.new()
		key.text = field[1]
		key.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)
		grid.add_child(key)
		var value := Label.new()
		value.add_theme_color_override("font_color", RopsTheme.COL_INK_DARK)
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(value)
		_rows[field[0]] = value

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(buttons)
	_char_select_btn = _button("Character Select", true)
	var logout_btn := _button("Log Out", false)
	var close_btn := _button("Close", false)
	for b in [_char_select_btn, logout_btn, close_btn]:
		buttons.add_child(b)
	_char_select_btn.pressed.connect(func():
		_char_select_btn.disabled = true # until the server answers (or the panel opens again)
		character_select_requested.emit())
	logout_btn.pressed.connect(func():
		close()
		logout_requested.emit())
	close_btn.pressed.connect(close)


func bind_session(session: GameSession) -> void:
	_session = session


func open() -> void:
	_char_select_btn.disabled = false
	refresh()
	visible = true


func close() -> void:
	visible = false


## Fills the character rows from the session (also used by the tests).
func refresh() -> void:
	if _session == null:
		return
	var st := _session.player_stats
	_rows["name"].text = str(st.get("name", ""))
	_rows["job"].text = JobCatalog.job_name(int(st.get("job", 0)))
	_rows["level"].text = "Base %d / Job %d" % [int(st.get("base_level", 1)), int(st.get("job_level", 1))]
	_rows["hp"].text = "%d / %d" % [int(st.get("hp", 0)), int(st.get("max_hp", 0))]
	_rows["sp"].text = "%d / %d" % [int(st.get("sp", 0)), int(st.get("max_sp", 0))]
	_rows["zeny"].text = _group_digits(int(st.get("zeny", 0)))
	var map_name := _session.current_map.get_basename()
	_rows["map"].text = "%s (%d, %d)" % [map_name, _session.confirmed_pos.x, _session.confirmed_pos.y] if not map_name.is_empty() else "-"


func row_text(field: String) -> String:
	return (_rows[field] as Label).text if _rows.has(field) else ""


## Re-enables Character Select after the server refused it.
func char_select_refused() -> void:
	_char_select_btn.disabled = false


static func _group_digits(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


func _button(label: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = label
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_size_override("font_size", 15)
	if primary:
		RopsTheme.style_primary_button(b, 6)
	else:
		RopsTheme.style_secondary_button(b, 6)
	return b
