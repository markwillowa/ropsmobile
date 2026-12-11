class_name RopsTheme
extends RefCounted
## Programmatic UI StyleBox and Theme builder for ROPS Mobile's custom
## Slate-Emerald, Antique Gold, and Warm Parchment RPG aesthetic.

const COL_HEADER_BG := Color(0.086, 0.173, 0.212, 0.96)     # Deep slate-teal #162C36
const COL_HUD_BG := Color(0.067, 0.125, 0.157, 0.86)        # Translucent obsidian-teal
const COL_PARCHMENT := Color(0.953, 0.933, 0.878, 0.97)     # Warm ivory parchment #F3EEE0
const COL_PARCHMENT_ALT := Color(0.910, 0.882, 0.816, 0.96)
const COL_GOLD_BORDER := Color(0.761, 0.620, 0.314, 1.0)    # Antique brass gold #C29E50
const COL_GOLD_BRIGHT := Color(0.945, 0.824, 0.490, 1.0)
const COL_INK_DARK := Color(0.125, 0.149, 0.176, 1.0)
const COL_INK_MUTED := Color(0.34, 0.36, 0.38, 1.0)
const COL_PRIMARY_BTN := Color(0.114, 0.310, 0.282, 1.0)    # Deep emerald-teal #1D4F48
const COL_PRIMARY_HOVER := Color(0.153, 0.396, 0.361, 1.0)
const COL_SECONDARY_BTN := Color(0.847, 0.820, 0.749, 1.0)


static func make_panel_style(bg: Color, border: Color = COL_GOLD_BORDER, radius: int = 8, border_w: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0, 0, 0, 0.35)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0, 3)
	return sb


static func make_circle_button_style(bg: Color, border: Color = COL_GOLD_BORDER, border_w: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(999)
	sb.shadow_color = Color(0, 0, 0, 0.42)
	sb.shadow_size = 5
	sb.shadow_offset = Vector2(0, 2)
	return sb


static func style_parchment_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel", make_panel_style(COL_PARCHMENT, COL_GOLD_BORDER, 10, 2))


static func style_hud_panel(panel: PanelContainer) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel", make_panel_style(COL_HUD_BG, COL_GOLD_BORDER, 8, 2))


static func style_primary_button(btn: Button, radius: int = 6) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_panel_style(COL_PRIMARY_BTN, COL_GOLD_BORDER, radius, 1))
	btn.add_theme_stylebox_override("hover", make_panel_style(COL_PRIMARY_HOVER, COL_GOLD_BRIGHT, radius, 1))
	btn.add_theme_stylebox_override("pressed", make_panel_style(COL_HEADER_BG, COL_GOLD_BRIGHT, radius, 2))
	btn.add_theme_stylebox_override("disabled", make_panel_style(Color(0.25, 0.29, 0.31, 0.7), Color(0.45, 0.45, 0.45, 0.6), radius, 1))
	btn.add_theme_color_override("font_color", Color(0.96, 0.95, 0.90))
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.92))
	btn.add_theme_color_override("font_disabled_color", Color(0.68, 0.68, 0.68))


static func style_secondary_button(btn: Button, radius: int = 6) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_panel_style(COL_SECONDARY_BTN, Color(0.55, 0.50, 0.40), radius, 1))
	btn.add_theme_stylebox_override("hover", make_panel_style(Color(0.92, 0.89, 0.82), COL_GOLD_BORDER, radius, 1))
	btn.add_theme_stylebox_override("pressed", make_panel_style(Color(0.75, 0.72, 0.64), COL_GOLD_BORDER, radius, 2))
	btn.add_theme_color_override("font_color", COL_INK_DARK)
	btn.add_theme_color_override("font_hover_color", COL_INK_DARK)


static func style_hud_pill_button(btn: Button) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_panel_style(COL_HEADER_BG, COL_GOLD_BORDER, 6, 1))
	btn.add_theme_stylebox_override("hover", make_panel_style(COL_PRIMARY_BTN, COL_GOLD_BRIGHT, 6, 1))
	btn.add_theme_stylebox_override("pressed", make_panel_style(COL_PRIMARY_HOVER, COL_GOLD_BRIGHT, 6, 2))
	btn.add_theme_color_override("font_color", Color(0.93, 0.91, 0.84))


static func style_circle_action_button(btn: Button, accent: Color = COL_HUD_BG, border: Color = COL_GOLD_BORDER) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_circle_button_style(accent, border, 2))
	btn.add_theme_stylebox_override("hover", make_circle_button_style(accent.lightened(0.12), COL_GOLD_BRIGHT, 2))
	btn.add_theme_stylebox_override("pressed", make_circle_button_style(COL_PRIMARY_BTN, COL_GOLD_BRIGHT, 3))
	btn.add_theme_stylebox_override("disabled", make_circle_button_style(Color(0.10, 0.14, 0.16, 0.72), Color(0.45, 0.42, 0.34, 0.7), 2))
	btn.add_theme_color_override("font_color", Color(0.96, 0.94, 0.88))
	btn.add_theme_color_override("font_disabled_color", Color(0.65, 0.65, 0.62))


static func style_parchment_input(edit: LineEdit) -> void:
	if edit == null:
		return
	var normal := make_panel_style(Color(1.0, 0.995, 0.975), Color(0.72, 0.68, 0.58), 6, 1)
	normal.shadow_size = 0
	var focus := make_panel_style(Color(1.0, 1.0, 0.99), COL_PRIMARY_BTN, 6, 2)
	focus.shadow_size = 0
	edit.add_theme_stylebox_override("normal", normal)
	edit.add_theme_stylebox_override("focus", focus)
	edit.add_theme_color_override("font_color", COL_INK_DARK)
	edit.add_theme_color_override("font_placeholder_color", COL_INK_MUTED)
	edit.add_theme_color_override("caret_color", COL_INK_DARK)


static func style_progress_bar(bar: ProgressBar, fill_color: Color) -> void:
	if bar == null:
		return
	var bg := make_panel_style(Color(0.08, 0.11, 0.13, 0.95), Color(0.42, 0.38, 0.28), 4, 1)
	bg.shadow_size = 0
	var fill := make_panel_style(fill_color, Color(0, 0, 0, 0), 3, 0)
	fill.shadow_size = 0
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fill)
