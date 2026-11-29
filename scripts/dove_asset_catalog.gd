class_name DoveAssetCatalog
extends RefCounted
## Lazy access to the installed Dove asset snapshot. No gameplay code is executed.
## Texture regions use physical pixels; logical_size/trim/original_size use Dove units.

const ROOT := "res://assets/kingdom_rush/"
const CATALOG_PATH := ROOT + "catalog.json"

var _catalog: Dictionary = {}
var _groups: Dictionary = {}
var _textures: Dictionary = {}
var _animations: Dictionary = {}
var _exoskeletons: Dictionary = {}
var _static: Dictionary = {}
var _local_root := ROOT


func _init(catalog_path: String = CATALOG_PATH) -> void:
	_local_root = catalog_path.get_base_dir() + "/"
	_catalog = _read_json(catalog_path)
	if not _catalog.is_empty() and int(_catalog.get("schema_version", 0)) != 1:
		push_error("Unsupported Dove asset catalog schema")
		_catalog = {}


func is_available() -> bool:
	return not _catalog.is_empty()


func list_groups() -> Array:
	var names: Array = _catalog.get("groups", {}).keys()
	names.sort()
	return names


func load_group(group: String) -> Dictionary:
	if not _groups.has(group):
		var definition: Dictionary = _catalog.get("groups", {}).get(group, {})
		if definition.is_empty():
			push_error("Unknown Dove atlas group: " + group)
			return {}
		_groups[group] = _read_json(str(definition["path"]))
	return _groups[group]


func _candidate_groups(group: String) -> Array[String]:
	var result: Array[String] = [group]
	var definition: Dictionary = _catalog.get("groups", {}).get(group, {})
	for fallback: Variant in definition.get("fallbacks", []):
		var name := str(fallback)
		if name != "" and not name in result:
			result.append(name)
	return result


func has_frame(group: String, frame_name: String) -> bool:
	for candidate: String in _candidate_groups(group):
		var data: Dictionary = load_group(candidate)
		if data.is_empty():
			continue
		var canonical: String = str(data.get("lookup", {}).get(frame_name, frame_name))
		if data.get("frames", {}).has(canonical):
			return true
	return false


func get_frame(group: String, frame_name: String) -> Dictionary:
	for candidate: String in _candidate_groups(group):
		var data: Dictionary = load_group(candidate)
		if data.is_empty():
			continue
		var canonical: String = str(data.get("lookup", {}).get(frame_name, frame_name))
		var definition: Dictionary = data.get("frames", {}).get(canonical, {})
		if definition.is_empty():
			continue
		var image: Texture2D = get_texture(str(data["texture_directory"]) + str(definition["sheet"]))
		if image == null:
			return {}
		var texture := AtlasTexture.new()
		texture.atlas = image
		texture.region = _rect(definition["region"])
		texture.filter_clip = true
		return {"texture": texture, "name": canonical, "group": candidate,
			"region": texture.region, "source_region": _rect(definition.get("source_region", definition["region"])),
			"logical_size": _vector(definition["logical_size"]),
			"original_size": _vector(definition["original_size"]), "trim": _vector(definition["trim"]),
			"ref_scale": float(definition["ref_scale"])}
	push_error("Unknown Dove frame: %s/%s" % [group, frame_name])
	return {}


func get_texture(path: String) -> Texture2D:
	if not (path.begins_with(ROOT) or path.begins_with(_local_root) or path.begins_with("res://data/battle_shared/")):
		push_error("Texture path is outside the Dove asset directory: " + path)
		return null
	if not _textures.has(path):
		var texture: Texture2D = load(path) as Texture2D
		if texture == null:
			push_error("Failed to load Dove texture: " + path)
			return null
		_textures[path] = texture
	return _textures[path] as Texture2D


func get_animation(animation_name: String) -> Dictionary:
	if _animations.is_empty():
		_animations = _read_json(str(_catalog.get("animations", "")))
	var definition: Dictionary = _animations.get("animations", {}).get(animation_name, {})
	if definition.is_empty():
		push_error("Unknown Dove regular animation: " + animation_name)
		return {}
	var frames: PackedStringArray = []
	for number in definition["frames"]:
		frames.append("%s_%04d" % [definition["prefix"], int(number)])
	return {"fps": float(_animations.get("fps", 30)), "frames": frames}


func get_exoskeleton(exo_name: String) -> Dictionary:
	if not _exoskeletons.has(exo_name):
		var path: String = str(_catalog.get("exoskeletons", {}).get(exo_name, ""))
		if path.is_empty():
			push_error("Unknown Dove composition: " + exo_name)
			return {}
		_exoskeletons[exo_name] = _read_json(path)
	return _exoskeletons[exo_name]


func get_sound(sound_id: String) -> Dictionary:
	var definition: Dictionary = get_static("sounds").get(sound_id, {}).duplicate(true)
	if definition.is_empty():
		push_error("Unknown Dove sound: " + sound_id)
		return {}
	var paths: PackedStringArray = []
	for filename in definition.get("files", []):
		paths.append(str(_catalog["audio_directory"]) + str(filename))
	definition["paths"] = paths
	return definition


func get_static(name: String) -> Dictionary:
	if not _static.has(name):
		var path: String = str(_catalog.get("static", {}).get(name, ""))
		if path.is_empty():
			push_error("Unknown Dove static catalog: " + name)
			return {}
		_static[name] = _read_json(path)
	return _static[name]


func clear_cache() -> void:
	# Existing returned textures remain valid while their callers hold references.
	_groups.clear()
	_textures.clear()
	_animations.clear()
	_exoskeletons.clear()
	_static.clear()


static func _vector(value: Array) -> Vector2:
	return Vector2(float(value[0]), float(value[1]))


static func _rect(value: Array) -> Rect2:
	return Rect2(float(value[0]), float(value[1]), float(value[2]), float(value[3]))


static func json_exists(path: String) -> bool:
	return not path.is_empty() and (FileAccess.file_exists(path) or FileAccess.file_exists(path + ".gz"))


static func read_json_text(path: String) -> String:
	if path.is_empty():
		return ""
	if FileAccess.file_exists(path):
		return FileAccess.get_file_as_string(path)
	var gz := path + ".gz"
	if FileAccess.file_exists(gz):
		var raw := FileAccess.get_file_as_bytes(gz)
		if raw.is_empty():
			return ""
		var unpacked := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
		return unpacked.get_string_from_utf8() if not unpacked.is_empty() else ""
	return ""


static func read_json(path: String) -> Dictionary:
	var text := read_json_text(path)
	if text.is_empty():
		return {}
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return {}
	return json.data


static func _read_json(path: String) -> Dictionary:
	if not json_exists(path):
		push_error("Missing Dove data file: " + path)
		return {}
	var text := read_json_text(path)
	var json := JSON.new()
	var error: Error = json.parse(text)
	if error != OK or not json.data is Dictionary:
		push_error("Invalid Dove JSON: %s (line %d: %s)" % [path, json.get_error_line(), json.get_error_message()])
		return {}
	return json.data
