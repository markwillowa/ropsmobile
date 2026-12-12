class_name GameMenu
extends Control
## In-game menu window with one tab per character system: Status, Equipment,
## Inventory, Skills, Map, World, Party, Guild and Friends.
##
## Built in code so every page shares the parchment window, header and tab strip.
## Pages read GameSession state only; actions go out as signals that Main turns
## into session requests, so no packet logic lives here.

signal closed()
signal skills_requested()
signal raise_stat_requested(sp_id: int)
signal use_item_requested(inventory_index: int)
## Put a usable item (by item id) in one of the HUD's potion quick slots.
signal potion_slot_requested(slot_index: int, item_id: int)
signal equip_item_requested(inventory_index: int)
signal unequip_item_requested(inventory_index: int)

enum Page { STATUS, EQUIPMENT, INVENTORY, SKILLS, MAP, WORLD, PARTY, GUILD, FRIENDS }

const PAGE_TITLES := {
	Page.STATUS: "Status",
	Page.EQUIPMENT: "Equipment",
	Page.INVENTORY: "Inventory",
	Page.SKILLS: "Skills",
	Page.MAP: "Map",
	Page.WORLD: "World",
	Page.PARTY: "Party",
	Page.GUILD: "Guild",
	Page.FRIENDS: "Friends",
}

## rAthena SP_* ids for the six base stats, in window order.
const STAT_ROWS := [
	["STR", "str", 13],
	["AGI", "agi", 14],
	["VIT", "vit", 15],
	["INT", "int", 16],
	["DEX", "dex", 17],
	["LUK", "luk", 18],
]

## rAthena EQP_* location bits, in paper-doll order.
const EQUIP_SLOTS := [
	["Head (Upper)", 0x0100],
	["Head (Middle)", 0x0200],
	["Head (Lower)", 0x0001],
	["Armor", 0x0010],
	["Weapon", 0x0002],
	["Shield", 0x0020],
	["Garment", 0x0004],
	["Shoes", 0x0040],
	["Accessory (L)", 0x0008],
	["Accessory (R)", 0x0080],
]

## rAthena item_types: which inventory filter an item type belongs to.
const ITEM_FILTERS := ["All", "Usable", "Equip", "Etc"]
const USABLE_TYPES := [0, 2, 11, 18]
const EQUIP_TYPES := [4, 5, 8, 10]

## Schematic Rune-Midgarts layout (normalized 0..1), not to scale.
## Map prefixes let fields and dungeons light up their home town.
const WORLD_TOWNS := [
	["Juno", Vector2(0.56, 0.08), ["yuno"]],
	["Al De Baran", Vector2(0.50, 0.24), ["aldebaran", "alde_"]],
	["Geffen", Vector2(0.24, 0.44), ["geffen", "gef_", "gl_"]],
	["Prontera", Vector2(0.48, 0.44), ["prontera", "prt_", "prt"]],
	["Izlude", Vector2(0.64, 0.47), ["izlude", "iz_"]],
	["Payon", Vector2(0.76, 0.62), ["payon", "pay_"]],
	["Alberta", Vector2(0.88, 0.74), ["alberta", "alb_", "alb2"]],
	["Morroc", Vector2(0.40, 0.74), ["morocc", "moc_"]],
	["Umbala", Vector2(0.12, 0.80), ["umbala", "um_"]],
	["Comodo", Vector2(0.28, 0.92), ["comodo", "cmd_", "beach_dun"]],
]

var _session: GameSession = null
var _page: int = Page.STATUS
var _tab_buttons: Dictionary = {}
var _item_filter: int = 0
var _selected_item_index: int = -1

var _window: PanelContainer
var _title_label: Label
var _content: VBoxContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_frame()
	visible = false


func bind_session(game_session: GameSession) -> void:
	_session = game_session
	_session.player_stats_updated.connect(func(_s): _refresh_if(Page.STATUS))
	_session.inventory_updated.connect(func(_i):
		_refresh_if(Page.INVENTORY)
		_refresh_if(Page.EQUIPMENT)
	)
	_session.party_updated.connect(func(_p): _refresh_if(Page.PARTY))
	_session.guild_updated.connect(func(_g): _refresh_if(Page.GUILD))
	_session.friends_updated.connect(func(_f): _refresh_if(Page.FRIENDS))
	_session.map_entered.connect(func(_m, _p):
		_refresh_if(Page.MAP)
		_refresh_if(Page.WORLD)
	)
	_session.player_move_confirmed.connect(func(_a, _b, _t): _refresh_if(Page.MAP))
	_session.player_position_corrected.connect(func(_p): _refresh_if(Page.MAP))


func open_page(page: int) -> void:
	if page == Page.SKILLS:
		# Skills keep their own window (assign-to-hotbar, cast, level up).
		visible = false
		skills_requested.emit()
		return
	_page = page
	visible = true
	_refresh()


func _refresh_if(page: int) -> void:
	if visible and _page == page:
		_refresh()


# ---------------------------------------------------------------- frame

func _build_frame() -> void:
	var dimmer := ColorRect.new()
	dimmer.color = Color(0.04, 0.06, 0.09, 0.58)
	dimmer.set_anchors_preset(Control.PRESET_FULL_RECT)
	dimmer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dimmer)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_window = PanelContainer.new()
	_window.custom_minimum_size = Vector2(960, 540)
	center.add_child(_window)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	_window.add_child(root)

	var header := ColorRect.new()
	header.name = "HeaderBar"
	header.custom_minimum_size = Vector2(0, 46)
	root.add_child(header)
	var header_margin := MarginContainer.new()
	header_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	header_margin.add_theme_constant_override("margin_left", 16)
	header_margin.add_theme_constant_override("margin_right", 10)
	header.add_child(header_margin)
	var header_row := HBoxContainer.new()
	header_margin.add_child(header_row)
	_title_label = Label.new()
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.add_theme_font_size_override("font_size", 22)
	header_row.add_child(_title_label)
	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.custom_minimum_size = Vector2(96, 38)
	close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close_btn.pressed.connect(_on_close_pressed)
	header_row.add_child(close_btn)

	var body_margin := MarginContainer.new()
	body_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		body_margin.add_theme_constant_override("margin_" + side, 14)
	root.add_child(body_margin)

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 14)
	body_margin.add_child(body)

	var tab_scroll := ScrollContainer.new()
	tab_scroll.custom_minimum_size = Vector2(150, 0)
	tab_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(tab_scroll)
	var tab_col := VBoxContainer.new()
	tab_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_col.add_theme_constant_override("separation", 6)
	tab_scroll.add_child(tab_col)
	for page in PAGE_TITLES:
		var b := Button.new()
		b.text = str(PAGE_TITLES[page])
		b.custom_minimum_size = Vector2(0, 46)  # comfortable touch target
		b.pressed.connect(open_page.bind(page))
		tab_col.add_child(b)
		_tab_buttons[page] = b

	var content_scroll := ScrollContainer.new()
	content_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(content_scroll)
	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 8)
	content_scroll.add_child(_content)

	RopsTheme.style_parchment_panel(_window)
	RopsTheme.style_secondary_button(close_btn, 5)


func _style_tabs() -> void:
	for page in _tab_buttons:
		var b: Button = _tab_buttons[page]
		if page == _page:
			RopsTheme.style_primary_button(b, 6)
		else:
			RopsTheme.style_secondary_button(b, 6)


func _on_close_pressed() -> void:
	visible = false
	closed.emit()


func _refresh() -> void:
	_title_label.text = str(PAGE_TITLES.get(_page, "Menu"))
	_style_tabs()
	for c in _content.get_children():
		c.queue_free()
	if _session == null:
		_add_note("Not connected.")
		return
	match _page:
		Page.STATUS: _build_status()
		Page.EQUIPMENT: _build_equipment()
		Page.INVENTORY: _build_inventory()
		Page.MAP: _build_map()
		Page.WORLD: _build_world()
		Page.PARTY: _build_party()
		Page.GUILD: _build_guild()
		Page.FRIENDS: _build_friends()


# ---------------------------------------------------------------- helpers

func _add_label(text: String, size: int = 17, color: Color = RopsTheme.COL_INK_DARK) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	_content.add_child(l)
	return l


func _add_note(text: String) -> void:
	_add_label(text, 16, RopsTheme.COL_INK_MUTED)


func _add_heading(text: String) -> void:
	_add_label(text, 19, RopsTheme.COL_ACCENT)


func _row_label(row: HBoxContainer, text: String, min_w: float, color: Color = RopsTheme.COL_INK_DARK) -> Label:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(min_w, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 17)
	l.add_theme_color_override("font_color", color)
	row.add_child(l)
	return l


func _stat(key: String) -> int:
	return int(_session.player_stats.get(key, 0))


# ---------------------------------------------------------------- status

func _build_status() -> void:
	var job := JobCatalog.job_name(_stat("job"))
	_add_heading("%s  ·  %s" % [str(_session.player_stats.get("name", "")), job])
	_add_label("Base Lv %d   Job Lv %d   HP %d / %d   SP %d / %d" % [
		_stat("base_level"), _stat("job_level"), _stat("hp"), _stat("max_hp"), _stat("sp"), _stat("max_sp"),
	])
	_add_label("Base EXP %s   Job EXP %s   Zeny %d" % [
		_exp_text(_stat("base_exp"), _stat("next_base_exp")),
		_exp_text(_stat("job_exp"), _stat("next_job_exp")),
		_stat("zeny"),
	])

	var points := _stat("status_point")
	_add_heading("Stats  (Status Points: %d)" % points)
	for row_def in STAT_ROWS:
		var key: String = row_def[1]
		var sp_id: int = row_def[2]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		_content.add_child(row)
		_row_label(row, str(row_def[0]), 60, RopsTheme.COL_ACCENT)
		var plus := _stat(key + "_plus")
		var value_text := "%d" % _stat(key + "_base")
		if plus != 0:
			value_text += "  + %d" % plus
		_row_label(row, value_text, 120)
		var up := Button.new()
		up.text = "+"
		up.custom_minimum_size = Vector2(52, 40)
		up.disabled = points <= 0
		up.pressed.connect(func(): raise_stat_requested.emit(sp_id))
		RopsTheme.style_primary_button(up, 6)
		row.add_child(up)
	_add_note("Raising a stat waits for the server to confirm it.")


func _exp_text(cur: int, nxt: int) -> String:
	if nxt <= 0:
		return "--"
	return "%.1f%%" % (100.0 * float(cur) / float(nxt))


# ---------------------------------------------------------------- equipment

func _build_equipment() -> void:
	var equipped := _session.get_equipped_items()
	for slot_def in EQUIP_SLOTS:
		var bit: int = slot_def[1]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		_content.add_child(row)
		_row_label(row, str(slot_def[0]), 150, RopsTheme.COL_ACCENT)
		var item := _find_equipped(equipped, bit)
		if item.is_empty():
			_row_label(row, "(empty)", 260, RopsTheme.COL_INK_MUTED)
			continue
		_row_label(row, _item_name(item), 260)
		var off := Button.new()
		off.text = "Unequip"
		off.custom_minimum_size = Vector2(110, 40)
		var idx := int(item.get("index", -1))
		off.pressed.connect(func(): unequip_item_requested.emit(idx))
		RopsTheme.style_secondary_button(off, 6)
		row.add_child(off)
	if _session.inventory.is_empty():
		_add_note("No equipment received from the server yet.")


func _find_equipped(equipped: Array[Dictionary], bit: int) -> Dictionary:
	for it in equipped:
		if int(it.get("equip_slot", 0)) & bit:
			return it
	return {}


func _item_name(item: Dictionary) -> String:
	return str(item.get("name", "Item #%d" % int(item.get("item_id", 0))))


# ---------------------------------------------------------------- inventory

func _build_inventory() -> void:
	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 6)
	_content.add_child(filter_row)
	for i in range(ITEM_FILTERS.size()):
		var fb := Button.new()
		fb.text = ITEM_FILTERS[i]
		fb.custom_minimum_size = Vector2(96, 40)
		fb.pressed.connect(func():
			_item_filter = i
			_selected_item_index = -1
			_refresh()
		)
		if i == _item_filter:
			RopsTheme.style_primary_button(fb, 6)
		else:
			RopsTheme.style_secondary_button(fb, 6)
		filter_row.add_child(fb)

	var shown: Array[Dictionary] = []
	for it in _session.inventory:
		if _passes_filter(it):
			shown.append(it)
	if shown.is_empty():
		_add_note("No items received from the server yet." if _session.inventory.is_empty() else "Nothing in this category.")
		return

	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	_content.add_child(grid)
	for it in shown:
		var idx := int(it.get("index", -1))
		var b := Button.new()
		b.custom_minimum_size = Vector2(140, 56)
		b.clip_text = true
		b.text = "%s\nx%d" % [_item_name(it), int(it.get("amount", 1))]
		b.pressed.connect(func():
			_selected_item_index = idx
			_refresh()
		)
		if idx == _selected_item_index:
			RopsTheme.style_primary_button(b, 6)
		else:
			RopsTheme.style_secondary_button(b, 6)
		grid.add_child(b)

	var sel := _find_item(_selected_item_index)
	if sel.is_empty():
		_add_note("Tap an item to see what you can do with it.")
		return
	_add_heading(_item_name(sel))
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	_content.add_child(actions)
	var itype := int(sel.get("type", -1))
	if itype in USABLE_TYPES:
		var use := Button.new()
		use.text = "Use"
		use.custom_minimum_size = Vector2(110, 42)
		use.pressed.connect(func(): use_item_requested.emit(_selected_item_index))
		RopsTheme.style_primary_button(use, 6)
		actions.add_child(use)
	if bool(sel.get("equippable", false)):
		var worn := int(sel.get("equip_slot", 0)) != 0
		var eq := Button.new()
		eq.text = "Unequip" if worn else "Equip"
		eq.custom_minimum_size = Vector2(110, 42)
		eq.pressed.connect(func():
			if worn:
				unequip_item_requested.emit(_selected_item_index)
			else:
				equip_item_requested.emit(_selected_item_index)
		)
		RopsTheme.style_primary_button(eq, 6)
		actions.add_child(eq)
	if itype in USABLE_TYPES:
		for slot in range(GameSession.POTION_SLOTS):
			var qs := Button.new()
			qs.text = "Quick slot %d" % (slot + 1)
			qs.custom_minimum_size = Vector2(120, 42)
			var item_id := int(sel.get("item_id", 0))
			qs.pressed.connect(func(): potion_slot_requested.emit(slot, item_id))
			RopsTheme.style_secondary_button(qs, 6)
			actions.add_child(qs)


func _passes_filter(it: Dictionary) -> bool:
	var t := int(it.get("type", -1))
	match _item_filter:
		1: return t in USABLE_TYPES
		2: return t in EQUIP_TYPES
		3: return not (t in USABLE_TYPES or t in EQUIP_TYPES)
	return true


func _find_item(idx: int) -> Dictionary:
	if idx < 0:
		return {}
	for it in _session.inventory:
		if int(it.get("index", -1)) == idx:
			return it
	return {}


# ---------------------------------------------------------------- map / world

func _build_map() -> void:
	var map_name := _session.current_map.replace(".gat", "")
	var pos := _session.confirmed_pos
	_add_heading("%s  (%d, %d)" % [map_name if map_name != "" else "Unknown map", pos.x, pos.y])
	var canvas := MapCanvas.new()
	canvas.custom_minimum_size = Vector2(0, 380)
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.bounds = Vector2i(maxi(_session.map_x_size, 1), maxi(_session.map_y_size, 1)) \
		if _session.map_x_size > 0 else Vector2i(300, 300)
	canvas.player_cell = pos
	_content.add_child(canvas)
	if _session.map_x_size <= 0:
		_add_note("The server doesn't send the map size (it comes from the map files, not loaded yet); showing a 300 x 300 placeholder.")


func _build_world() -> void:
	var current := _session.current_map.replace(".gat", "").to_lower()
	var here := ""
	for town in WORLD_TOWNS:
		for prefix in town[2]:
			if current.begins_with(prefix):
				here = town[0]
	_add_heading("Rune-Midgarts" + (("  ·  near %s" % here) if here != "" else ""))
	var canvas := WorldCanvas.new()
	canvas.custom_minimum_size = Vector2(0, 380)
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.towns = WORLD_TOWNS
	canvas.highlight = here
	_content.add_child(canvas)
	_add_note("Schematic layout, not to scale.")


# ---------------------------------------------------------------- social

func _build_party() -> void:
	if _session.party.is_empty():
		_add_note("You are not in a party, or party data hasn't been received from the server yet.")
		return
	_add_heading(str(_session.party.get("name", "Party")))
	for m in _session.party.get("members", []):
		var tag := " (Leader)" if bool(m.get("leader", false)) else ""
		var where := str(m.get("map", "")).replace(".gat", "")
		_member_row(str(m.get("name", "?")) + tag, where, bool(m.get("online", false)))


func _build_guild() -> void:
	if _session.guild.is_empty():
		_add_note("You are not in a guild, or guild data hasn't been received from the server yet.")
		return
	_add_heading("%s  ·  Lv %d" % [str(_session.guild.get("name", "Guild")), int(_session.guild.get("level", 1))])
	_add_label("Guild Master: %s" % str(_session.guild.get("master", "?")))
	for m in _session.guild.get("members", []):
		_member_row(str(m.get("name", "?")), str(m.get("position", "")), bool(m.get("online", false)))


func _build_friends() -> void:
	if _session.friends.is_empty():
		_add_note("No friends listed, or the friend list hasn't been received from the server yet.")
		return
	for f in _session.friends:
		_member_row(str(f.get("name", "?")), "", bool(f.get("online", false)))


func _member_row(name_text: String, detail: String, online: bool) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	_content.add_child(row)
	_row_label(row, "Online" if online else "Offline", 80, Color(0.35, 0.85, 0.45) if online else RopsTheme.COL_INK_MUTED)
	_row_label(row, name_text, 260)
	_row_label(row, detail, 200, RopsTheme.COL_INK_MUTED)


# ---------------------------------------------------------------- canvases

class MapCanvas extends Control:
	var bounds := Vector2i(300, 300)
	var player_cell := Vector2i.ZERO

	func _draw() -> void:
		var aspect := float(bounds.x) / float(bounds.y)
		var h := size.y
		var w := h * aspect
		if w > size.x:
			w = size.x
			h = w / aspect
		var rect := Rect2((size - Vector2(w, h)) * 0.5, Vector2(w, h))
		draw_rect(rect, Color(0.36, 0.42, 0.26, 1.0))
		for i in range(1, 8):
			var fx := rect.position.x + rect.size.x * i / 8.0
			var fy := rect.position.y + rect.size.y * i / 8.0
			draw_line(Vector2(fx, rect.position.y), Vector2(fx, rect.end.y), Color(1, 1, 1, 0.12), 1.0)
			draw_line(Vector2(rect.position.x, fy), Vector2(rect.end.x, fy), Color(1, 1, 1, 0.12), 1.0)
		draw_rect(rect, RopsTheme.COL_BRONZE_DARK, false, 3.0)
		# RO cell y grows northwards; screen y grows down.
		var p := rect.position + Vector2(
			float(player_cell.x) / float(bounds.x) * rect.size.x,
			(1.0 - float(player_cell.y) / float(bounds.y)) * rect.size.y)
		draw_circle(p, 8.0, Color(0.06, 0.03, 0.01, 0.9))
		draw_circle(p, 6.0, RopsTheme.COL_GOLD_BRIGHT)


class WorldCanvas extends Control:
	var towns: Array = []
	var highlight := ""

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, Color(0.29, 0.45, 0.55, 1.0))
		draw_rect(rect.grow(-12), Color(0.55, 0.62, 0.38, 1.0))
		draw_rect(rect, RopsTheme.COL_BRONZE_DARK, false, 3.0)
		var font := get_theme_default_font()
		var inner := rect.grow(-30)
		for t in towns:
			var name_text: String = t[0]
			var p: Vector2 = inner.position + (t[1] as Vector2) * inner.size
			var hot := name_text == highlight
			draw_circle(p, 9.0 if hot else 6.0, RopsTheme.COL_PRIMARY_BTN if hot else RopsTheme.COL_INK_DARK)
			if hot:
				draw_arc(p, 14.0, 0.0, TAU, 32, RopsTheme.COL_GOLD_BRIGHT, 3.0, true)
			draw_string(font, p + Vector2(12, 5), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
				RopsTheme.COL_INK_DARK)
