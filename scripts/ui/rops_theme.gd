class_name RopsTheme
extends RefCounted
## Programmatic UI StyleBox and Theme builder for ROPS Mobile's look: a modern mobile-MMO
## "dark glass" style — translucent navy panels with a thin silver-blue rim, round icon
## buttons, blue action buttons, gold only for highlights, and a clean sans-serif face.
## Everything is generated in code (no texture assets), so it ships in the APK as-is.
##
## The constant names are kept from the earlier wood-and-parchment theme so every screen
## keeps working: "PARCHMENT" is now the window glass, "INK" the text on it, "GOLD_BORDER"
## the rim and "HEADER" the title strip.

# Frames & HUD
const COL_HEADER_BG := Color(0.090, 0.145, 0.240, 0.98)     # Title strip, deep navy
const COL_HEADER_EDGE := Color(0.020, 0.035, 0.065, 1.0)    # Darkest outline
const COL_HUD_BG := Color(0.040, 0.065, 0.110, 0.70)        # HUD glass, see-through
# Windows ("parchment" kept as the name)
const COL_PARCHMENT := Color(0.060, 0.090, 0.150, 0.95)     # Window glass
const COL_PARCHMENT_ALT := Color(0.090, 0.130, 0.205, 0.95) # Rows, cards inside windows
# Rims and highlights
const COL_GOLD_BORDER := Color(0.470, 0.600, 0.780, 0.85)   # Silver-blue rim
const COL_GOLD_BRIGHT := Color(1.000, 0.835, 0.420, 1.0)    # Gold highlight (names, levels)
const COL_BRONZE_DARK := Color(0.200, 0.270, 0.380, 1.0)    # Quiet rim
const COL_ACCENT := Color(0.380, 0.740, 1.000, 1.0)         # Ice blue: hover, focus, selection
# Text
const COL_INK_DARK := Color(0.920, 0.945, 0.985, 1.0)       # Main text on windows
const COL_INK_MUTED := Color(0.610, 0.690, 0.790, 1.0)      # Secondary text
const COL_TEXT_LIGHT := Color(0.960, 0.975, 1.000, 1.0)
# Buttons
const COL_PRIMARY_BTN := Color(0.150, 0.420, 0.820, 1.0)    # Blue action
const COL_PRIMARY_HOVER := Color(0.220, 0.520, 0.930, 1.0)
const COL_PRIMARY_PRESSED := Color(0.090, 0.290, 0.620, 1.0)
const COL_SECONDARY_BTN := Color(0.160, 0.215, 0.310, 1.0)  # Slate
const COL_DANGER := Color(0.820, 0.240, 0.220, 1.0)         # Attack, errors
# Bars
const COL_HP_FILL := Color(0.270, 0.780, 0.340, 1.0)
const COL_SP_FILL := Color(0.230, 0.540, 0.980, 1.0)

const FONT_NAMES := ["Roboto", "Noto Sans", "Helvetica Neue", "Helvetica", "Segoe UI", "Arial", "Droid Sans", "sans-serif"]

static var _ui_font: Font = null


## Shared UI font (sans-serif, semi-bold); falls back to the engine default where the OS has none.
static func ui_font() -> Font:
	if _ui_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(FONT_NAMES)
		sf.font_weight = 600
		_ui_font = sf
	return _ui_font


## Kept for older callers; the theme no longer uses a serif face.
static func serif_font() -> Font:
	return ui_font()


## Window-wide theme: UI font, light text, and dark-glass defaults for any control
## a screen creates at runtime without its own overrides.
static func build_global_theme() -> Theme:
	var t := Theme.new()
	t.default_font = ui_font()
	t.default_font_size = 16

	t.set_color("font_color", "Label", COL_TEXT_LIGHT)
	t.set_color("font_outline_color", "Label", Color(0.0, 0.02, 0.05, 0.85))

	t.set_stylebox("panel", "PanelContainer", make_panel_style(COL_HUD_BG, COL_GOLD_BORDER, 8, 1))
	t.set_stylebox("normal", "Button", make_bevel_style(COL_PRIMARY_BTN, COL_PRIMARY_BTN.lightened(0.25), false))
	t.set_stylebox("hover", "Button", make_bevel_style(COL_PRIMARY_HOVER, COL_ACCENT, false))
	t.set_stylebox("pressed", "Button", make_bevel_style(COL_PRIMARY_PRESSED, COL_ACCENT, true))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_color("font_color", "Button", COL_TEXT_LIGHT)
	t.set_color("font_outline_color", "Button", Color(0.0, 0.03, 0.08, 0.8))
	t.set_constant("outline_size", "Button", 2)

	t.set_color("font_color", "CheckBox", COL_INK_DARK)
	t.set_color("font_pressed_color", "CheckBox", COL_INK_DARK)
	t.set_color("font_hover_color", "CheckBox", COL_TEXT_LIGHT)
	t.set_color("font_hover_pressed_color", "CheckBox", COL_TEXT_LIGHT)
	t.set_constant("outline_size", "CheckBox", 0)
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		t.set_stylebox(state, "CheckBox", empty)

	var line := make_input_style(false)
	t.set_stylebox("normal", "LineEdit", line)
	t.set_stylebox("focus", "LineEdit", make_input_style(true))
	t.set_color("font_color", "LineEdit", COL_INK_DARK)
	t.set_color("font_placeholder_color", "LineEdit", Color(COL_INK_MUTED, 0.7))
	t.set_color("caret_color", "LineEdit", COL_ACCENT)

	var grabber := make_panel_style(Color(COL_GOLD_BORDER, 0.55), Color(0, 0, 0, 0), 4, 0)
	grabber.shadow_size = 0
	var scroll_bg := StyleBoxFlat.new()
	scroll_bg.bg_color = Color(0, 0, 0, 0.18)
	scroll_bg.set_corner_radius_all(4)
	for sb_type in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", sb_type, scroll_bg)
		t.set_stylebox("grabber", sb_type, grabber)
		t.set_stylebox("grabber_highlight", sb_type, make_panel_style(Color(COL_ACCENT, 0.8), Color(0, 0, 0, 0), 4, 0))
		t.set_stylebox("grabber_pressed", sb_type, make_panel_style(COL_ACCENT, Color(0, 0, 0, 0), 4, 0))
	return t


static func make_panel_style(bg: Color, border: Color = COL_GOLD_BORDER, radius: int = 8, border_w: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	sb.anti_aliasing = true
	return sb


## Window frame: rounded dark glass with a thin rim and a lighter top edge, like a lit pane.
static func make_window_style(fill: Color = COL_PARCHMENT) -> StyleBox:
	var sb := make_panel_style(fill, COL_GOLD_BORDER, 12, 1)
	sb.border_width_top = 2
	sb.border_color = Color(COL_GOLD_BORDER, 0.9)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 14
	sb.shadow_offset = Vector2(0, 6)
	sb.content_margin_left = 12
	sb.content_margin_top = 12
	sb.content_margin_right = 12
	sb.content_margin_bottom = 12
	return sb


## Flat rounded button with a slightly darker lower edge; the edge moves to the top when
## pressed so the button looks pushed in.
static func make_bevel_style(bg: Color, border: Color, pressed: bool, radius: int = 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	if pressed:
		sb.border_width_top = 2
	else:
		sb.border_width_bottom = 2
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.0 if pressed else 0.35)
	sb.shadow_size = 0 if pressed else 4
	sb.shadow_offset = Vector2(0, 2)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	sb.anti_aliasing = true
	return sb


static func make_circle_button_style(bg: Color, border: Color = COL_GOLD_BORDER, border_w: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(999)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 5
	sb.shadow_offset = Vector2(0, 2)
	sb.anti_aliasing = true
	return sb


static func make_input_style(focused: bool) -> StyleBoxFlat:
	var sb := make_panel_style(Color(0.020, 0.035, 0.070, 0.85), COL_ACCENT if focused else COL_BRONZE_DARK, 8, 2 if focused else 1)
	sb.shadow_size = 0
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


static func style_parchment_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel", make_window_style(COL_PARCHMENT))
	style_header_bars(panel)


static func style_hud_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	var sb := make_panel_style(COL_HUD_BG, Color(COL_GOLD_BORDER, 0.55), 10, 1)
	sb.shadow_size = 4
	panel.add_theme_stylebox_override("panel", sb)


static func style_primary_button(btn: Button, radius: int = 8) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_PRIMARY_BTN, COL_PRIMARY_BTN.lightened(0.25), false, radius))
	btn.add_theme_stylebox_override("hover", make_bevel_style(COL_PRIMARY_HOVER, COL_ACCENT, false, radius))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(COL_PRIMARY_PRESSED, COL_ACCENT, true, radius))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(COL_PRIMARY_PRESSED, COL_ACCENT, true, radius))
	btn.add_theme_stylebox_override("disabled", make_bevel_style(Color(0.16, 0.20, 0.27, 0.75), Color(0.30, 0.36, 0.45, 0.6), false, radius))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	btn.add_theme_color_override("font_pressed_color", Color(0.85, 0.93, 1.0))
	btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.60, 0.68))
	btn.add_theme_color_override("font_outline_color", Color(0.0, 0.05, 0.15, 0.8))
	btn.add_theme_constant_override("outline_size", 2)


static func style_secondary_button(btn: Button, radius: int = 8) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_SECONDARY_BTN, COL_BRONZE_DARK.lightened(0.15), false, radius))
	btn.add_theme_stylebox_override("hover", make_bevel_style(COL_SECONDARY_BTN.lightened(0.10), COL_ACCENT, false, radius))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(COL_SECONDARY_BTN.darkened(0.25), COL_ACCENT, true, radius))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(COL_SECONDARY_BTN.darkened(0.25), COL_ACCENT, true, radius))
	btn.add_theme_stylebox_override("disabled", make_bevel_style(Color(0.12, 0.15, 0.20, 0.7), Color(0.25, 0.30, 0.38, 0.5), false, radius))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_INK_DARK)
	btn.add_theme_color_override("font_hover_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_pressed_color", COL_ACCENT)
	btn.add_theme_color_override("font_disabled_color", Color(0.45, 0.50, 0.58))
	btn.add_theme_constant_override("outline_size", 0)


## Small text button on the HUD (glass pill).
static func style_hud_pill_button(btn: Button) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_HUD_BG, Color(COL_GOLD_BORDER, 0.6), false, 999))
	btn.add_theme_stylebox_override("hover", make_bevel_style(Color(0.08, 0.13, 0.22, 0.85), COL_ACCENT, false, 999))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(Color(0.02, 0.04, 0.08, 0.9), COL_ACCENT, true, 999))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(Color(0.02, 0.04, 0.08, 0.9), COL_ACCENT, true, 999))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	btn.add_theme_color_override("font_pressed_color", COL_ACCENT)
	btn.add_theme_color_override("font_outline_color", Color(0.0, 0.02, 0.06, 0.9))
	btn.add_theme_constant_override("outline_size", 3)


## Round HUD button (skills, potions, attack, side menu): dark glass with a rim.
static func style_circle_action_button(btn: Button, accent: Color = COL_HUD_BG, border: Color = COL_GOLD_BORDER) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_circle_button_style(accent, border, 2))
	btn.add_theme_stylebox_override("hover", make_circle_button_style(accent.lightened(0.10), COL_ACCENT, 2))
	btn.add_theme_stylebox_override("pressed", make_circle_button_style(accent.darkened(0.30), COL_ACCENT, 3))
	btn.add_theme_stylebox_override("hover_pressed", make_circle_button_style(accent.darkened(0.30), COL_ACCENT, 3))
	btn.add_theme_stylebox_override("disabled", make_circle_button_style(Color(0.04, 0.06, 0.10, 0.55), Color(0.30, 0.36, 0.45, 0.5), 1))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	btn.add_theme_color_override("font_pressed_color", COL_ACCENT)
	btn.add_theme_color_override("font_disabled_color", Color(0.55, 0.60, 0.68))
	btn.add_theme_color_override("font_outline_color", Color(0.0, 0.02, 0.06, 0.95))
	btn.add_theme_constant_override("outline_size", 3)


static func style_parchment_input(edit: LineEdit) -> void:
	if edit == null:
		return
	edit.add_theme_stylebox_override("normal", make_input_style(false))
	edit.add_theme_stylebox_override("focus", make_input_style(true))
	edit.add_theme_color_override("font_color", COL_INK_DARK)
	edit.add_theme_color_override("font_placeholder_color", Color(COL_INK_MUTED, 0.7))
	edit.add_theme_color_override("caret_color", COL_ACCENT)
	edit.add_theme_constant_override("outline_size", 0)


static func style_progress_bar(bar: ProgressBar, fill_color: Color) -> void:
	if bar == null:
		return
	var bg := make_panel_style(Color(0.0, 0.02, 0.05, 0.75), Color(1, 1, 1, 0.10), 999, 1)
	bg.shadow_size = 0
	var fill := make_panel_style(fill_color, fill_color.lightened(0.40), 999, 0)
	fill.border_width_top = 1  # thin glint along the top
	fill.shadow_size = 0
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	for child in bar.get_children():
		if child is Label:
			outline_label(child as Label, COL_TEXT_LIGHT, 3)


## Turns every ColorRect named "*Header*" under root into a navy title strip with a thin
## blue underline and light, outlined title text.
static func style_header_bars(root: Node) -> void:
	if root == null:
		return
	for node in root.find_children("*Header*", "ColorRect", true, false):
		var rect := node as ColorRect
		rect.color = COL_HEADER_BG
		_add_underline(rect)
		for lbl in rect.find_children("*", "Label", true, false):
			var label := lbl as Label
			# Labels that already carry their own accent (e.g. skill points) keep it.
			var col := label.get_theme_color("font_color") if label.has_theme_color_override("font_color") else COL_TEXT_LIGHT
			outline_label(label, col, 3)


## Large display title with a dark outline and drop shadow, for logos and banners.
static func style_title_label(label: Label, size: int, color: Color = COL_GOLD_BRIGHT) -> void:
	if label == null:
		return
	label.add_theme_font_override("font", ui_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.03, 0.08, 0.95))
	label.add_theme_constant_override("outline_size", maxi(4, size / 6))
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	label.add_theme_constant_override("shadow_offset_x", 0)
	label.add_theme_constant_override("shadow_offset_y", 3)


static func outline_label(label: Label, color: Color, size: int) -> void:
	if label == null:
		return
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.02, 0.06, 0.9))
	label.add_theme_constant_override("outline_size", size)


static func _add_underline(rect: ColorRect) -> void:
	if rect.has_node("GoldTrim"):
		return
	var line := ColorRect.new()
	line.name = "GoldTrim"
	line.color = Color(COL_ACCENT, 0.55)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.anchor_left = 0.0
	line.anchor_right = 1.0
	line.anchor_top = 1.0
	line.anchor_bottom = 1.0
	line.offset_top = -1.0
	line.offset_bottom = 0.0
	rect.add_child(line)
