class_name SpritePreview
extends Control
## Draws a RO player sprite (SpriteSheet) in the UI: character select and creation.
## Feet sit at the bottom centre; pixels are scaled up without smoothing. Tap to turn the
## character (cycles the 8 directions). Without a sheet it shows a short hint instead.

const MAX_ZOOM := 4.0
const HINT_NO_SHEET := "No sprite sheet yet\n(README 10.4)"

## Sheet action to show ("idle", "walk", "sit"...). Animates when it has several frames.
@export var action: String = "idle"
## 0 = facing the viewer, then counter-clockwise: 2 = left, 4 = away, 6 = right.
@export var direction: int = 0
## Tap to turn the character.
@export var turn_on_tap: bool = true

var _sheet: SpriteSheet = null
var _look := Vector3i(-1, -1, -1) # job, sex, hair
var _anim_time: float = 0.0
var _frame_index: int = 0


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_STOP if turn_on_tap else Control.MOUSE_FILTER_IGNORE
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(140, 170)


## Shows the sprite for a look. sex: 1 = male, 0 = female. Returns true when a sheet exists.
func set_look(job: int, sex: int, hair: int) -> bool:
	var look := Vector3i(job, sex, hair)
	if look != _look:
		_look = look
		_sheet = SpriteSheet.find_player(job, sex, hair)
		_anim_time = 0.0
		_frame_index = 0
		queue_redraw()
	return _sheet != null


func clear_look() -> void:
	_look = Vector3i(-1, -1, -1)
	_sheet = null
	queue_redraw()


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
		draw_multiline_string(font, Vector2(0, size.y * 0.5 - fs), HINT_NO_SHEET, HORIZONTAL_ALIGNMENT_CENTER,
			size.x, fs, -1, Color(0.45, 0.40, 0.33, 0.9))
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
