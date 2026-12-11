class_name SkillsPanel
extends Control
## Touch-friendly Skills drawer: tap to inspect, explicit Assign to Hotbar,
## server-confirmed Level Up, and active Cast.

signal assign_slot_requested(slot_index: int, skill_id: int)
signal cast_skill_requested(skill_id: int)
signal upgrade_skill_requested(skill_id: int)
signal closed()

var _skills: Array = []
var _skill_points: int = 0
var _selected_skill_id: int = 0
var _picking_hotbar_slot: bool = false

@onready var window_panel: PanelContainer = $CenterContainer/Panel
@onready var points_label: Label = $CenterContainer/Panel/VBox/HeaderBar/Margin/HBox/PointsLabel
@onready var close_button: Button = $CenterContainer/Panel/VBox/HeaderBar/Margin/HBox/CloseButton
@onready var skill_list: VBoxContainer = $CenterContainer/Panel/VBox/BodyMargin/Body/ListScroll/SkillList
@onready var inspect_title: Label = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/TitleLabel
@onready var inspect_meta: Label = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/MetaLabel
@onready var inspect_desc: Label = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/DescLabel
@onready var level_up_button: Button = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/ActionRow/LevelUpButton
@onready var assign_button: Button = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/ActionRow/AssignButton
@onready var cast_button: Button = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/ActionRow/CastButton
@onready var slot_picker: HBoxContainer = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/SlotPickerRow
@onready var feedback_label: Label = $CenterContainer/Panel/VBox/BodyMargin/Body/Inspector/FeedbackLabel


func _ready() -> void:
	_apply_theme()
	close_button.pressed.connect(_on_close_pressed)
	level_up_button.pressed.connect(_on_level_up_pressed)
	assign_button.pressed.connect(_on_assign_pressed)
	cast_button.pressed.connect(_on_cast_pressed)
	_build_slot_picker_buttons()
	_refresh_inspector()


func set_skills_data(skills: Array, skill_points: int) -> void:
	_skills = skills
	_skill_points = skill_points
	if points_label != null:
		points_label.text = "Skill Points: %d" % _skill_points
	_rebuild_list()
	_refresh_inspector()


func _rebuild_list() -> void:
	if skill_list == null:
		return
	for child in skill_list.get_children():
		child.queue_free()

	if _skills.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "No skills received from server yet."
		empty_lbl.add_theme_color_override("font_color", RopsTheme.COL_INK_MUTED)
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		skill_list.add_child(empty_lbl)
		return

	for s in _skills:
		var sid := int(s.get("skill_id", 0))
		var sname := str(s.get("name", "Skill #%d" % sid))
		var lv := int(s.get("level", 0))
		var sp := int(s.get("sp", 0))
		var t_label := SkillCatalog.target_type_label(int(s.get("target_type", 0)))
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(0, 44)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s  Lv.%d  [%s | %d SP]" % [sname, lv, t_label, sp]
		if sid == _selected_skill_id:
			RopsTheme.style_primary_button(btn, 6)
		else:
			RopsTheme.style_secondary_button(btn, 6)
		btn.pressed.connect(_on_skill_tapped.bind(sid))
		skill_list.add_child(btn)


func _on_skill_tapped(skill_id: int) -> void:
	_selected_skill_id = skill_id
	_picking_hotbar_slot = false
	if feedback_label != null:
		feedback_label.text = ""
	_rebuild_list()
	_refresh_inspector()


func _refresh_inspector() -> void:
	if inspect_title == null:
		return
	slot_picker.visible = _picking_hotbar_slot

	var selected := _find_selected()
	if selected.is_empty():
		inspect_title.text = "Select a skill"
		inspect_meta.text = "Tap any skill on the left to inspect its level, SP cost, and targeting."
		inspect_desc.text = ""
		level_up_button.disabled = true
		assign_button.disabled = true
		cast_button.disabled = true
		slot_picker.visible = false
		return

	var sid := int(selected["skill_id"])
	var lv := int(selected["level"])
	var sp := int(selected["sp"])
	var rng := int(selected["range"])
	var ttype := int(selected["target_type"])
	var upgradable := bool(selected["upgradable"])

	inspect_title.text = "%s (ID %d)" % [str(selected["name"]), sid]
	inspect_meta.text = "Learned Lv: %d | SP Cost: %d | Type: %s | Range: %d" % [
		lv, sp, SkillCatalog.target_type_label(ttype), rng
	]
	inspect_desc.text = str(selected["desc"])

	var is_active := (ttype != SkillCatalog.TargetType.PASSIVE) and lv > 0
	level_up_button.disabled = not (upgradable and _skill_points > 0)
	assign_button.disabled = not is_active
	cast_button.disabled = not is_active


func _find_selected() -> Dictionary:
	for s in _skills:
		if int(s.get("skill_id", 0)) == _selected_skill_id:
			return s
	return {}


func _build_slot_picker_buttons() -> void:
	if slot_picker == null:
		return
	for i in range(GameSession.HOTBAR_SIZE):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(58, 40)
		btn.text = "Pad %d" % (i + 1)
		RopsTheme.style_primary_button(btn, 6)
		btn.pressed.connect(_on_hotbar_slot_picked.bind(i))
		slot_picker.add_child(btn)


func _on_assign_pressed() -> void:
	if _selected_skill_id <= 0:
		return
	_picking_hotbar_slot = not _picking_hotbar_slot
	slot_picker.visible = _picking_hotbar_slot
	if _picking_hotbar_slot and feedback_label != null:
		feedback_label.text = "Tap a hotbar pad (1-%d) below to assign." % GameSession.HOTBAR_SIZE


func _on_hotbar_slot_picked(slot_idx: int) -> void:
	if _selected_skill_id <= 0:
		return
	_picking_hotbar_slot = false
	slot_picker.visible = false
	assign_slot_requested.emit(slot_idx, _selected_skill_id)
	if feedback_label != null:
		feedback_label.text = "Assigned to Hotbar Pad %d." % (slot_idx + 1)


func _on_level_up_pressed() -> void:
	if _selected_skill_id <= 0:
		return
	upgrade_skill_requested.emit(_selected_skill_id)
	if feedback_label != null:
		feedback_label.text = "Upgrade requested; waiting for server confirmation..."


func _on_cast_pressed() -> void:
	if _selected_skill_id <= 0:
		return
	cast_skill_requested.emit(_selected_skill_id)


func _on_close_pressed() -> void:
	visible = false
	closed.emit()


func _apply_theme() -> void:
	RopsTheme.style_parchment_panel(window_panel)
	RopsTheme.style_secondary_button(close_button, 5)
	RopsTheme.style_secondary_button(level_up_button, 6)
	RopsTheme.style_primary_button(assign_button, 6)
	RopsTheme.style_primary_button(cast_button, 6)
