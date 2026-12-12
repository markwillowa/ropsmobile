class_name AssetCache
extends Node
## Persistent on-device cache of sprite sheets downloaded from the resource server.
##
## Sheets live in user://sprites/<stem>.png + .json, where SpriteSheet already looks first.
## The server's sprites/manifest.json says which sheets exist and their size, SHA-256 and
## version. A sheet is downloaded only when it is asked for (no bulk download at start-up),
## checked (size, SHA-256, JSON layout, PNG decode, frame indices inside the image) in
## user://sprites/.tmp/, and only then moved into place. A failed or corrupt download leaves
## the previous copy untouched. Sheets already on the device keep working offline.
##
## Failures are remembered for RETRY_AFTER_MS only, never permanently.

signal sprite_ready(stem: String)
signal sprite_failed(stem: String, reason: String)
signal manifest_loaded(count: int)

enum Status { READY, PENDING, MISSING }
enum ManifestState { NONE, LOADING, READY, FAILED }

const CACHE_DIR := "user://sprites"
const TMP_DIR := "user://sprites/.tmp"
const INDEX_PATH := "user://sprites/index.json"
const MANIFEST_PATH := "user://sprites/manifest.json"
const MANIFEST_REL := "sprites/manifest.json"
const RETRY_AFTER_MS := 60000
const MANIFEST_RETRY_MS := 30000
const MANIFEST_MAX_AGE_MS := 15 * 60 * 1000

## The one cache the sprite code uses (set when the node enters the tree). null = no downloads.
static var instance: AssetCache = null

## Anything with fetch(rel_path, dest_path, callback) and is_enabled() (ResourceClient, or a fake in tests).
var client: Object = null
## Mobile default; least recently used sheets that are not on screen are removed above it.
var max_cache_bytes: int = 256 * 1024 * 1024
var verbose: bool = false

var _manifest: Dictionary = {}       # "sprites/<stem>" -> entry
var _manifest_state: int = ManifestState.NONE
var _manifest_at_ms: int = -MANIFEST_MAX_AGE_MS
var _index: Dictionary = {}          # stem -> {version, bytes, used}
var _pending: Dictionary = {}        # stem -> true while downloading
var _waiting: Dictionary = {}        # stem -> true until the manifest arrives
var _failed: Dictionary = {}         # stem -> Time.get_ticks_msec() of the failure


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func _ready() -> void:
	setup_storage()


func setup_storage() -> void:
	DirAccess.make_dir_recursive_absolute(TMP_DIR)
	_index = {}
	if FileAccess.file_exists(INDEX_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(INDEX_PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			_index = parsed
	# Leftovers of an interrupted download are never published.
	var tmp := DirAccess.open(TMP_DIR)
	if tmp != null:
		for f in tmp.get_files():
			tmp.remove(f)


## Call after the resource server address changes: the next request loads its manifest.
func server_changed() -> void:
	_manifest = {}
	_manifest_state = ManifestState.NONE
	_failed.clear()


func is_enabled() -> bool:
	return client != null and bool(client.call("is_enabled"))


static func valid_stem(stem: String) -> bool:
	if stem.is_empty() or stem.length() > 96:
		return false
	for ch in stem:
		if not (ch == "_" or ch == "-" or (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return true


func has_local(stem: String) -> bool:
	return FileAccess.file_exists("%s/%s.json" % [CACHE_DIR, stem]) and FileAccess.file_exists("%s/%s.png" % [CACHE_DIR, stem])


func is_pending(stem: String) -> bool:
	return _pending.has(stem) or _waiting.has(stem)


## Makes sure the sheet is on the device and current. READY: use the files now. PENDING: a
## download is running; sprite_ready or sprite_failed follows. MISSING: the server has no such
## sheet (or downloads are off, or it failed less than a minute ago).
func request_sprite(stem: String) -> int:
	if not valid_stem(stem):
		return Status.MISSING
	if _pending.has(stem) or _waiting.has(stem):
		return Status.PENDING
	var local := has_local(stem)
	if not is_enabled():
		return Status.READY if local else Status.MISSING
	if _manifest_state != ManifestState.READY or Time.get_ticks_msec() - _manifest_at_ms > MANIFEST_MAX_AGE_MS:
		_load_manifest()
	if _manifest_state != ManifestState.READY:
		if local:
			_touch(stem)
			return Status.READY # offline, or the manifest is still on its way
		if _manifest_state == ManifestState.FAILED:
			return Status.MISSING
		_waiting[stem] = true
		return Status.PENDING
	var raw_entry = _manifest.get("sprites/" + stem)
	var entry: Dictionary = raw_entry if typeof(raw_entry) == TYPE_DICTIONARY else {}
	if entry.is_empty():
		return Status.READY if local else Status.MISSING
	var raw_cached = _index.get(stem)
	var cached: Dictionary = raw_cached if typeof(raw_cached) == TYPE_DICTIONARY else {}
	if local and str(cached.get("version", "")) == str(entry.get("version", "")):
		_touch(stem)
		return Status.READY
	if _failed.has(stem) and Time.get_ticks_msec() - int(_failed[stem]) < RETRY_AFTER_MS:
		return Status.READY if local else Status.MISSING
	_download(stem, entry)
	return Status.PENDING


func _touch(stem: String) -> void:
	if _index.has(stem):
		_index[stem]["used"] = Time.get_unix_time_from_system()


# ---- manifest ----

func _load_manifest() -> void:
	if _manifest_state == ManifestState.LOADING:
		return
	if _manifest_state == ManifestState.FAILED and Time.get_ticks_msec() - _manifest_at_ms < MANIFEST_RETRY_MS:
		return
	_manifest_state = ManifestState.LOADING
	print("[ResourceClient] Connecting to resource server")
	var dest := TMP_DIR + "/manifest.json"
	client.call("fetch", MANIFEST_REL, dest, _on_manifest_fetched.bind(dest))


func _on_manifest_fetched(ok: bool, error: String, _code: int, dest: String) -> void:
	_manifest_at_ms = Time.get_ticks_msec()
	var parsed = null
	if ok:
		parsed = JSON.parse_string(FileAccess.get_file_as_string(dest))
	_remove(dest)
	var resources = parsed.get("resources") if typeof(parsed) == TYPE_DICTIONARY else null
	if not ok or typeof(resources) != TYPE_DICTIONARY or int(parsed.get("schema_version", 0)) != 1:
		push_warning("[AssetCache] Resource server unavailable or invalid manifest: %s" % (error if not ok else "bad manifest"))
		if _manifest.is_empty():
			_manifest_state = ManifestState.FAILED
			var waiting := _waiting.keys()
			_waiting.clear()
			for stem in waiting:
				if has_local(stem):
					sprite_ready.emit(stem)
				else:
					sprite_failed.emit(stem, error if not ok else "invalid manifest")
			return
		_manifest_state = ManifestState.READY # keep using the last good manifest until the next try
	else:
		_manifest = resources
		_manifest_state = ManifestState.READY
		_save_json(MANIFEST_PATH, parsed)
		print("[ResourceClient] Manifest received (%d resources)" % _manifest.size())
		manifest_loaded.emit(_manifest.size())
	var stems := _waiting.keys()
	_waiting.clear()
	for stem in stems:
		var status := request_sprite(stem)
		if status == Status.READY:
			sprite_ready.emit(stem)
		elif status == Status.MISSING:
			sprite_failed.emit(stem, "not on the resource server")
	# Sheets on screen that the server has a newer version of are replaced in the background.
	for stem in SpriteSheet.loaded_stems():
		if _index.has(stem) and not _pending.has(stem):
			request_sprite(stem)


# ---- download, check, publish ----

func _download(stem: String, entry: Dictionary) -> void:
	var files: Array = entry.get("files", [])
	var png := {}
	var meta_file := {}
	for f in files:
		if typeof(f) != TYPE_DICTIONARY:
			continue
		var p := str(f.get("path", ""))
		if p == "sprites/%s.png" % stem:
			png = f
		elif p == "sprites/%s.json" % stem:
			meta_file = f
	if png.is_empty() or meta_file.is_empty():
		_fail(stem, "manifest entry has no PNG + JSON pair")
		return
	print("[AssetCache] %s: %s" % ["Updating" if has_local(stem) else "Cache miss", stem])
	_pending[stem] = true
	var state := {"left": 2, "ok": true, "error": ""}
	for f in [png, meta_file]:
		var rel := str(f["path"])
		var dest := "%s/%s" % [TMP_DIR, rel.get_file()]
		if verbose:
			print("[AssetCache] Downloading %s" % rel.get_extension().to_upper())
		client.call("fetch", rel, dest, _on_file_fetched.bind(stem, entry, state))


func _on_file_fetched(ok: bool, error: String, _code: int, stem: String, entry: Dictionary, state: Dictionary) -> void:
	state["left"] = int(state["left"]) - 1
	if not ok and bool(state["ok"]):
		state["ok"] = false
		state["error"] = error
	if int(state["left"]) > 0:
		return
	if not bool(state["ok"]):
		_cleanup_tmp(stem)
		_fail(stem, str(state["error"]))
		return
	var problem := verify_and_publish(stem, entry)
	if not problem.is_empty():
		_fail(stem, problem)
		return
	_pending.erase(stem)
	_failed.erase(stem)
	SpriteSheet.invalidate(stem)
	print("[AssetCache] Sprite pair cached: %s" % stem)
	sprite_ready.emit(stem)
	enforce_limit()


func _fail(stem: String, reason: String) -> void:
	_pending.erase(stem)
	_failed[stem] = Time.get_ticks_msec()
	push_warning("[AssetCache] %s: %s" % [stem, reason])
	sprite_failed.emit(stem, reason)


## Checks the two files in TMP_DIR against the manifest entry and moves them into CACHE_DIR.
## Returns "" on success, else why it refused (the tmp files are removed either way).
func verify_and_publish(stem: String, entry: Dictionary) -> String:
	var png_tmp := "%s/%s.png" % [TMP_DIR, stem]
	var json_tmp := "%s/%s.json" % [TMP_DIR, stem]
	var problem := _verify(stem, entry, png_tmp, json_tmp)
	if not problem.is_empty():
		_cleanup_tmp(stem)
		return problem
	if verbose:
		print("[AssetCache] Checksum validation successful: %s" % stem)
	var png_final := "%s/%s.png" % [CACHE_DIR, stem]
	var json_final := "%s/%s.json" % [CACHE_DIR, stem]
	# The JSON goes first and comes back last: SpriteSheet only loads a sheet whose JSON exists,
	# so it never pairs a new PNG with an old JSON, even if the app stops half-way.
	_remove(json_final)
	_remove(png_final)
	if DirAccess.rename_absolute(png_tmp, png_final) != OK or DirAccess.rename_absolute(json_tmp, json_final) != OK:
		_cleanup_tmp(stem)
		_remove(png_final)
		_remove(json_final)
		_index.erase(stem)
		_save_json(INDEX_PATH, _index)
		return "could not write to the sprite cache"
	var total := 0
	for f in entry.get("files", []):
		total += int((f as Dictionary).get("size", 0))
	_index[stem] = {"version": str(entry.get("version", "")), "bytes": total, "used": Time.get_unix_time_from_system()}
	_save_json(INDEX_PATH, _index)
	return ""


func _verify(stem: String, entry: Dictionary, png_tmp: String, json_tmp: String) -> String:
	for f in entry.get("files", []):
		var fd := f as Dictionary
		var path := png_tmp if str(fd.get("path", "")).ends_with(".png") else json_tmp
		if not FileAccess.file_exists(path):
			return "download incomplete (%s missing)" % path.get_file()
		var fa := FileAccess.open(path, FileAccess.READ)
		if fa == null:
			return "cannot read %s" % path.get_file()
		var size := fa.get_length()
		fa.close()
		if size != int(fd.get("size", -1)):
			return "size mismatch for %s (%d, expected %d)" % [path.get_file(), size, int(fd.get("size", -1))]
		if FileAccess.get_sha256(path) != str(fd.get("sha256", "")).to_lower():
			return "invalid checksum for %s" % path.get_file()
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(json_tmp))
	if typeof(parsed) != TYPE_DICTIONARY:
		return "invalid JSON"
	var img := Image.new()
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(png_tmp)) != OK or img.is_empty():
		return "invalid PNG"
	var meta_problem := SpriteSheet.validate_meta(parsed, img.get_width(), img.get_height())
	if not meta_problem.is_empty():
		return "invalid sprite metadata: " + meta_problem
	return ""


func _cleanup_tmp(stem: String) -> void:
	_remove("%s/%s.png" % [TMP_DIR, stem])
	_remove("%s/%s.json" % [TMP_DIR, stem])


## Deletes one cached sheet from the device (tests, or a sheet known to be bad).
func forget(stem: String) -> void:
	_remove("%s/%s.json" % [CACHE_DIR, stem])
	_remove("%s/%s.png" % [CACHE_DIR, stem])
	_index.erase(stem)
	_failed.erase(stem)
	_save_json(INDEX_PATH, _index)
	SpriteSheet.invalidate(stem)


## Removes the least recently used sheets above max_cache_bytes, never one that is loaded.
func enforce_limit() -> void:
	var total := 0
	for stem in _index:
		total += int(_index[stem].get("bytes", 0))
	if total <= max_cache_bytes:
		return
	var stems := _index.keys()
	stems.sort_custom(func(a, b): return float(_index[a].get("used", 0)) < float(_index[b].get("used", 0)))
	var in_use := SpriteSheet.loaded_stems()
	for stem in stems:
		if total <= max_cache_bytes:
			break
		if in_use.has(stem) or _pending.has(stem):
			continue
		total -= int(_index[stem].get("bytes", 0))
		_remove("%s/%s.json" % [CACHE_DIR, stem])
		_remove("%s/%s.png" % [CACHE_DIR, stem])
		_index.erase(stem)
		SpriteSheet.invalidate(stem)
	_save_json(INDEX_PATH, _index)


static func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _save_json(path: String, data) -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("[AssetCache] Failed cache write: %s" % path)
		return
	f.store_string(JSON.stringify(data))
	f.close()
	_remove(path)
	DirAccess.rename_absolute(tmp, path)
