class_name DownloadBadge
extends PanelContainer
## Small "Downloading sprites (N)" badge at the top of the screen while sheets download in the
## background (for example a monster's sheet the first time it appears). Hidden when idle or
## while the full-screen LoadingOverlay is showing.

var overlay: Control = null
var _label: Label
var _poll := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	RopsTheme.style_hud_panel(self)
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	position.y = 8
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", RopsTheme.COL_GOLD_BRIGHT)
	var margin := MarginContainer.new()
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 4)
	margin.add_child(_label)
	add_child(margin)
	visible = false


func _process(delta: float) -> void:
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 0.25
	var cache := AssetCache.instance
	var active := cache.active_downloads() if cache != null else 0
	var want := active > 0 and (overlay == null or not overlay.visible)
	if want:
		_label.text = "Downloading sprites (%d)..." % active
		# keep it centred as the text changes width
		reset_size()
		position.x = (get_viewport_rect().size.x - size.x) * 0.5
	visible = want
