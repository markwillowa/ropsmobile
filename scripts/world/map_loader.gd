class_name MapLoader
extends Node3D
## Builds a downloaded map in the world: terrain.glb, the shared model GLBs placed from
## objects.json, light and water from environment.json, and MapData from walk.bin.
##
## GLBs are read at run time with GLTFDocument (downloaded files are never imported by the editor).
## Each model is loaded once; its instances share the meshes and materials. Objects are placed a few
## at a time over several frames, so the screen keeps drawing while a big town builds.

signal build_progress(fraction: float, stage: String)

const INSTANCES_PER_FRAME := 40

var map_name := ""
var data: MapData = null
var stats := {}
var _generation := 0
var _light: DirectionalLight3D = null
## The map's sky colour and ambient light; GameWorld puts it on its WorldEnvironment (one per scene).
var environment: Environment = null


## Loads the map from dir (user://maps/<map>) with models from models_dir. Returns true when it is
## ready. A later build() or clear() makes an earlier, still running one stop and return false.
func build(name: String, dir: String, models_dir: String = "user://models") -> bool:
	clear()
	_generation += 1
	var gen := _generation
	var started := Time.get_ticks_msec()
	map_name = name
	build_progress.emit(0.0, "Building world...")
	await get_tree().process_frame
	if gen != _generation:
		return false
	var md := MapData.load_file(dir + "/walk.bin", name)
	if md == null:
		return false
	var objects = _read_json(dir + "/objects.json")
	var env = _read_json(dir + "/environment.json")
	if typeof(objects) != TYPE_DICTIONARY or typeof(env) != TYPE_DICTIONARY \
			or int(objects.get("coord_version", -1)) != MapData.COORD_VERSION:
		push_warning("MapLoader: %s objects.json / environment.json missing or for another version" % name)
		return false

	var terrain := load_glb(dir + "/terrain.glb")
	if terrain == null:
		return false
	terrain.name = "Terrain"
	_prepare_terrain(terrain)
	add_child(terrain)
	print("[MapLoader] %s: terrain loaded in %d ms" % [name, Time.get_ticks_msec() - started])
	build_progress.emit(0.1, "Loading models...")
	await get_tree().process_frame
	if gen != _generation:
		return false

	var templates := {}
	var models: Array = objects.get("models", [])
	var model_count := 0
	for mid in models:
		var glb := load_glb("%s/%s.glb" % [models_dir, mid])
		if glb == null:
			push_warning("MapLoader: model %s is missing; its objects are left out" % mid)
			continue
		templates[mid] = glb
		model_count += 1
		build_progress.emit(0.1 + 0.4 * float(model_count) / maxf(models.size(), 1.0), "Loading models...")
		if model_count % 8 == 0:
			await get_tree().process_frame
			if gen != _generation:
				return false

	var objects_root := Node3D.new()
	objects_root.name = "Objects"
	add_child(objects_root)
	var instances: Array = objects.get("instances", [])
	var placed := 0
	for i in range(instances.size()):
		var inst: Dictionary = instances[i]
		var tpl: Node3D = templates.get(str(inst.get("model", "")))
		var x: Array = inst.get("xform", [])
		if tpl == null or x.size() != 12:
			continue
		var node := tpl.duplicate() as Node3D
		node.transform = Transform3D(Basis(Vector3(x[0], x[1], x[2]), Vector3(x[3], x[4], x[5]), Vector3(x[6], x[7], x[8])),
			Vector3(x[9], x[10], x[11]))
		objects_root.add_child(node)
		placed += 1
		if i % INSTANCES_PER_FRAME == INSTANCES_PER_FRAME - 1:
			build_progress.emit(0.5 + 0.45 * float(i) / maxf(instances.size(), 1.0), "Placing objects...")
			await get_tree().process_frame
			if gen != _generation:
				return false
	for tpl in templates.values():
		(tpl as Node).free()

	_apply_environment(env, md)
	data = md
	MapData.current = md
	stats = {"instances": placed, "unique_models": model_count, "build_ms": Time.get_ticks_msec() - started}
	print("[MapLoader] %s ready: %dx%d cells, %d objects of %d models, %d ms"
		% [name, md.width, md.height, placed, model_count, stats["build_ms"]])
	build_progress.emit(1.0, "Entering %s..." % name)
	return true


## Removes the current map and its resources.
func clear() -> void:
	_generation += 1
	for child in get_children():
		child.queue_free()
	_light = null
	environment = null
	if MapData.current == data:
		MapData.current = null
	data = null
	map_name = ""


## A GLB file on disk as a node tree, or null.
static func load_glb(path: String) -> Node3D:
	if not FileAccess.file_exists(path):
		push_warning("MapLoader: %s is missing" % path)
		return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		push_warning("MapLoader: cannot read %s (error %d)" % [path, err])
		return null
	var scene := doc.generate_scene(state)
	return scene as Node3D


static func _read_json(path: String):
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))


## Terrain lighting is baked into vertex colours: draw them, unshaded, and receive no shadows.
func _prepare_terrain(root: Node) -> void:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := mi as MeshInstance3D
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mesh := mesh_instance.mesh
		if mesh == null:
			continue
		for s in range(mesh.get_surface_count()):
			var mat := mesh.surface_get_material(s) as BaseMaterial3D
			if mat != null:
				mat.vertex_color_use_as_albedo = true
				mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


func _apply_environment(env: Dictionary, md: MapData) -> void:
	var light: Dictionary = env.get("light", {})
	var diffuse: Array = light.get("diffuse", [1, 1, 1])
	var ambient: Array = light.get("ambient", [0.3, 0.3, 0.3])
	var dir: Array = light.get("direction", [0.0, -1.0, 0.0])
	_light = DirectionalLight3D.new()
	_light.name = "MapLight"
	_light.light_color = Color(float(diffuse[0]), float(diffuse[1]), float(diffuse[2]))
	_light.shadow_enabled = false
	# environment.json gives the direction towards the light; the light travels the other way, and
	# always downwards (the sign of RO's light vector is not verified against the real client yet).
	var travel := -Vector3(float(dir[0]), float(dir[1]), float(dir[2])).normalized()
	if travel.y > 0.0:
		travel = -travel
	add_child(_light)
	if travel.length() > 0.01:
		_light.look_at_from_position(Vector3.ZERO, travel, Vector3.UP if absf(travel.y) < 0.99 else Vector3.FORWARD)
	var env_res := Environment.new()
	env_res.background_mode = Environment.BG_COLOR
	env_res.background_color = Color(0.45, 0.62, 0.85)
	env_res.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env_res.ambient_light_color = Color(float(ambient[0]), float(ambient[1]), float(ambient[2]))
	env_res.ambient_light_energy = 1.0
	environment = env_res

	var water: Dictionary = env.get("water", {})
	if bool(water.get("has_water", false)):
		var plane := MeshInstance3D.new()
		plane.name = "Water"
		var pm := PlaneMesh.new()
		pm.size = Vector2(md.width * md.cell_size, md.height * md.cell_size)
		plane.mesh = pm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.2, 0.45, 0.7, 0.6)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		plane.material_override = mat
		plane.position = Vector3(md.width * md.cell_size * 0.5, float(water.get("height", 0.0)), -md.height * md.cell_size * 0.5)
		add_child(plane)
