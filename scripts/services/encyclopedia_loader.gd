extends Node
## On-demand encyclopedia textures, definition, and sound loader (isolated from map bootstrap).
const Catalog = preload("res://scripts/dove_asset_catalog.gd")
const MANIFEST := "res://data/encyclopedia/manifest.json"
const DEFINITION := "res://data/encyclopedia/definition.json"
const CATALOG := "res://data/encyclopedia/catalog.json"

signal progress_changed(done: int, total: int)

var catalog: RefCounted
var definition := {}
var loaded := false
var loading := false
var error_message := ""


func initialize(manifest_path: String = MANIFEST) -> bool:
	if loading:
		return false
	loading = true
	loaded = false
	error_message = ""
	var packs := get_tree().get_first_node_in_group("content_packs")
	if packs != null:
		packs.progress_changed.connect(_pack_progress)
		var ready: bool = await packs.ensure_bundle("encyclopedia")
		packs.progress_changed.disconnect(_pack_progress)
		if not ready:
			return _fail(packs.error_message)
	if catalog != null:
		catalog.clear_cache()
	catalog = Catalog.new(CATALOG)
	var manifest: Dictionary = Catalog.read_json(manifest_path)
	if manifest.is_empty() or int(manifest.get("schema_version", 0)) != 1 or not manifest.get("resources") is Array:
		return _fail("图鉴资源清单无效")
	if not Catalog.json_exists(DEFINITION):
		return _fail("图鉴目录缺失")
	definition = Catalog.read_json(DEFINITION)
	if not _validate_definition(definition):
		definition = {}
		return _fail("图鉴目录数据无效")
	if not catalog.is_available() or catalog.load_group("encyclopedia").get("frames", {}).is_empty():
		return _fail("图鉴图集目录无效")
	var paths: Array = manifest.resources
	for i in paths.size():
		progress_changed.emit(i, paths.size())
		await get_tree().process_frame
		if not is_inside_tree():
			loading = false
			return false
		var path: String = paths[i]
		if not ResourceLoader.exists(path):
			return _fail("图鉴资源缺失：" + path)
		if path.ends_with(".png"):
			if catalog.get_texture(path) == null:
				return _fail("图鉴图片无法读取：" + path)
		elif load(path) == null:
			return _fail("图鉴资源无法读取：" + path)
	loading = false
	loaded = true
	progress_changed.emit(paths.size(), paths.size())
	return true


func _validate_definition(doc: Dictionary) -> bool:
	if doc.is_empty() or int(doc.get("schema_version", 0)) != 1:
		return false
	if not doc.get("towers") is Array or doc.towers.is_empty():
		return false
	if not doc.get("creeps") is Array or doc.creeps.is_empty():
		return false
	var tower_ids: Array = []
	for row: Variant in doc.towers:
		if not row is Dictionary:
			return false
		var tid := str(row.get("name", ""))
		if tid.is_empty() or tid in tower_ids:
			return false
		tower_ids.append(tid)
	if tower_ids != doc.get("tower_ids", []):
		return false
	var creep_ids: Array = []
	for row: Variant in doc.creeps:
		if not row is Dictionary:
			return false
		var cid := str(row.get("template_name", ""))
		if cid.is_empty() or cid in creep_ids:
			return false
		creep_ids.append(cid)
	if creep_ids != doc.get("creep_ids", []):
		return false
	return true


func _pack_progress(done: int, total: int, _message: String) -> void:
	progress_changed.emit(done, total)


func _fail(message: String) -> bool:
	error_message = message
	loading = false
	return false


func _exit_tree() -> void:
	if catalog != null:
		catalog.clear_cache()
	catalog = null
	definition = {}
