class_name NpcDialog
extends PanelContainer
## The NPC talk window, built in code: the NPC's name, the script text, and one of
## Next / Close, a list of menu choices, or a number / text box. Fed by GameSession.npc_dialog.
##
## Like the RO client, text keeps adding up until a "clear" (or a Next press, which clears on the
## next line); the window closes on "end".

const MAX_TEXT_HEIGHT := 190.0
const MENU_MAX_HEIGHT := 230.0

var _session: GameSession = null
var _clear_on_next_text := false
var _name_label: Label
var _text: RichTextLabel
var _text_scroll: ScrollContainer
var _menu_scroll: ScrollContainer
var _menu_box: VBoxContainer
var _input_row: HBoxContainer
var _input: LineEdit
var _input_is_number := false
var _button_row: HBoxContainer
var _next_btn: Button
var _close_btn: Button
var _cancel_btn: Button


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	RopsTheme.style_parchment_panel(self)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	margin.add_child(col)

	_name_label = Label.new()
	RopsTheme.outline_label(_name_label, RopsTheme.COL_GOLD_BRIGHT, 3)
	_name_label.add_theme_font_size_override("font_size", 16)
	col.add_child(_name_label)

	_text_scroll = ScrollContainer.new()
	_text_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_text_scroll.custom_minimum_size = Vector2(0, 60)
	col.add_child(_text_scroll)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.fit_content = true
	_text.scroll_active = false
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.add_theme_font_size_override("normal_font_size", 16)
	_text.add_theme_color_override("default_color", RopsTheme.COL_INK_DARK)
	_text_scroll.add_child(_text)

	_menu_scroll = ScrollContainer.new()
	_menu_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_menu_scroll.visible = false
	col.add_child(_menu_scroll)
	_menu_box = VBoxContainer.new()
	_menu_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_box.add_theme_constant_override("separation", 6)
	_menu_scroll.add_child(_menu_box)

	_input_row = HBoxContainer.new()
	_input_row.add_theme_constant_override("separation", 8)
	_input_row.visible = false
	col.add_child(_input_row)
	_input = LineEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.custom_minimum_size = Vector2(0, 44)
	RopsTheme.style_parchment_input(_input)
	_input_row.add_child(_input)
	var ok_btn := _make_button("OK", true)
	_input_row.add_child(ok_btn)
	ok_btn.pressed.connect(_submit_input)
	_input.text_submitted.connect(func(_t): _submit_input())

	_button_row = HBoxContainer.new()
	_button_row.alignment = BoxContainer.ALIGNMENT_END
	_button_row.add_theme_constant_override("separation", 8)
	col.add_child(_button_row)
	_cancel_btn = _make_button("Cancel", false)
	_next_btn = _make_button("Next", true)
	_close_btn = _make_button("Close", true)
	for b in [_cancel_btn, _next_btn, _close_btn]:
		_button_row.add_child(b)
	_next_btn.pressed.connect(_on_next)
	_close_btn.pressed.connect(_on_close)
	_cancel_btn.pressed.connect(_on_cancel)
	_set_mode("")


func bind_session(session: GameSession) -> void:
	_session = session
	if not _session.npc_dialog.is_connected(handle_event):
		_session.npc_dialog.connect(handle_event)


## One GameSession.npc_dialog event (also called directly by the tests).
func handle_event(ev: Dictionary) -> void:
	var kind := str(ev.get("type", ""))
	if kind == "end":
		_close_window()
		return
	if not visible:
		_open_for(int(ev.get("npc_id", 0)))
	match kind:
		"text":
			if _clear_on_next_text:
				_text.text = ""
				_clear_on_next_text = false
			_append_line(str(ev.get("text", "")))
			_set_mode("")
		"clear":
			_text.text = ""
		"next":
			_set_mode("next")
		"close":
			_set_mode("close")
		"menu":
			_show_menu(ev.get("options", []))
		"number", "string":
			_input_is_number = kind == "number"
			_input.text = ""
			_input.placeholder_text = "Enter a number" if _input_is_number else "Enter text"
			_input.max_length = 11 if _input_is_number else RAthenaPackets.NPC_INPUT_TEXT_MAX
			_set_mode("input")
			if is_inside_tree():
				_input.grab_focus()


## The text shown now, without BBCode (for tests and logs).
func shown_text() -> String:
	return _text.get_parsed_text()


func menu_labels() -> Array[String]:
	var out: Array[String] = []
	for b in _menu_box.get_children():
		if b is Button and b.visible:
			out.append((b as Button).text)
	return out


func mode() -> String:
	if _menu_scroll.visible:
		return "menu"
	if _input_row.visible:
		return "input"
	if _next_btn.visible:
		return "next"
	if _close_btn.visible:
		return "close"
	return ""


func _open_for(npc_id: int) -> void:
	_text.text = ""
	_clear_on_next_text = false
	var unit: Dictionary = _session.units.get(npc_id, {}) if _session != null else {}
	_name_label.text = display_name(str(unit.get("name", "")))
	_name_label.visible = not _name_label.text.is_empty()
	visible = true


## rAthena NPC names may carry a hidden part after '#' ("Kafra#prt1") or '::' ("Guard::g1").
static func display_name(raw: String) -> String:
	var n := raw
	var cut := n.find("#")
	if cut >= 0:
		n = n.substr(0, cut)
	cut = n.find("::")
	if cut >= 0:
		n = n.substr(0, cut)
	return n.strip_edges()


func _close_window() -> void:
	visible = false
	_set_mode("")
	_clear_menu()
	_text.text = ""
	_input.release_focus()


func _append_line(line: String) -> void:
	var bb := RAthenaPackets.npc_text_to_bbcode(line)
	_text.text = bb if _text.text.is_empty() else _text.text + "\n" + bb
	_text_scroll.custom_minimum_size.y = clampf(_text.get_content_height(), 60.0, MAX_TEXT_HEIGHT)
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_instance_valid(_text_scroll):
		_text_scroll.scroll_vertical = int(_text_scroll.get_v_scroll_bar().max_value)


func _set_mode(m: String) -> void:
	_next_btn.visible = m == "next"
	_close_btn.visible = m == "close" or m == "" # "": a script that ends without close() must not trap the player
	_cancel_btn.visible = m == "menu" or m == "input"
	_menu_scroll.visible = m == "menu"
	_input_row.visible = m == "input"
	_button_row.visible = _next_btn.visible or _close_btn.visible or _cancel_btn.visible


func _show_menu(options: Array) -> void:
	_clear_menu()
	for i in range(options.size()):
		var label := str(options[i])
		var b := _make_button(_strip_codes(label), false)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.visible = not label.strip_edges().is_empty() # empty entries still count for the index
		var choice := i + 1
		b.pressed.connect(func(): _choose(choice))
		_menu_box.add_child(b)
	_menu_scroll.custom_minimum_size.y = minf(float(options.size()) * 50.0, MENU_MAX_HEIGHT)
	_set_mode("menu")


## Menu buttons show plain text: the colour codes are dropped.
static func _strip_codes(text: String) -> String:
	var out := ""
	var i := 0
	while i < text.length():
		if text[i] == "^" and i + 7 <= text.length() and text.substr(i + 1, 6).is_valid_hex_number(false):
			i += 7
			continue
		out += text[i]
		i += 1
	return out


func _clear_menu() -> void:
	for c in _menu_box.get_children():
		_menu_box.remove_child(c)
		c.queue_free()


func _choose(choice: int) -> void:
	_clear_menu()
	_set_mode("")
	_clear_on_next_text = true
	if _session != null:
		_session.npc_choose(choice)


func _on_next() -> void:
	_set_mode("")
	_clear_on_next_text = true
	if _session != null:
		_session.npc_next()


func _on_close() -> void:
	if _session != null:
		_session.npc_close()
	else:
		_close_window()


func _on_cancel() -> void:
	if _session == null:
		_close_window()
		return
	if _menu_scroll.visible:
		_session.npc_cancel_menu()
	else:
		_session.npc_close()


func _submit_input() -> void:
	if _session == null or not _input_row.visible:
		return
	var t := _input.text.strip_edges()
	if _input_is_number:
		if not t.is_valid_int():
			return
		_session.npc_input_number(clampi(t.to_int(), -2147483648, 2147483647))
	else:
		_session.npc_input_text(t)
	_input.release_focus()
	_set_mode("")
	_clear_on_next_text = true


func _make_button(label: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = label
	b.custom_minimum_size = Vector2(96, 44)
	b.add_theme_font_size_override("font_size", 15)
	if primary:
		RopsTheme.style_primary_button(b, 6)
	else:
		RopsTheme.style_secondary_button(b, 6)
	return b
