class_name CharSelectScreen
extends Control
## Real character list selection screen populated from HC_ACCEPT_ENTER.

signal character_selected(slot: int)
signal back_requested()

var _characters: Array = []
var _selected_slot: int = -1

@onready var list_container: VBoxContainer = $CenterContainer/Panel/Margin/VBox/Scroll/CharList
@onready var detail_label: Label = $CenterContainer/Panel/Margin/VBox/DetailLabel
@onready var enter_button: Button = $CenterContainer/Panel/Margin/VBox/ButtonRow/EnterButton
@onready var back_button: Button = $CenterContainer/Panel/Margin/VBox/ButtonRow/BackButton


func _ready() -> void:
	enter_button.pressed.connect(_on_enter_pressed)
	back_button.pressed.connect(func(): back_requested.emit())
	enter_button.disabled = true


func set_characters(chars: Array) -> void:
	_characters = chars
	_selected_slot = -1
	enter_button.disabled = true
	for child in list_container.get_children():
		child.queue_free()

	if _characters.is_empty():
		detail_label.text = "No characters found on this account."
		return

	for ch in _characters:
		var slot := int(ch.get("slot", 0))
		var cname := str(ch.get("name", "Unknown"))
		var blv := int(ch.get("base_level", 1))
		var jlv := int(ch.get("job_level", 1))
		var job := int(ch.get("job", 0))
		var cmap := str(ch.get("map_name", ""))
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 48)
		btn.text = "[Slot %d] %s — Lv.%d/%d (Job %d) — %s" % [slot, cname, blv, jlv, job, cmap]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.pressed.connect(_on_slot_tapped.bind(ch))
		list_container.add_child(btn)

	detail_label.text = "Tap a character to inspect and enter the map server."


func _on_slot_tapped(ch: Dictionary) -> void:
	_selected_slot = int(ch.get("slot", -1))
	enter_button.disabled = _selected_slot < 0
	detail_label.text = "Selected: %s | HP %d/%d | SP %d/%d | Map: %s" % [
		str(ch.get("name", "")),
		int(ch.get("hp", 0)),
		int(ch.get("max_hp", 0)),
		int(ch.get("sp", 0)),
		int(ch.get("max_sp", 0)),
		str(ch.get("map_name", "")),
	]


func _on_enter_pressed() -> void:
	if _selected_slot >= 0:
		enter_button.disabled = true
		character_selected.emit(_selected_slot)
