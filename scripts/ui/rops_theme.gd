class_name RopsTheme
extends RefCounted
## Programmatic UI StyleBox and Theme builder for ROPS Mobile's dark-fantasy RPG look:
## carved dark-wood frames with antique gold trim, aged parchment windows,
## crimson bevelled action buttons and a serif typeface.
## Everything is generated in code (no texture assets), so it ships in the APK as-is.

# Frames & HUD
const COL_HEADER_BG := Color(0.180, 0.098, 0.055, 0.98)     # Dark mahogany title bar #2E190E
const COL_HEADER_EDGE := Color(0.075, 0.043, 0.024, 1.0)    # Almost-black wood grain
const COL_HUD_BG := Color(0.086, 0.059, 0.039, 0.86)        # Translucent smoked oak
# Parchment
const COL_PARCHMENT := Color(0.929, 0.863, 0.718, 0.98)     # Aged vellum #EDDCB7
const COL_PARCHMENT_ALT := Color(0.878, 0.800, 0.643, 0.97)
# Metals
const COL_GOLD_BORDER := Color(0.722, 0.533, 0.227, 1.0)    # Antique gold #B8883A
const COL_GOLD_BRIGHT := Color(0.976, 0.835, 0.443, 1.0)    # Polished gold #F9D571
const COL_BRONZE_DARK := Color(0.420, 0.278, 0.110, 1.0)
# Ink
const COL_INK_DARK := Color(0.169, 0.110, 0.063, 1.0)       # Sepia ink
const COL_INK_MUTED := Color(0.396, 0.322, 0.235, 1.0)
const COL_TEXT_LIGHT := Color(0.976, 0.941, 0.851, 1.0)     # Candlelit cream
# Buttons
const COL_PRIMARY_BTN := Color(0.522, 0.118, 0.094, 1.0)    # Crimson #851E18
const COL_PRIMARY_HOVER := Color(0.639, 0.169, 0.125, 1.0)
const COL_PRIMARY_PRESSED := Color(0.373, 0.075, 0.059, 1.0)
const COL_SECONDARY_BTN := Color(0.773, 0.663, 0.471, 1.0)  # Tanned leather #C5A978
# Bars
const COL_HP_FILL := Color(0.788, 0.153, 0.133, 1.0)
const COL_SP_FILL := Color(0.204, 0.443, 0.859, 1.0)

const FONT_SERIF_NAMES := ["Cinzel", "Trajan Pro", "Palatino", "Book Antiqua", "Georgia", "Noto Serif", "Droid Serif", "serif"]
const FRAME_TEX_SIZE := 32
const FRAME_MARGIN := 11

static var _serif_font: Font = null
static var _frame_cache: Dictionary = {}


## Shared serif font; falls back to the engine default where the OS has no serif face.
static func serif_font() -> Font:
	if _serif_font == null:
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(FONT_SERIF_NAMES)
		sf.font_weight = 600
		_serif_font = sf
	return _serif_font


## Window-wide theme: serif font, cream text, and RPG defaults for any control
## a screen creates at runtime without its own overrides.
static func build_global_theme() -> Theme:
	var t := Theme.new()
	t.default_font = serif_font()
	t.default_font_size = 16

	t.set_color("font_color", "Label", COL_TEXT_LIGHT)
	t.set_color("font_outline_color", "Label", Color(0.06, 0.035, 0.02, 0.85))

	t.set_stylebox("panel", "PanelContainer", make_panel_style(COL_HUD_BG, COL_GOLD_BORDER, 4, 2))
	t.set_stylebox("normal", "Button", make_bevel_style(COL_PRIMARY_BTN, COL_GOLD_BORDER, false))
	t.set_stylebox("hover", "Button", make_bevel_style(COL_PRIMARY_HOVER, COL_GOLD_BRIGHT, false))
	t.set_stylebox("pressed", "Button", make_bevel_style(COL_PRIMARY_PRESSED, COL_GOLD_BRIGHT, true))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_color("font_color", "Button", COL_TEXT_LIGHT)
	t.set_color("font_outline_color", "Button", Color(0.10, 0.04, 0.02, 0.9))
	t.set_constant("outline_size", "Button", 3)

	t.set_color("font_color", "CheckBox", COL_INK_DARK)
	t.set_color("font_pressed_color", "CheckBox", COL_INK_DARK)
	t.set_color("font_hover_color", "CheckBox", COL_INK_DARK)
	t.set_color("font_hover_pressed_color", "CheckBox", COL_INK_DARK)
	t.set_constant("outline_size", "CheckBox", 0)
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		t.set_stylebox(state, "CheckBox", empty)
	return t


static func make_panel_style(bg: Color, border: Color = COL_GOLD_BORDER, radius: int = 4, border_w: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	sb.anti_aliasing = true
	return sb


## Carved window frame drawn as a generated nine-patch: dark outline, gold rail,
## mahogany wood band, thin bright-gold inner bead, then the fill. Gold studs sit
## in the corners. StyleBoxFlat cannot draw a double border, hence the texture.
static func make_window_style(fill: Color = COL_PARCHMENT) -> StyleBoxTexture:
	var key := fill.to_html()
	if not _frame_cache.has(key):
		_frame_cache[key] = _build_frame_texture(fill)
	var sb := StyleBoxTexture.new()
	sb.texture = _frame_cache[key]
	sb.texture_margin_left = FRAME_MARGIN
	sb.texture_margin_top = FRAME_MARGIN
	sb.texture_margin_right = FRAME_MARGIN
	sb.texture_margin_bottom = FRAME_MARGIN
	sb.content_margin_left = FRAME_MARGIN + 1
	sb.content_margin_top = FRAME_MARGIN + 1
	sb.content_margin_right = FRAME_MARGIN + 1
	sb.content_margin_bottom = FRAME_MARGIN + 1
	return sb


static func _build_frame_texture(fill: Color) -> ImageTexture:
	var n := FRAME_TEX_SIZE
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var wood := Color(COL_HEADER_BG, 1.0)
	var wood_light := wood.lightened(0.12)
	var inner_shadow := fill.darkened(0.22)
	for y in range(n):
		for x in range(n):
			var d := mini(mini(x, y), mini(n - 1 - x, n - 1 - y))
			var c: Color
			if d == 0:
				c = COL_HEADER_EDGE
			elif d <= 2:
				c = COL_GOLD_BORDER if d == 1 else COL_BRONZE_DARK
			elif d <= 7:
				# Subtle grain: alternate two wood tones in diagonal stripes.
				c = wood_light if ((x + y) % 5 == 0) else wood
			elif d == 8:
				c = COL_GOLD_BRIGHT
			elif d == 9:
				c = COL_HEADER_EDGE
			elif d == 10:
				c = inner_shadow
			else:
				c = fill
			img.set_pixel(x, y, c)
	# Corner studs: small gold squares with a dark rivet in the wood band.
	for corner in [Vector2i(3, 3), Vector2i(n - 7, 3), Vector2i(3, n - 7), Vector2i(n - 7, n - 7)]:
		for sy in range(4):
			for sx in range(4):
				var edge := sx == 0 or sy == 0 or sx == 3 or sy == 3
				img.set_pixel(corner.x + sx, corner.y + sy, COL_BRONZE_DARK if edge else COL_GOLD_BRIGHT)
	return ImageTexture.create_from_image(img)


## Raised button with a darker lower lip; the lip flips to the top when pressed
## so the button looks pushed in.
static func make_bevel_style(bg: Color, border: Color, pressed: bool, radius: int = 5) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(2)
	if pressed:
		sb.border_width_top = 4
		sb.border_width_bottom = 1
	else:
		sb.border_width_top = 1
		sb.border_width_bottom = 4
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.0 if pressed else 0.45)
	sb.shadow_size = 0 if pressed else 4
	sb.shadow_offset = Vector2(0, 2)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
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
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 2)
	sb.anti_aliasing = true
	return sb


static func style_parchment_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel", make_window_style(COL_PARCHMENT))
	style_header_bars(panel)


static func style_hud_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	var sb := make_panel_style(COL_HUD_BG, COL_GOLD_BORDER, 4, 2)
	sb.border_width_bottom = 3
	sb.border_color = COL_GOLD_BORDER
	panel.add_theme_stylebox_override("panel", sb)


static func style_primary_button(btn: Button, radius: int = 5) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_PRIMARY_BTN, COL_GOLD_BORDER, false, radius))
	btn.add_theme_stylebox_override("hover", make_bevel_style(COL_PRIMARY_HOVER, COL_GOLD_BRIGHT, false, radius))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(COL_PRIMARY_PRESSED, COL_GOLD_BRIGHT, true, radius))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(COL_PRIMARY_PRESSED, COL_GOLD_BRIGHT, true, radius))
	btn.add_theme_stylebox_override("disabled", make_bevel_style(Color(0.32, 0.24, 0.20, 0.75), Color(0.48, 0.42, 0.34, 0.7), false, radius))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.97, 0.86))
	btn.add_theme_color_override("font_pressed_color", COL_GOLD_BRIGHT)
	btn.add_theme_color_override("font_disabled_color", Color(0.70, 0.66, 0.60))
	btn.add_theme_color_override("font_outline_color", Color(0.12, 0.03, 0.02, 0.9))
	btn.add_theme_constant_override("outline_size", 3)


static func style_secondary_button(btn: Button, radius: int = 5) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_SECONDARY_BTN, COL_BRONZE_DARK, false, radius))
	btn.add_theme_stylebox_override("hover", make_bevel_style(Color(0.85, 0.75, 0.56), COL_GOLD_BORDER, false, radius))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(Color(0.66, 0.55, 0.37), COL_BRONZE_DARK, true, radius))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(Color(0.66, 0.55, 0.37), COL_BRONZE_DARK, true, radius))
	btn.add_theme_stylebox_override("disabled", make_bevel_style(Color(0.62, 0.57, 0.48, 0.7), Color(0.48, 0.42, 0.34, 0.6), false, radius))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_INK_DARK)
	btn.add_theme_color_override("font_hover_color", COL_INK_DARK)
	btn.add_theme_color_override("font_pressed_color", COL_INK_DARK)
	btn.add_theme_color_override("font_disabled_color", Color(0.42, 0.38, 0.32))
	btn.add_theme_constant_override("outline_size", 0)


static func style_hud_pill_button(btn: Button) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_bevel_style(COL_HEADER_BG, COL_GOLD_BORDER, false, 4))
	btn.add_theme_stylebox_override("hover", make_bevel_style(Color(0.26, 0.15, 0.08, 0.98), COL_GOLD_BRIGHT, false, 4))
	btn.add_theme_stylebox_override("pressed", make_bevel_style(COL_HEADER_EDGE, COL_GOLD_BRIGHT, true, 4))
	btn.add_theme_stylebox_override("hover_pressed", make_bevel_style(COL_HEADER_EDGE, COL_GOLD_BRIGHT, true, 4))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_GOLD_BRIGHT)
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.93, 0.70))
	btn.add_theme_color_override("font_pressed_color", Color(1.0, 0.93, 0.70))
	btn.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.01, 0.9))
	btn.add_theme_constant_override("outline_size", 3)


static func style_circle_action_button(btn: Button, accent: Color = COL_HUD_BG, border: Color = COL_GOLD_BORDER) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_circle_button_style(accent, border, 3))
	btn.add_theme_stylebox_override("hover", make_circle_button_style(accent.lightened(0.12), COL_GOLD_BRIGHT, 3))
	btn.add_theme_stylebox_override("pressed", make_circle_button_style(COL_PRIMARY_PRESSED, COL_GOLD_BRIGHT, 4))
	btn.add_theme_stylebox_override("hover_pressed", make_circle_button_style(COL_PRIMARY_PRESSED, COL_GOLD_BRIGHT, 4))
	btn.add_theme_stylebox_override("disabled", make_circle_button_style(Color(0.10, 0.08, 0.06, 0.72), Color(0.45, 0.38, 0.28, 0.7), 2))
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", COL_TEXT_LIGHT)
	btn.add_theme_color_override("font_disabled_color", Color(0.65, 0.60, 0.54))
	btn.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.01, 0.95))
	btn.add_theme_constant_override("outline_size", 4)


static func style_parchment_input(edit: LineEdit) -> void:
	if edit == null:
		return
	var normal := make_panel_style(Color(0.98, 0.95, 0.87), COL_BRONZE_DARK, 3, 1)
	normal.shadow_size = 0
	normal.border_width_top = 2  # inset look
	normal.content_margin_left = 10
	normal.content_margin_right = 10
	var focus := make_panel_style(Color(1.0, 0.98, 0.92), COL_GOLD_BORDER, 3, 2)
	focus.shadow_size = 0
	focus.content_margin_left = 10
	focus.content_margin_right = 10
	edit.add_theme_stylebox_override("normal", normal)
	edit.add_theme_stylebox_override("focus", focus)
	edit.add_theme_color_override("font_color", COL_INK_DARK)
	edit.add_theme_color_override("font_placeholder_color", Color(COL_INK_MUTED, 0.75))
	edit.add_theme_color_override("caret_color", COL_PRIMARY_BTN)
	edit.add_theme_constant_override("outline_size", 0)


static func style_progress_bar(bar: ProgressBar, fill_color: Color) -> void:
	if bar == null:
		return
	var bg := make_panel_style(Color(0.06, 0.04, 0.03, 0.95), COL_BRONZE_DARK, 3, 1)
	bg.shadow_size = 0
	var fill := make_panel_style(fill_color, fill_color.lightened(0.35), 2, 0)
	fill.border_width_top = 2  # light glint along the top of the liquid
	fill.shadow_size = 0
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
	for child in bar.get_children():
		if child is Label:
			outline_label(child as Label, COL_TEXT_LIGHT, 3)


## Turns every ColorRect named "*Header*" under root into a mahogany title strip
## with a gold underline and gold, outlined title text.
static func style_header_bars(root: Node) -> void:
	if root == null:
		return
	for node in root.find_children("*Header*", "ColorRect", true, false):
		var rect := node as ColorRect
		rect.color = COL_HEADER_BG
		_add_gold_underline(rect)
		for lbl in rect.find_children("*", "Label", true, false):
			var label := lbl as Label
			# Labels that already carry their own accent (e.g. skill points) keep it.
			var col := label.get_theme_color("font_color") if label.has_theme_color_override("font_color") else COL_GOLD_BRIGHT
			outline_label(label, col, 4)


## Large display title with a heavy dark outline and drop shadow, for logos and banners.
static func style_title_label(label: Label, size: int, color: Color = COL_GOLD_BRIGHT) -> void:
	if label == null:
		return
	label.add_theme_font_override("font", serif_font())
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.10, 0.05, 0.02, 0.95))
	label.add_theme_constant_override("outline_size", maxi(4, size / 5))
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	label.add_theme_constant_override("shadow_offset_x", 0)
	label.add_theme_constant_override("shadow_offset_y", 3)


static func outline_label(label: Label, color: Color, size: int) -> void:
	if label == null:
		return
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.06, 0.03, 0.01, 0.9))
	label.add_theme_constant_override("outline_size", size)


static func _add_gold_underline(rect: ColorRect) -> void:
	if rect.has_node("GoldTrim"):
		return
	var line := ColorRect.new()
	line.name = "GoldTrim"
	line.color = COL_GOLD_BORDER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.anchor_left = 0.0
	line.anchor_right = 1.0
	line.anchor_top = 1.0
	line.anchor_bottom = 1.0
	line.offset_top = -2.0
	line.offset_bottom = 0.0
	rect.add_child(line)
