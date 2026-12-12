class_name LoadingOverlay
extends Control
## Full-screen loading screen: the backdrop with the title, progress bar, percentage, a detail line
## and Retry / Continue buttons drawn straight on it (no card). Main uses it for map loading and
## for the sheets each screen needs (load_stems).

signal choice_made(retry: bool)

const BACKDROP := "res://assets/ui/login_backdrop.jpg"
const STEM_TIMEOUT_SEC := 30.0

var _title: Label
var _bar: ProgressBar
var _percent: Label
var _detail: Label
var _buttons: HBoxContainer
var _retry_btn: Button
var _continue_btn: Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.08, 0.11)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	if ResourceLoader.exists(BACKDROP):
		var tex := TextureRect.new()
		tex.texture = load(BACKDROP)
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tex.modulate = Color(0.75, 0.75, 0.8)
		tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(tex)

	# No card: the title, bar and text sit on the backdrop itself, in the lower part of the screen,
	# over a dark band that fades in from the bottom so light text stays readable.
	var shade := TextureRect.new()
	var grad := Gradient.new()
	grad.set_color(0, Color(0, 0, 0, 0.0))
	grad.set_color(1, Color(0, 0, 0, 0.75))
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill_from = Vector2(0, 0)
	grad_tex.fill_to = Vector2(0, 1)
	shade.texture = grad_tex
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.anchor_top = 0.45
	shade.offset_top = 0
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.alignment = BoxContainer.ALIGNMENT_END
	box.anchor_left = 0.15
	box.anchor_right = 0.85
	box.anchor_top = 0.55
	box.anchor_bottom = 1.0
	box.offset_bottom = -48
	add_child(box)

	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	RopsTheme.style_title_label(_title, 28)
	box.add_child(_title)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 18)
	RopsTheme.style_progress_bar(_bar, RopsTheme.COL_PRIMARY_BTN)
	box.add_child(_bar)

	_percent = Label.new()
	_percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_percent.add_theme_font_size_override("font_size", 20)
	RopsTheme.outline_label(_percent, RopsTheme.COL_GOLD_BRIGHT, 4)
	box.add_child(_percent)

	_detail = Label.new()
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	RopsTheme.outline_label(_detail, RopsTheme.COL_TEXT_LIGHT, 4)
	box.add_child(_detail)

	_buttons = HBoxContainer.new()
	_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_buttons.add_theme_constant_override("separation", 12)
	box.add_child(_buttons)
	_retry_btn = Button.new()
	_retry_btn.text = "Retry"
	_retry_btn.custom_minimum_size = Vector2(160, 46)
	RopsTheme.style_primary_button(_retry_btn, 6)
	_retry_btn.pressed.connect(func(): choice_made.emit(true))
	_buttons.add_child(_retry_btn)
	_continue_btn = Button.new()
	_continue_btn.text = "Continue"
	_continue_btn.custom_minimum_size = Vector2(160, 46)
	RopsTheme.style_secondary_button(_continue_btn, 6)
	_continue_btn.pressed.connect(func(): choice_made.emit(false))
	_buttons.add_child(_continue_btn)
	_buttons.visible = false


## Shows the panel with a progress value from 0 to 1 (negative = still working, no number yet).
func show_progress(title: String, fraction: float, detail: String) -> void:
	visible = true
	_buttons.visible = false
	_title.text = title
	if fraction < 0.0:
		_bar.value = 0.0
		_percent.text = ""
	else:
		_bar.value = clampf(fraction, 0.0, 1.0)
		_percent.text = "%d%%" % int(floor(clampf(fraction, 0.0, 1.0) * 100.0))
	_detail.text = detail


## Shows a problem with Retry and Continue; returns true when the player chose Retry.
func ask_retry(title: String, detail: String) -> bool:
	visible = true
	_title.text = title
	_percent.text = ""
	_detail.text = detail
	_buttons.visible = true
	var retry: bool = await choice_made
	_buttons.visible = false
	return retry


func close() -> void:
	visible = false
	var asking := _buttons.visible
	_buttons.visible = false
	if asking:
		choice_made.emit(false) # an ask_retry still waiting ends as Continue


## Makes sure these sheets are on the device before a screen opens. Returns at once when they all
## are; otherwise shows the panel with a percentage until they arrive, fail, or STEM_TIMEOUT_SEC.
func load_stems(stems: Array, title: String) -> void:
	var cache := AssetCache.instance
	if cache == null or not cache.is_enabled():
		return
	var pending: Array = []
	for st in stems:
		if cache.request_sprite(str(st)) == AssetCache.Status.PENDING and not pending.has(st):
			pending.append(st)
	if pending.is_empty():
		return
	var total := pending.size()
	var started := Time.get_ticks_msec()
	while not pending.is_empty() and Time.get_ticks_msec() - started < STEM_TIMEOUT_SEC * 1000.0:
		var done := total - pending.size()
		show_progress(title, float(done) / float(total), "Downloading sprites: %d / %d" % [done, total])
		await get_tree().process_frame
		pending = pending.filter(func(st): return cache.is_pending(str(st)))
	close()


static func format_mb(bytes: int) -> String:
	return "%.1f MB" % (bytes / 1048576.0)
