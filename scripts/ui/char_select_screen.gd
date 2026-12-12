class_name CharSelectScreen
extends Control
## Framed RPG character slot grid & attribute inspector populated from HC_ACCEPT_ENTER.

signal character_selected(slot: int)
signal back_requested()
## sex: 0 = female, 1 = male (rAthena SEX_FEMALE / SEX_MALE).
signal create_character_requested(slot: int, char_name: String, hair_style: int, hair_color: int, sex: int)

const SLOTS_PER_PAGE := 3
const HAIR_STYLE_MIN := 1
const HAIR_STYLE_MAX := 23
const HAIR_COLOR_MIN := 0
const HAIR_COLOR_MAX := 8
const NAME_MIN_LEN := 4
const NAME_MAX_BYTES := 23

var _characters: Array = []
var _chars_by_slot: Dictionary = {}
var _max_slots: int = 9
var _current_page: int = 0
var _selected_slot: int = -1
var _slot_buttons: Array[Button] = []
var _slot_previews: Array[SpritePreview] = []
var _slot_labels: Array[Label] = []

# Create-character dialog (built in code so the .tscn stays untouched)
var _create_overlay: Control
var _create_title: Label
var _create_name: LineEdit
var _create_male_btn: Button
var _create_female_btn: Button
var _create_style_label: Label
var _create_color_label: Label
var _create_status: Label
var _create_confirm_btn: Button
var _create_slot: int = -1
var _create_sex: int = 1
var _create_hair_style: int = HAIR_STYLE_MIN
var _create_hair_color: int = HAIR_COLOR_MIN
var _create_preview: SpritePreview

## Sex used for characters whose list entry carries none (older packets). 1 = male.
var account_sex: int = 1
var _preview: SpritePreview

@onready var window_panel: PanelContainer = $CenterContainer/WindowPanel
@onready var slot_count_label: Label = $CenterContainer/WindowPanel/VBox/HeaderBar/Margin/HBox/SlotsCountLabel
@onready var slot_grid: GridContainer = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/LeftCol/SlotGrid
@onready var prev_page_btn: Button = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/LeftCol/PageRow/PrevPageButton
@onready var page_label: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/LeftCol/PageRow/PageLabel
@onready var next_page_btn: Button = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/LeftCol/PageRow/NextPageButton

@onready var val_name: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValName
@onready var val_job: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValJob
@onready var val_level: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValLevel
@onready var val_map: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValMap
@onready var val_hp: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValHP
@onready var val_sp: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/InfoGrid/ValSP

@onready var val_str: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValSTR
@onready var val_agi: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValAGI
@onready var val_vit: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValVIT
@onready var val_int: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValINT
@onready var val_dex: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValDEX
@onready var val_luk: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/StatGrid/ValLUK

@onready var hint_label: Label = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/HintLabel
@onready var enter_button: Button = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/ButtonRow/EnterButton
@onready var back_button: Button = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol/ButtonRow/BackButton


func _ready() -> void:
	_apply_theme()
	enter_button.pressed.connect(_on_enter_pressed)
	back_button.pressed.connect(func(): back_requested.emit())
	prev_page_btn.pressed.connect(func(): _change_page(-1))
	next_page_btn.pressed.connect(func(): _change_page(1))
	_create_slot_buttons()
	_build_preview()
	_build_create_dialog()
	_refresh_page()


func set_characters(chars: Array, max_slots: int = 9) -> void:
	_characters = chars
	_max_slots = maxi(max_slots, 6)
	_chars_by_slot.clear()
	_selected_slot = -1
	_current_page = 0

	for ch in _characters:
		var slot := int(ch.get("slot", 0))
		_chars_by_slot[slot] = ch
		if _selected_slot == -1:
			_selected_slot = slot

	# With no characters, pre-select slot #1 so Create Character is ready to tap.
	if _selected_slot == -1:
		_selected_slot = 0

	slot_count_label.text = "%d / %d Slots" % [_characters.size(), _max_slots]
	_prefetch_characters()
	_refresh_page()
	_refresh_details()


## The selected character's sprite, above the details (tap it to turn the character).
func _build_preview() -> void:
	var right_col: VBoxContainer = $CenterContainer/WindowPanel/VBox/BodyMargin/HBox/RightCol
	_preview = SpritePreview.new()
	_preview.name = "CharPreview"
	_preview.custom_minimum_size = Vector2(0, 150)
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_col.add_child(_preview)
	right_col.move_child(_preview, 1) # under the "Character" header


## Asks the resource server for the sheets this screen will show, so they are on the device
## by the time a slot or a hair style is picked. Only these few sheets, never the whole set.
func _prefetch_characters() -> void:
	for slot in _chars_by_slot:
		var ch: Dictionary = _chars_by_slot[slot]
		SpriteSheet.request_download(SpriteSheet.player_stem(int(ch.get("job", 0)), _char_sex(ch), int(ch.get("head", 1)), _char_hair_color(ch)))


func _prefetch_create_neighbours() -> void:
	for h in [_create_hair_style - 1, _create_hair_style + 1]:
		if h >= HAIR_STYLE_MIN and h <= HAIR_STYLE_MAX:
			SpriteSheet.request_download(SpriteSheet.player_stem(0, _create_sex, h, _create_hair_color))


## Hair colour (palette) of a character: headpalette from the character list.
func _char_hair_color(ch: Dictionary) -> int:
	return maxi(int(ch.get("headpalette", ch.get("hair_color", 0))), 0)


func _char_sex(ch: Dictionary) -> int:
	var s := int(ch.get("sex", -1))
	return s if s >= 0 else account_sex


## Three character cards side by side, each with the character's sprite above its details.
func _create_slot_buttons() -> void:
	slot_grid.columns = SLOTS_PER_PAGE
	slot_grid.add_theme_constant_override("h_separation", 12)
	for i in range(SLOTS_PER_PAGE):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(176, 262)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_grid_slot_tapped.bind(i))
		slot_grid.add_child(btn)
		_slot_buttons.append(btn)
		var box := VBoxContainer.new()
		box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(box)
		var pv := SpritePreview.new()
		pv.turn_on_tap = false
		pv.custom_minimum_size = Vector2(0, 150)
		pv.size_flags_vertical = Control.SIZE_EXPAND_FILL
		pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(pv)
		_slot_previews.append(pv)
		var lbl := Label.new()
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(lbl)
		_slot_labels.append(lbl)


func _total_pages() -> int:
	return maxi(int(ceil(float(_max_slots) / float(SLOTS_PER_PAGE))), 1)


## Previous / Next go round: after the last page comes the first, and before the first the last.
func _change_page(delta: int) -> void:
	_current_page = posmod(_current_page + delta, _total_pages())
	_refresh_page()


func _refresh_page() -> void:
	var total_pages := _total_pages()
	_current_page = posmod(_current_page, total_pages)
	page_label.text = "Page %d / %d" % [_current_page + 1, total_pages]
	prev_page_btn.disabled = total_pages <= 1
	next_page_btn.disabled = total_pages <= 1

	for i in range(_slot_buttons.size()):
		var slot_idx := _current_page * SLOTS_PER_PAGE + i
		var btn := _slot_buttons[i]
		var pv := _slot_previews[i]
		var lbl := _slot_labels[i]
		btn.text = ""
		if slot_idx >= _max_slots:
			btn.visible = false
			pv.clear_look()
			continue
		btn.visible = true
		var is_selected := (slot_idx == _selected_slot)
		if _chars_by_slot.has(slot_idx):
			var ch: Dictionary = _chars_by_slot[slot_idx]
			pv.set_look(int(ch.get("job", 0)), _char_sex(ch), int(ch.get("head", 1)), _char_hair_color(ch))
			lbl.text = "%s\n%s\nBase %d / Job %d" % [
				str(ch.get("name", "Adventurer")),
				JobCatalog.job_name(int(ch.get("job", 0))),
				int(ch.get("base_level", 1)),
				int(ch.get("job_level", 1)),
			]
			if is_selected:
				RopsTheme.style_primary_button(btn, 8)
				lbl.add_theme_color_override("font_color", RopsTheme.COL_GOLD_BRIGHT)
			else:
				RopsTheme.style_secondary_button(btn, 8)
				lbl.add_theme_color_override("font_color", RopsTheme.COL_INK_DARK)
		else:
			pv.clear_look()
			lbl.text = "Slot %d\n+\nCreate New" % (slot_idx + 1)
			var empty_sb := RopsTheme.make_panel_style(Color(0.06, 0.09, 0.15, 0.80), Color(0.38, 0.74, 1.0) if is_selected else Color(0.30, 0.38, 0.50), 8, 2 if is_selected else 1)
			empty_sb.shadow_size = 0
			btn.add_theme_stylebox_override("normal", empty_sb)
			lbl.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)


func _on_grid_slot_tapped(local_idx: int) -> void:
	var slot_idx := _current_page * SLOTS_PER_PAGE + local_idx
	# Tapping an already-selected empty slot opens the create dialog straight away.
	if slot_idx == _selected_slot and not _chars_by_slot.has(slot_idx):
		open_create_dialog(slot_idx)
		return
	_selected_slot = slot_idx
	_refresh_page()
	_refresh_details()


func _refresh_details() -> void:
	if not _chars_by_slot.has(_selected_slot):
		val_name.text = "—"
		val_job.text = "—"
		val_level.text = "—"
		val_map.text = "—"
		val_hp.text = "—"
		val_sp.text = "—"
		val_str.text = "—"
		val_agi.text = "—"
		val_vit.text = "—"
		val_int.text = "—"
		val_dex.text = "—"
		val_luk.text = "—"
		_preview.clear_look()
		if _selected_slot < 0:
			hint_label.text = "Select a slot."
			enter_button.text = "Enter World"
			enter_button.disabled = true
			return
		hint_label.text = "Slot #%d is empty. Tap Create Character to make a new adventurer here." % (_selected_slot + 1)
		enter_button.text = "Create Character"
		enter_button.disabled = false
		return

	var ch: Dictionary = _chars_by_slot[_selected_slot]
	var stats: Dictionary = ch.get("stats", {})
	_preview.set_look(int(ch.get("job", 0)), _char_sex(ch), int(ch.get("head", 1)), _char_hair_color(ch))
	val_name.text = str(ch.get("name", ""))
	val_job.text = JobCatalog.job_name(int(ch.get("job", 0)))
	val_level.text = "Base %d / Job %d" % [int(ch.get("base_level", 1)), int(ch.get("job_level", 1))]
	val_map.text = str(ch.get("map_name", ""))
	val_hp.text = "%d / %d" % [int(ch.get("hp", 0)), int(ch.get("max_hp", 0))]
	val_sp.text = "%d / %d" % [int(ch.get("sp", 0)), int(ch.get("max_sp", 0))]

	val_str.text = str(int(stats.get("str", 1)))
	val_agi.text = str(int(stats.get("agi", 1)))
	val_vit.text = str(int(stats.get("vit", 1)))
	val_int.text = str(int(stats.get("int", 1)))
	val_dex.text = str(int(stats.get("dex", 1)))
	val_luk.text = str(int(stats.get("luk", 1)))

	enter_button.text = "Enter World"
	hint_label.text = "Slot #%d ready — tap Enter World to spawn on %s." % [_selected_slot + 1, val_map.text]
	enter_button.disabled = false


func _on_enter_pressed() -> void:
	if _chars_by_slot.has(_selected_slot):
		enter_button.disabled = true
		character_selected.emit(_selected_slot)
	elif _selected_slot >= 0 and _selected_slot < _max_slots:
		open_create_dialog(_selected_slot)


func open_create_dialog(slot: int) -> void:
	_create_slot = slot
	_create_title.text = "New Character — Slot #%d" % (slot + 1)
	_create_name.text = ""
	_create_status.text = ""
	_create_confirm_btn.disabled = false
	_refresh_create_dialog()
	_create_overlay.visible = true
	_create_name.grab_focus()


func close_create_dialog() -> void:
	_create_overlay.visible = false
	_create_slot = -1


## Called by Main with the char server's answer to CH_MAKE_CHAR.
func on_create_result(ok: bool, message: String, slot: int) -> void:
	if ok:
		close_create_dialog()
		if slot >= 0:
			_selected_slot = slot
			_current_page = floori(float(slot) / SLOTS_PER_PAGE)
			_refresh_page()
			_refresh_details()
		hint_label.text = message
		return
	_create_confirm_btn.disabled = false
	if _create_overlay.visible:
		_create_status.text = message
	else:
		hint_label.text = message


func _on_create_confirm() -> void:
	var char_name := _create_name.text.strip_edges()
	if char_name.length() < NAME_MIN_LEN:
		_create_status.text = "Name must be at least %d characters." % NAME_MIN_LEN
		return
	if char_name.to_utf8_buffer().size() > NAME_MAX_BYTES:
		_create_status.text = "Name is too long (max %d characters)." % NAME_MAX_BYTES
		return
	_create_status.text = "Creating..."
	_create_confirm_btn.disabled = true
	create_character_requested.emit(_create_slot, char_name, _create_hair_style, _create_hair_color, _create_sex)


func _step_hair_style(delta: int) -> void:
	_create_hair_style = wrapi(_create_hair_style + delta, HAIR_STYLE_MIN, HAIR_STYLE_MAX + 1)
	_refresh_create_dialog()


func _step_hair_color(delta: int) -> void:
	_create_hair_color = wrapi(_create_hair_color + delta, HAIR_COLOR_MIN, HAIR_COLOR_MAX + 1)
	_refresh_create_dialog()


func _set_create_sex(sex: int) -> void:
	_create_sex = sex
	_refresh_create_dialog()


func _refresh_create_dialog() -> void:
	_create_preview.set_look(0, _create_sex, _create_hair_style, _create_hair_color)
	_prefetch_create_neighbours()
	_create_style_label.text = "Style %d" % _create_hair_style
	_create_color_label.text = "Color %d" % _create_hair_color
	if _create_sex == 1:
		RopsTheme.style_primary_button(_create_male_btn, 6)
		RopsTheme.style_secondary_button(_create_female_btn, 6)
	else:
		RopsTheme.style_secondary_button(_create_male_btn, 6)
		RopsTheme.style_primary_button(_create_female_btn, 6)


func _build_create_dialog() -> void:
	_create_overlay = Control.new()
	_create_overlay.name = "CreateOverlay"
	_create_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_create_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_create_overlay.visible = false
	add_child(_create_overlay)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_create_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_create_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(860, 0)
	RopsTheme.style_parchment_panel(panel)
	center.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)

	var main := VBoxContainer.new()
	main.add_theme_constant_override("separation", 12)
	margin.add_child(main)

	_create_title = Label.new()
	_create_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_create_title.add_theme_font_override("font", RopsTheme.serif_font())
	_create_title.add_theme_font_size_override("font_size", 22)
	_create_title.add_theme_color_override("font_color", RopsTheme.COL_INK_DARK)
	main.add_child(_create_title)

	# Three columns: name and sex | the character, in the middle | hair style and colour.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	main.add_child(row)

	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 10)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(left)

	left.add_child(_make_field_label("Name"))
	_create_name = LineEdit.new()
	_create_name.placeholder_text = "4-23 characters"
	_create_name.max_length = NAME_MAX_BYTES
	_create_name.custom_minimum_size = Vector2(0, 48)
	RopsTheme.style_parchment_input(_create_name)
	_create_name.text_submitted.connect(func(_t: String): _on_create_confirm())
	left.add_child(_create_name)

	left.add_child(_make_field_label("Sex"))
	var sex_row := HBoxContainer.new()
	sex_row.add_theme_constant_override("separation", 10)
	_create_male_btn = _make_dialog_button("Male", sex_row)
	_create_male_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_create_male_btn.pressed.connect(_set_create_sex.bind(1))
	_create_female_btn = _make_dialog_button("Female", sex_row)
	_create_female_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_create_female_btn.pressed.connect(_set_create_sex.bind(0))
	left.add_child(sex_row)

	# The new Novice, centred. Shows "Downloading sprite..." until the exact look is on the device.
	_create_preview = SpritePreview.new()
	_create_preview.name = "CreatePreview"
	_create_preview.custom_minimum_size = Vector2(220, 280)
	row.add_child(_create_preview)

	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(right)

	right.add_child(_make_field_label("Hair style"))
	_create_style_label = _make_stepper_row(right, _step_hair_style)
	right.add_child(_make_field_label("Hair colour"))
	_create_color_label = _make_stepper_row(right, _step_hair_color)

	# The server sets every stat to 1 on creation (PACKETVER 2015+ sends no stats) and gives
	# start_status_points (48 by default) to spend in game; there is nothing to pick here.
	var stat_note := Label.new()
	stat_note.text = "Every stat starts at 1. You get status points to spend (48 on a default server) in Menu > Status once you enter the game."
	stat_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stat_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stat_note.add_theme_font_size_override("font_size", 13)
	stat_note.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)
	main.add_child(stat_note)

	_create_status = Label.new()
	_create_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_create_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_create_status.add_theme_color_override("font_color", RopsTheme.COL_ACCENT)
	main.add_child(_create_status)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	var cancel_btn := _make_dialog_button("Cancel", btn_row)
	cancel_btn.custom_minimum_size = Vector2(200, 48)
	RopsTheme.style_secondary_button(cancel_btn, 6)
	cancel_btn.pressed.connect(close_create_dialog)
	_create_confirm_btn = _make_dialog_button("Create", btn_row)
	_create_confirm_btn.custom_minimum_size = Vector2(200, 48)
	RopsTheme.style_primary_button(_create_confirm_btn, 6)
	_create_confirm_btn.pressed.connect(_on_create_confirm)
	main.add_child(btn_row)


func _make_field_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)
	return l


func _make_dialog_button(text: String, parent: Control) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(56, 48)
	parent.add_child(b)
	return b


func _make_stepper_row(parent: Control, step_fn: Callable) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var minus := _make_dialog_button("<", row)
	RopsTheme.style_secondary_button(minus, 6)
	minus.pressed.connect(step_fn.bind(-1))
	var value := Label.new()
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.add_theme_color_override("font_color", RopsTheme.COL_INK_DARK)
	row.add_child(value)
	var plus := _make_dialog_button(">", row)
	RopsTheme.style_secondary_button(plus, 6)
	plus.pressed.connect(step_fn.bind(1))
	parent.add_child(row)
	return value


func _apply_theme() -> void:
	RopsTheme.style_parchment_panel(window_panel)
	RopsTheme.style_primary_button(enter_button, 6)
	RopsTheme.style_secondary_button(back_button, 6)
	RopsTheme.style_secondary_button(prev_page_btn, 5)
	RopsTheme.style_secondary_button(next_page_btn, 5)

