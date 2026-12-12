class_name SpriteSheet
extends RefCounted
## A RO sprite sheet built by tools/assetgen (`sprite` for players, `mob` for monsters):
## a PNG of equal cells plus JSON with the actions, directions, delays and the feet pixel.
## Shared by SpriteActor (3D world) and SpritePreview (character select / creation).
##
## Sheets are looked up in user://sprites/ first (README step 4 will download there),
## then res://assets/sprites/. Loaded sheets are cached by name.

const SEARCH_DIRS: Array[String] = ["user://sprites", "res://assets/sprites"]
const FORMAT := "rops-sprite-1"
const MAX_HAIR_ID := 40

static var _cache: Dictionary = {}

var stem: String = ""
var texture: Texture2D = null
var meta: Dictionary = {}
var cell := Vector2i.ZERO
var origin := Vector2i.ZERO
var columns: int = 1
var pixels_per_cell: float = 35.0


## Player sheet for a look: job<job>_<m|f>_hair<hair>. Falls back to the Novice sheet (job 0)
## with that hair, then to any hair of that sex. sex: 1 = male, 0 = female. null if none.
static func find_player(job: int, sex: int, hair: int) -> SpriteSheet:
	var s := "m" if sex == 1 else "f"
	var jobs: Array[int] = [job]
	if job != 0:
		jobs.append(0)
	for j in jobs:
		var sheet := load_stem("job%d_%s_hair%d" % [j, s, hair])
		if sheet != null:
			return sheet
	for j in jobs:
		for h in range(1, MAX_HAIR_ID + 1):
			var sheet := load_stem("job%d_%s_hair%d" % [j, s, h])
			if sheet != null:
				return sheet
	return null


## Monster sheet mob<id> (also used for pets, homunculi, mercenaries, elementals). null if none.
static func find_mob(mob_id: int) -> SpriteSheet:
	return load_stem("mob%d" % mob_id)


static func load_stem(sheet_stem: String) -> SpriteSheet:
	if _cache.has(sheet_stem):
		return _cache[sheet_stem]
	for dir_path in SEARCH_DIRS:
		var sheet := _load_from(dir_path, sheet_stem)
		if sheet != null:
			_cache[sheet_stem] = sheet
			return sheet
	return null


## Forgets cached sheets (after new files are downloaded or copied in).
static func clear_cache() -> void:
	_cache.clear()


static func _load_from(dir_path: String, sheet_stem: String) -> SpriteSheet:
	var json_path := "%s/%s.json" % [dir_path, sheet_stem]
	var png_path := "%s/%s.png" % [dir_path, sheet_stem]
	if not FileAccess.file_exists(json_path):
		return null
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(json_path))
	if typeof(parsed) != TYPE_DICTIONARY or str(parsed.get("format", "")) != FORMAT:
		push_warning("SpriteSheet: %s is not a %s sheet" % [json_path, FORMAT])
		return null
	var tex: Texture2D = null
	if png_path.begins_with("res://"):
		if ResourceLoader.exists(png_path):
			tex = load(png_path) as Texture2D
	elif FileAccess.file_exists(png_path):
		var img := Image.load_from_file(png_path)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		push_warning("SpriteSheet: %s has no loadable %s" % [json_path, png_path])
		return null

	var sheet := SpriteSheet.new()
	sheet.stem = sheet_stem
	sheet.texture = tex
	sheet.meta = parsed
	var c: Array = parsed.get("cell", [0, 0])
	var o: Array = parsed.get("origin", [0, 0])
	sheet.cell = Vector2i(int(c[0]), int(c[1]))
	sheet.origin = Vector2i(int(o[0]), int(o[1]))
	sheet.columns = maxi(int(parsed.get("columns", 1)), 1)
	sheet.pixels_per_cell = float(parsed.get("pixels_per_cell", 35.0))
	return sheet


func has_action(action: String) -> bool:
	return (meta.get("actions", {}) as Dictionary).has(action)


## Cell indices for an action facing dir (0 = toward the viewer ... 7). Empty if missing.
func frames(action: String, dir: int) -> Array:
	var actions: Dictionary = meta.get("actions", {})
	if not actions.has(action):
		return []
	var dirs: Array = (actions[action] as Dictionary).get("dirs", [])
	if dir < 0 or dir >= dirs.size():
		return []
	return dirs[dir]


func delay_ms(action: String) -> float:
	var actions: Dictionary = meta.get("actions", {})
	if not actions.has(action):
		return 150.0
	return maxf(float((actions[action] as Dictionary).get("delay_ms", 150.0)), 10.0)


## Pixel rectangle of a cell in the texture.
func cell_rect(cell_index: int) -> Rect2:
	@warning_ignore("integer_division")
	var row := cell_index / columns
	return Rect2((cell_index % columns) * cell.x, row * cell.y, cell.x, cell.y)
