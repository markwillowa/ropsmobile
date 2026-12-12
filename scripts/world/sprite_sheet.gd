class_name SpriteSheet
extends RefCounted
## A RO sprite sheet built by tools/assetgen (`sprite` for players, `mob` for monsters, `npc` for NPCs):
## a PNG of equal cells plus JSON with the actions, directions, delays and the feet pixel.
## Shared by SpriteActor (3D world) and SpritePreview (character select / creation).
##
## Sheets are looked up in user://sprites/ first (where AssetCache stores downloads from the
## resource server), then res://assets/sprites/ (sheets bundled for development). Loaded sheets
## are shared by name. A sheet that is not found is remembered for MISS_TTL_MS only, and
## AssetCache.instance (when there is one) is asked to download it; listen to its sprite_ready
## signal and look the sheet up again.

const SEARCH_DIRS: Array[String] = ["user://sprites", "res://assets/sprites"]
const FORMAT := "rops-sprite-1"
const MAX_HAIR_ID := 40
const MISS_TTL_MS := 30000
const MAX_CELLS := 65536

static var _cache: Dictionary = {}
static var _missing: Dictionary = {} # stem -> Time.get_ticks_msec() of the miss

var stem: String = ""
var texture: Texture2D = null
var meta: Dictionary = {}
var cell := Vector2i.ZERO
var origin := Vector2i.ZERO
var columns: int = 1
var cell_count: int = 0
var pixels_per_cell: float = 35.0


## Sheet name for a look. color is the hair colour (palette) id; 0 is the sprite's own colour
## and has no suffix (job0_m_hair1), others add _c<color> (job0_m_hair1_c3).
static func player_stem(job: int, sex: int, hair: int, color: int = 0) -> String:
	var base := "job%d_%s_hair%d" % [job, "m" if sex == 1 else "f", hair]
	return base if color <= 0 else "%s_c%d" % [base, color]


## The sheets worth downloading for a look, best first: the exact one, the same job in the default
## hair colour, then the Novice with that hair (in that colour, then the default one).
static func player_wanted_stems(job: int, sex: int, hair: int, color: int = 0) -> Array[String]:
	var out: Array[String] = []
	for candidate in [player_stem(job, sex, hair, color), player_stem(job, sex, hair, 0),
			player_stem(0, sex, hair, color), player_stem(0, sex, hair, 0)]:
		if not out.has(candidate):
			out.append(candidate)
	return out


## Player sheet for a look, falling back as in player_wanted_stems, then to any hair of that sex.
## sex: 1 = male, 0 = female. null if none. Missing or out-of-date sheets are requested from the
## resource server, and the fallback is returned until AssetCache.sprite_ready arrives.
static func find_player(job: int, sex: int, hair: int, color: int = 0) -> SpriteSheet:
	var s := "m" if sex == 1 else "f"
	var wanted := player_wanted_stems(job, sex, hair, color)
	for w in wanted:
		request_download(w)
	for w in wanted:
		var sheet := load_stem(w)
		if sheet != null:
			return sheet
	var jobs: Array[int] = [job]
	if job != 0:
		jobs.append(0)
	for j in jobs:
		for h in range(1, MAX_HAIR_ID + 1):
			var sheet := load_stem("job%d_%s_hair%d" % [j, s, h])
			if sheet != null:
				return sheet
	return null


## Monster sheet mob<id> (also used for pets, homunculi, mercenaries, elementals). null if none.
static func find_mob(mob_id: int) -> SpriteSheet:
	var mob_stem := "mob%d" % mob_id
	request_download(mob_stem)
	return load_stem(mob_stem)


## NPC sheet npc<id> (the NPC's sprite class from rAthena's npc.hpp, e.g. 117 = 4_F_KAFRA1). null if none.
static func find_npc(npc_class: int) -> SpriteSheet:
	var npc_stem := "npc%d" % npc_class
	request_download(npc_stem)
	return load_stem(npc_stem)


## Asks AssetCache to fetch or refresh a sheet. Returns its AssetCache.Status, or MISSING
## without a cache (tests, or the resource server switched off).
static func request_download(sheet_stem: String) -> int:
	if AssetCache.instance == null:
		return AssetCache.Status.MISSING
	return AssetCache.instance.request_sprite(sheet_stem)


static func is_downloading(sheet_stem: String) -> bool:
	return AssetCache.instance != null and AssetCache.instance.is_pending(sheet_stem)


static func load_stem(sheet_stem: String) -> SpriteSheet:
	if _cache.has(sheet_stem):
		return _cache[sheet_stem]
	if _missing.has(sheet_stem) and Time.get_ticks_msec() - int(_missing[sheet_stem]) < MISS_TTL_MS:
		return null
	for dir_path in SEARCH_DIRS:
		var sheet := _load_from(dir_path, sheet_stem)
		if sheet != null:
			_cache[sheet_stem] = sheet
			_missing.erase(sheet_stem)
			return sheet
	_missing[sheet_stem] = Time.get_ticks_msec()
	return null


## Forgets cached sheets (after new files are downloaded or copied in).
static func clear_cache() -> void:
	_cache.clear()
	_missing.clear()


## Forgets one sheet so the next lookup reads its new files. Actors still holding the old
## SpriteSheet keep drawing it until they look it up again.
static func invalidate(sheet_stem: String) -> void:
	_cache.erase(sheet_stem)
	_missing.erase(sheet_stem)


static func loaded_stems() -> Array:
	return _cache.keys()


## Drops sheets nothing else holds (call when a map is left) so their textures are freed.
static func prune_unused() -> int:
	var dropped := 0
	for key in _cache.keys():
		var sheet: SpriteSheet = _cache[key]
		# 1 for the dictionary entry, 1 for the local variable
		if sheet.get_reference_count() <= 2:
			_cache.erase(key)
			dropped += 1
	return dropped


## Checks a sheet's JSON against its image size. Returns "" when usable, else the problem.
## Frame indices that point outside the image are an error here; _load_from drops them instead.
static func validate_meta(parsed: Dictionary, image_w: int, image_h: int) -> String:
	if str(parsed.get("format", "")) != FORMAT:
		return "format is not %s" % FORMAT
	var c = parsed.get("cell")
	if typeof(c) != TYPE_ARRAY or (c as Array).size() != 2:
		return "cell missing"
	var cw := int(c[0])
	var ch := int(c[1])
	if cw <= 0 or ch <= 0 or cw > image_w or ch > image_h:
		return "cell %dx%d does not fit the %dx%d image" % [cw, ch, image_w, image_h]
	var o = parsed.get("origin", [0, 0])
	if typeof(o) != TYPE_ARRAY or (o as Array).size() != 2:
		return "origin missing"
	var cols := int(parsed.get("columns", 1))
	if cols < 1 or cols * cw > image_w:
		return "columns %d do not fit the image width" % cols
	@warning_ignore("integer_division")
	var cells := cols * (image_h / ch)
	var actions = parsed.get("actions")
	if typeof(actions) != TYPE_DICTIONARY or (actions as Dictionary).is_empty():
		return "no actions"
	for action_name in actions:
		var action = actions[action_name]
		if typeof(action) != TYPE_DICTIONARY:
			return "action %s is not an object" % action_name
		var dirs = action.get("dirs", [])
		if typeof(dirs) != TYPE_ARRAY:
			return "action %s has no dirs" % action_name
		for frames in dirs:
			if typeof(frames) != TYPE_ARRAY:
				return "action %s has a bad direction" % action_name
			for idx in frames:
				if typeof(idx) != TYPE_INT and typeof(idx) != TYPE_FLOAT:
					return "action %s has a non-numeric frame" % action_name
				if int(idx) < 0 or int(idx) >= cells:
					return "action %s frame %d is outside the %d cells" % [action_name, int(idx), cells]
	return ""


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
		# Downloaded files are not imported resources: decode the PNG at runtime.
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(png_path)) == OK and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		push_warning("SpriteSheet: %s has no loadable %s" % [json_path, png_path])
		return null
	var c = parsed.get("cell", [0, 0])
	var o = parsed.get("origin", [0, 0])
	if typeof(c) != TYPE_ARRAY or (c as Array).size() != 2 or typeof(o) != TYPE_ARRAY or (o as Array).size() != 2:
		push_warning("SpriteSheet: %s has no cell/origin" % json_path)
		return null

	var sheet := SpriteSheet.new()
	sheet.stem = sheet_stem
	sheet.texture = tex
	sheet.cell = Vector2i(int(c[0]), int(c[1]))
	sheet.origin = Vector2i(int(o[0]), int(o[1]))
	sheet.columns = maxi(int(parsed.get("columns", 1)), 1)
	sheet.pixels_per_cell = float(parsed.get("pixels_per_cell", 35.0))
	if sheet.cell.x <= 0 or sheet.cell.y <= 0 or sheet.pixels_per_cell <= 0.0:
		push_warning("SpriteSheet: %s has an invalid cell size" % json_path)
		return null
	var tex_size := tex.get_size()
	@warning_ignore("integer_division")
	sheet.columns = mini(sheet.columns, maxi(int(tex_size.x) / sheet.cell.x, 1))
	@warning_ignore("integer_division")
	sheet.cell_count = mini(sheet.columns * maxi(int(tex_size.y) / sheet.cell.y, 1), MAX_CELLS)
	sheet.meta = parsed
	sheet.meta["actions"] = _sanitized_actions(parsed.get("actions"), sheet.cell_count, json_path)
	if (sheet.meta["actions"] as Dictionary).is_empty():
		push_warning("SpriteSheet: %s has no usable actions" % json_path)
		return null
	return sheet


## Keeps only well-formed directions and frame indices inside the image, so bad metadata
## can never index outside the texture.
static func _sanitized_actions(actions, cell_count: int, json_path: String) -> Dictionary:
	var out := {}
	if typeof(actions) != TYPE_DICTIONARY:
		return out
	var dropped := 0
	for action_name in actions:
		var action = actions[action_name]
		if typeof(action) != TYPE_DICTIONARY:
			continue
		var dirs = action.get("dirs", [])
		if typeof(dirs) != TYPE_ARRAY:
			continue
		var clean_dirs: Array = []
		for frames in dirs:
			var clean: Array = []
			if typeof(frames) == TYPE_ARRAY:
				for idx in frames:
					if (typeof(idx) == TYPE_INT or typeof(idx) == TYPE_FLOAT) and int(idx) >= 0 and int(idx) < cell_count:
						clean.append(int(idx))
					else:
						dropped += 1
			clean_dirs.append(clean)
		out[action_name] = {"dirs": clean_dirs, "delay_ms": float(action.get("delay_ms", 150.0))}
	if dropped > 0:
		push_warning("SpriteSheet: %s: dropped %d frame(s) outside the image" % [json_path, dropped])
	return out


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
