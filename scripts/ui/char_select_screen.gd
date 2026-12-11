class_name CharSelectScreen
extends Control
## Framed RPG character slot grid & attribute inspector populated from HC_ACCEPT_ENTER.

signal character_selected(slot: int)
signal back_requested()

const SLOTS_PER_PAGE := 6

var _characters: Array = []
var _chars_by_slot: Dictionary = {}
var _max_slots: int = 9
var _current_page: int = 0
var _selected_slot: int = -1
var _slot_buttons: Array[Button] = []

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

	slot_count_label.text = "%d / %d Slots" % [_characters.size(), _max_slots]
	_refresh_page()
	_refresh_details()


func _create_slot_buttons() -> void:
	for i in range(SLOTS_PER_PAGE):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(142, 124)
		btn.pressed.connect(_on_grid_slot_tapped.bind(i))
		slot_grid.add_child(btn)
		_slot_buttons.append(btn)


func _change_page(delta: int) -> void:
	var total_pages := maxi(int(ceil(float(_max_slots) / float(SLOTS_PER_PAGE))), 1)
	_current_page = clampi(_current_page + delta, 0, total_pages - 1)
	_refresh_page()


func _refresh_page() -> void:
	var total_pages := maxi(int(ceil(float(_max_slots) / float(SLOTS_PER_PAGE))), 1)
	page_label.text = "Page %d / %d" % [_current_page + 1, total_pages]
	prev_page_btn.disabled = _current_page <= 0
	next_page_btn.disabled = _current_page >= total_pages - 1

	for i in range(_slot_buttons.size()):
		var slot_idx := _current_page * SLOTS_PER_PAGE + i
		var btn := _slot_buttons[i]
		if slot_idx >= _max_slots:
			btn.visible = false
			continue
		btn.visible = true
		var is_selected := (slot_idx == _selected_slot)
		if _chars_by_slot.has(slot_idx):
			var ch: Dictionary = _chars_by_slot[slot_idx]
			btn.text = "#%d\n\n%s\nLv.%d (%s)" % [
				slot_idx + 1,
				str(ch.get("name", "Adventurer")),
				int(ch.get("base_level", 1)),
				_job_name(int(ch.get("job", 0))),
			]
			if is_selected:
				RopsTheme.style_primary_button(btn, 8)
			else:
				RopsTheme.style_secondary_button(btn, 8)
		else:
			btn.text = "#%d\n\n+\nEmpty Slot" % (slot_idx + 1)
			var empty_sb := RopsTheme.make_panel_style(Color(0.90, 0.87, 0.80, 0.90), Color(0.68, 0.63, 0.52), 8, 2 if is_selected else 1)
			empty_sb.shadow_size = 0
			btn.add_theme_stylebox_override("normal", empty_sb)
			btn.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)


func _on_grid_slot_tapped(local_idx: int) -> void:
	_selected_slot = _current_page * SLOTS_PER_PAGE + local_idx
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
		hint_label.text = "Slot #%d is empty. Select an existing character to enter the world." % (_selected_slot + 1)
		enter_button.disabled = true
		return

	var ch: Dictionary = _chars_by_slot[_selected_slot]
	var stats: Dictionary = ch.get("stats", {})
	val_name.text = str(ch.get("name", ""))
	val_job.text = _job_name(int(ch.get("job", 0)))
	val_level.text = "%d / %d" % [int(ch.get("base_level", 1)), int(ch.get("job_level", 1))]
	val_map.text = str(ch.get("map_name", ""))
	val_hp.text = "%d / %d" % [int(ch.get("hp", 0)), int(ch.get("max_hp", 0))]
	val_sp.text = "%d / %d" % [int(ch.get("sp", 0)), int(ch.get("max_sp", 0))]

	val_str.text = str(int(stats.get("str", 1)))
	val_agi.text = str(int(stats.get("agi", 1)))
	val_vit.text = str(int(stats.get("vit", 1)))
	val_int.text = str(int(stats.get("int", 1)))
	val_dex.text = str(int(stats.get("dex", 1)))
	val_luk.text = str(int(stats.get("luk", 1)))

	hint_label.text = "Slot #%d ready — tap Enter World to spawn on %s." % [_selected_slot + 1, val_map.text]
	enter_button.disabled = false


func _on_enter_pressed() -> void:
	if _chars_by_slot.has(_selected_slot):
		enter_button.disabled = true
		character_selected.emit(_selected_slot)


func _apply_theme() -> void:
	RopsTheme.style_parchment_panel(window_panel)
	RopsTheme.style_primary_button(enter_button, 6)
	RopsTheme.style_secondary_button(back_button, 6)
	RopsTheme.style_secondary_button(prev_page_btn, 5)
	RopsTheme.style_secondary_button(next_page_btn, 5)


static func _job_name(job_id: int) -> String:
	match job_id:
		0: return "Novice"
		1: return "Swordman"
		2: return "Mage"
		3: return "Archer"
		4: return "Acolyte"
		5: return "Merchant"
		6: return "Thief"
		7: return "Knight"
		8: return "Priest"
		9: return "Wizard"
		10: return "Blacksmith"
		11: return "Hunter"
		12: return "Assassin"
		_: return "Job #%d" % job_id
