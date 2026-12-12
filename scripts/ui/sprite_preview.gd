class_name SpritePreview
extends Control
## Draws a RO player sprite (SpriteSheet) in the UI: character select and creation.
## Feet sit at the bottom centre; pixels are scaled up without smoothing. Tap to turn the
## character (cycles the 8 directions). Without a sheet it shows a short hint instead.

const MAX_ZOOM := 4.0
const HINT_NO_SHEET := "No sprite sheet yet\n(README 10.4)"
const HINT_DOWNLOADING := "Downloading sprite..."

## Sheet action to show ("idle", "walk", "sit"...). Animates when it has several frames.
@export var action: String = "idle"
## 0 = facing the viewer, then counter-clockwise: 2 = left, 4 = away, 6 = right.
@export var direction: int = 0
## Tap to turn the character.
@export var turn_on_tap: bool = true

var _sheet: SpriteSheet = null
var _look := Vector4i(-1, -1, -1, -1) # job, sex, hair, hair colour
var _waiting_exact := false # the exact sheet is downloading: show "Downloading", not a stand-in
var _anim_time: float = 0.0
var _frame_index: int = 0
# Bumped on every look change. A download that lands re-resolves only the current look, so a
# slow download for a look the player already clicked past can never replace a newer one.
var _generation: int = 0
var _watched: Array[String] = []


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP if turn_on_tap else Control.MOUSE_FILTER_IGNORE
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(140, 170)


## Shows the sprite for a look. sex: 1 = male, 0 = female. Returns true when a sheet is shown.
## While the exact sheet for the look is downloading it shows "Downloading sprite..." rather than
## a sheet with the wrong hair; when the server has no such sheet it falls back as SpriteSheet does.
func set_look(job: int, sex: int, hair: int, hair_color: int = 0) -> bool:
	var look := Vector4i(job, sex, hair, hair_color)
	if look != _look:
		_look = look
		_generation += 1
		_watched = SpriteSheet.player_wanted_stems(job, sex, hair, hair_color)
		_connect_cache()
		_resolve()
	return _sheet != null


func clear_look() -> void:
	_look = Vector4i(-1, -1, -1, -1)
	_generation += 1
	_watched.clear()
	_waiting_exact = false
	_sheet = null
	queue_redraw()


func _resolve() -> void:
	var exact := SpriteSheet.player_stem(_look.x, _look.y, _look.z, _look.w)
	var status := SpriteSheet.request_download(exact)
	var sheet := SpriteSheet.load_stem(exact)
	_waiting_exact = sheet == null and status == AssetCache.Status.PENDING
	if sheet == null and not _waiting_exact:
		sheet = SpriteSheet.find_player(_look.x, _look.y, _look.z, _look.w)
	var changed := sheet != _sheet
	_sheet = null if _waiting_exact else sheet
	if changed:
		_anim_time = 0.0
		_frame_index = 0
	queue_redraw()


func _connect_cache() -> void:
	var cache := AssetCache.instance
	if cache == null:
		return
	if not cache.sprite_ready.is_connected(_on_sprite_ready):
		cache.sprite_ready.connect(_on_sprite_ready)
		cache.sprite_failed.connect(_on_sprite_failed)


func _on_sprite_ready(sheet_stem: String) -> void:
	if _look.x < 0 or not _watched.has(sheet_stem):
		return
	var generation := _generation
	var before := _sheet
	_resolve()
	if generation == _generation and _sheet != before and _sheet != null:
		print("[SpritePreview] Character preview refreshed: %s" % _sheet.stem)


func _on_sprite_failed(sheet_stem: String, _reason: String) -> void:
	if _look.x >= 0 and _watched.has(sheet_stem):
		_resolve() # the exact sheet is not coming: show the fallback, or "No sprite sheet yet"


func is_downloading() -> bool:
	return _waiting_exact


func has_sheet() -> bool:
	return _sheet != null


func _process(delta: float) -> void:
	if _sheet == null or not is_visible_in_tree():
		return
	var frames := _sheet.frames(action, direction)
	if frames.size() <= 1:
		return
	_anim_time += delta
	var idx := int(floor(_anim_time * 1000.0 / _sheet.delay_ms(action))) % frames.size()
	if idx != _frame_index:
		_frame_index = idx
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not turn_on_tap or _sheet == null:
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		direction = posmod(direction + 1, 8)
		_frame_index = 0
		queue_redraw()
		accept_event()


func _draw() -> void:
	if _look.x < 0:
		return
	if _sheet == null:
		var font := get_theme_default_font()
		var fs := get_theme_default_font_size()
		var hint := HINT_DOWNLOADING if _waiting_exact else HINT_NO_SHEET
		draw_multiline_string(font, Vector2(0, size.y * 0.5 - fs), hint, HORIZONTAL_ALIGNMENT_CENTER,
			size.x, fs, -1, Color(0.61, 0.69, 0.79, 0.9))
		return
	var frames := _sheet.frames(action, direction)
	if frames.is_empty():
		frames = _sheet.frames("idle", direction)
	if frames.is_empty():
		return
	var cell_index := int(frames[clampi(_frame_index, 0, frames.size() - 1)])
	var cell := Vector2(_sheet.cell)
	# Biggest whole-number zoom that fits (crisp pixels); below 1 when the cell is larger.
	var fit := minf(size.x / cell.x, (size.y - 6.0) / cell.y)
	var zoom := minf(floorf(fit), MAX_ZOOM) if fit >= 1.0 else fit
	var feet := Vector2(size.x * 0.5, size.y - 6.0)
	# shadow
	draw_set_transform(feet, 0.0, Vector2(1.0, 0.35))
	draw_circle(Vector2.ZERO, minf(10.0 * maxf(zoom, 1.0), size.x * 0.22), Color(0.0, 0.0, 0.0, 0.28))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var dest := Rect2(feet - Vector2(_sheet.origin) * zoom, cell * zoom)
	draw_texture_rect_region(_sheet.texture, dest, _sheet.cell_rect(cell_index))
