class_name MapCache
extends Node
## Downloads maps from the resource server on demand: the map's own files (maps/<map>/...) and the
## shared models it requires (models/<id>.glb), as listed in maps/manifest.json and
## models/manifest.json. Each file is checked (size, SHA-256) in user://maps/.tmp before it replaces
## the old copy, so a failed update keeps the last good map. A map is "installed" once every file is
## in place: user://maps/<map>/installed.json records its version, so it opens offline later.
##
## Progress is by bytes. Only one map loads at a time; asking for another one cancels the first
## (its late downloads are ignored). Nothing is downloaded until a map is asked for.

## map_failed reason when the resource server has no build of the map (Main then offers Unstuck).
const NOT_ON_SERVER := "this map is not on the server yet"

signal map_progress(map_name: String, done_bytes: int, total_bytes: int, stage: String)
signal map_ready(map_name: String)
signal map_failed(map_name: String, reason: String)

const ROOT := "user://"
const TMP_DIR := "user://maps/.tmp"
const VERIFIED_PATH := "user://maps/verified.json"
const MANIFEST_MAX_AGE_MS := 10 * 60 * 1000

static var instance: MapCache = null

## ResourceClient (or a fake with fetch() and is_enabled()).
var client: Object = null
## Maps kept on the device in MB; the least recently used others are removed above it. 0 = no limit.
var max_cache_mb: int = 0

var _manifests := {"maps": {}, "models": {}}
var _manifest_at_ms := -MANIFEST_MAX_AGE_MS
var _verified := {}     # rel path -> sha256 of the copy on the device
var _generation := 0
var _current := ""
var _todo := {}         # rel path -> entry, still downloading for the current request
var _partial := {}      # rel path -> bytes received so far
var _done_bytes := 0
var _total_bytes := 0
var _failed_reason := ""


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func _ready() -> void:
	setup_storage()
	if client != null and client.has_signal("download_progress"):
		client.connect("download_progress", _on_download_progress)


func setup_storage() -> void:
	DirAccess.make_dir_recursive_absolute(TMP_DIR)
	DirAccess.make_dir_recursive_absolute("user://models")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(VERIFIED_PATH)) if FileAccess.file_exists(VERIFIED_PATH) else null
	_verified = parsed if typeof(parsed) == TYPE_DICTIONARY else {}


static func map_dir(map_name: String) -> String:
	return "user://maps/%s" % map_name


## True when every file of the map is on the device (from an earlier download).
func is_installed(map_name: String) -> bool:
	var info := _installed_info(map_name)
	if info.is_empty():
		return false
	for rel in info.get("files", []):
		if not FileAccess.file_exists(ROOT + str(rel)):
			return false
	return true


func _installed_info(map_name: String) -> Dictionary:
	var path := map_dir(map_name) + "/installed.json"
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


## Marks a map's files as unchecked so the next request_map downloads them again (used when the
## files on the device could not be read).
func forget(map_name: String) -> void:
	var info := _installed_info(map_name)
	for rel in info.get("files", []):
		_verified.erase(str(rel))
	DirAccess.remove_absolute(map_dir(map_name) + "/installed.json")
	_save_verified()


## Stops waiting for the current map; downloads still in flight are ignored when they finish.
func cancel() -> void:
	_generation += 1
	_current = ""
	_todo.clear()
	_partial.clear()


## Makes sure a map is on the device and current; emits map_progress, then map_ready or map_failed.
func request_map(map_name: String) -> void:
	_generation += 1
	var gen := _generation
	_current = map_name
	_todo.clear()
	_partial.clear()
	_done_bytes = 0
	_total_bytes = 0
	_failed_reason = ""
	map_progress.emit(map_name, 0, 0, "Checking cached resources...")
	if client == null or not bool(client.call("is_enabled")):
		_finish_offline(map_name, gen, "the resource server is not configured")
		return
	if Time.get_ticks_msec() - _manifest_at_ms > MANIFEST_MAX_AGE_MS or _manifests["maps"].is_empty():
		var left := [2]
		var ok_all := [true]
		for cat in ["maps", "models"]:
			var dest := "%s/%s_manifest.json" % [TMP_DIR, cat]
			client.call("fetch", "%s/manifest.json" % cat, dest, func(ok: bool, error: String, _code: int):
				if ok:
					var parsed = JSON.parse_string(FileAccess.get_file_as_string(dest))
					if typeof(parsed) == TYPE_DICTIONARY and typeof(parsed.get("resources")) == TYPE_DICTIONARY:
						_manifests[cat] = parsed["resources"]
					else:
						ok_all[0] = false
				else:
					ok_all[0] = false
					_failed_reason = error
				DirAccess.remove_absolute(dest)
				left[0] -= 1
				if left[0] == 0 and gen == _generation:
					if ok_all[0]:
						_manifest_at_ms = Time.get_ticks_msec()
						_plan(map_name, gen)
					else:
						_finish_offline(map_name, gen, "could not read the map list (%s)" % _failed_reason)
			)
	else:
		_plan(map_name, gen)


func _finish_offline(map_name: String, gen: int, reason: String) -> void:
	if gen != _generation:
		return
	if is_installed(map_name):
		print("[MapCache] %s: %s; using the copy on this device" % [map_name, reason])
		_touch(map_name)
		map_ready.emit(map_name)
	else:
		map_failed.emit(map_name, reason)


func _plan(map_name: String, gen: int) -> void:
	var entry = _manifests["maps"].get("maps/" + map_name)
	if typeof(entry) != TYPE_DICTIONARY:
		map_failed.emit(map_name, NOT_ON_SERVER)
		return
	if int(entry.get("coord_version", -1)) != MapData.COORD_VERSION or int(entry.get("walk_version", -1)) != MapData.WALK_VERSION:
		map_failed.emit(map_name, "the server's map was built for another app version")
		return
	var files: Array = []
	for f in entry.get("files", []):
		files.append(f)
	for req in entry.get("requires", []):
		var dep = _manifests["models"].get(str(req))
		if typeof(dep) != TYPE_DICTIONARY:
			push_warning("[MapCache] %s needs %s, which is not on the server; it will be left out" % [map_name, req])
			continue
		for f in dep.get("files", []):
			files.append(f)
	var all_paths: Array = []
	for f in files:
		var rel := str(f.get("path", ""))
		if not _safe_rel(rel):
			map_failed.emit(map_name, "the map list has a bad path: %s" % rel)
			return
		all_paths.append(rel)
		if FileAccess.file_exists(ROOT + rel) and str(_verified.get(rel, "")) == str(f.get("sha256", "")):
			continue
		if not _todo.has(rel):
			_todo[rel] = f
			_total_bytes += int(f.get("size", 0))
	if _todo.is_empty():
		_install(map_name, str(entry.get("version", "")), all_paths)
		return
	print("[MapCache] %s: %d file(s), %.1f MB to download" % [map_name, _todo.size(), _total_bytes / 1048576.0])
	map_progress.emit(map_name, 0, _total_bytes, "Downloading %s..." % map_name)
	for rel in _todo.keys():
		var f: Dictionary = _todo[rel]
		var tmp := "%s/%s" % [TMP_DIR, str(rel).replace("/", "__")]
		client.call("fetch", rel, tmp, _on_file.bind(map_name, gen, rel, f, tmp, str(entry.get("version", "")), all_paths))


func _on_file(ok: bool, error: String, _code: int, map_name: String, gen: int, rel: String, f: Dictionary,
		tmp: String, version: String, all_paths: Array) -> void:
	if gen != _generation:
		DirAccess.remove_absolute(tmp)
		return
	if not _todo.has(rel):
		return
	var problem := ""
	if not ok:
		problem = error
	else:
		problem = _verify(tmp, f)
		if problem.is_empty():
			var final := ROOT + rel
			DirAccess.make_dir_recursive_absolute(final.get_base_dir())
			if FileAccess.file_exists(final):
				DirAccess.remove_absolute(final)
			if DirAccess.rename_absolute(tmp, final) != OK:
				problem = "could not write %s on the device" % rel
			else:
				_verified[rel] = str(f.get("sha256", ""))
	DirAccess.remove_absolute(tmp)
	if not problem.is_empty():
		_generation += 1 # stop the rest of this request
		_todo.clear()
		_save_verified()
		map_failed.emit(map_name, "%s: %s" % [rel.get_file(), problem])
		return
	_todo.erase(rel)
	_partial.erase(rel)
	_done_bytes += int(f.get("size", 0))
	map_progress.emit(map_name, _done_bytes, _total_bytes, "Downloading %s..." % map_name)
	if _todo.is_empty():
		_save_verified()
		_install(map_name, version, all_paths)


func _verify(path: String, f: Dictionary) -> String:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return "download incomplete"
	var size := fa.get_length()
	fa.close()
	if size != int(f.get("size", -1)):
		return "size mismatch (%d, expected %d)" % [size, int(f.get("size", -1))]
	if FileAccess.get_sha256(path) != str(f.get("sha256", "")).to_lower():
		return "invalid checksum"
	return ""


func _install(map_name: String, version: String, all_paths: Array) -> void:
	var info := {"map": map_name, "version": version, "files": all_paths, "used": Time.get_unix_time_from_system()}
	var fa := FileAccess.open(map_dir(map_name) + "/installed.json", FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(info))
		fa.close()
	map_progress.emit(map_name, _total_bytes, _total_bytes, "Validating map...")
	_enforce_limit(map_name)
	map_ready.emit(map_name)


func _touch(map_name: String) -> void:
	var info := _installed_info(map_name)
	if info.is_empty():
		return
	info["used"] = Time.get_unix_time_from_system()
	var fa := FileAccess.open(map_dir(map_name) + "/installed.json", FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(info))


func _on_download_progress(rel: String, bytes: int, _total: int) -> void:
	if _todo.has(rel):
		_partial[rel] = bytes
		var partial := 0
		for v in _partial.values():
			partial += int(v)
		map_progress.emit(_current, mini(_done_bytes + partial, _total_bytes), _total_bytes, "Downloading %s..." % _current)


func _save_verified() -> void:
	var fa := FileAccess.open(VERIFIED_PATH, FileAccess.WRITE)
	if fa != null:
		fa.store_string(JSON.stringify(_verified))


static func _safe_rel(rel: String) -> bool:
	if rel.is_empty() or rel.begins_with("/") or rel.contains("..") or rel.contains("\\") or rel.contains(":"):
		return false
	return rel.begins_with("maps/") or rel.begins_with("models/")


## Removes the least recently used maps (not keep) above max_cache_mb. Shared models stay.
func _enforce_limit(keep: String) -> void:
	if max_cache_mb <= 0:
		return
	var dir := DirAccess.open("user://maps")
	if dir == null:
		return
	var maps: Array = []
	var total := 0
	for d in dir.get_directories():
		if d.begins_with("."):
			continue
		var info := _installed_info(d)
		var size := 0
		var sub := DirAccess.open(map_dir(d))
		if sub != null:
			for f in sub.get_files():
				var fa := FileAccess.open(map_dir(d) + "/" + f, FileAccess.READ)
				if fa != null:
					size += fa.get_length()
		total += size
		maps.append([float(info.get("used", 0)), d, size])
	maps.sort()
	for m in maps:
		if total <= max_cache_mb * 1048576:
			break
		if m[1] == keep:
			continue
		var sub := DirAccess.open(map_dir(m[1]))
		if sub != null:
			for f in sub.get_files():
				sub.remove(f)
				_verified.erase("maps/%s/%s" % [m[1], f])
		DirAccess.remove_absolute(map_dir(m[1]))
		total -= int(m[2])
		print("[MapCache] removed %s to stay under %d MB" % [m[1], max_cache_mb])
	_save_verified()
