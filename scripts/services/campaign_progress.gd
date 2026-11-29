extends RefCounted
## A Dove v3 per-generation slot session with lossless auto-migration from v1.
signal changed
signal notice_changed(message: String)
const SCHEMA_VERSION := 3
const DEFAULT_GEN := "kr1"
const DEFAULT_PATH := "user://saves/slot_1.json"
const DEFINITION := "res://data/map_kr1/definition.json"
const SLOT_DEFINITION := "res://data/save/definition.json"
const HERO_DEFINITION := "res://data/heroes/definition.json"
const OBSOLETE_KEYS := ["unmigrated_levels", "gems", "bag", "status", "achievements", "achivements", "achievement_counters", "achievements_counters", "upgrade_line_key", "upgrade_list_id"]
const CampaignLevels = preload("res://scripts/services/campaign_levels.gd")
const Upgrades = preload("res://scripts/battle/dove_upgrades.gd")
const Catalog = preload("res://scripts/dove_asset_catalog.gd")
var data := {}
var rules := {}
var legacy := {}
var definition: Dictionary
var hero_definition: Dictionary
var hero_rows := {}
var notice := ""
var path := DEFAULT_PATH
var save_allowed := true
var max_stars := 0
# Views into the active generation bucket; no secondary progression representation.
var levels: Dictionary:
	get: return _gen_levels(generation_id())
	set(value):
		if not data.has("levels") or not data.levels is Dictionary: data.levels = {}
		data.levels[generation_id()] = value
var heroes: Dictionary:
	get: return data.heroes
var unlocked: Array[int]:
	get:
		var ids: Array[int] = []
		var gen := generation_id()
		for id: int in _gen_levels(gen):
			if _in_generation(id, gen): ids.append(id)
		ids.sort()
		return ids

static func stars_for(lives: int) -> int:
	return 3 if lives >= 18 else (2 if lives >= 6 else (1 if lives > 0 else 0))

static func read_json(filename: String) -> Dictionary:
	if filename.begins_with("res://"):
		return Catalog.read_json(filename)
	if not FileAccess.file_exists(filename): return {}
	var parsed := JSON.new()
	return parsed.data if parsed.parse(FileAccess.get_file_as_string(filename)) == OK and parsed.data is Dictionary else {}

static func _valid_level_row(row: Variant) -> bool:
	if not row is Dictionary: return false
	for key: Variant in row:
		if str(key) not in ["stars", "1", "2", "3"]: continue
		var v: Variant = row[key]
		if not (v is int or v is float) or not is_finite(float(v)) or float(v) != int(v): return false
		if int(v) < (0 if str(key) == "stars" else 1) or int(v) > (3 if str(key) == "stars" else 4): return false
	return true

static func _valid_common(value: Dictionary) -> bool:
	if not value.get("heroes") is Dictionary or not value.heroes.get("selected") is Array: return false
	if not value.get("seen") is Dictionary or not value.get("locked_towers") is Array: return false
	if value.has("last_victory") and not value.last_victory is Dictionary: return false
	if value.has("difficulty"):
		var diff: Variant = value.difficulty
		if not (diff is int or diff is float) or not is_finite(float(diff)) or float(diff) != int(diff) or int(diff) < 1 or int(diff) > 4: return false
	for tower: Variant in value.locked_towers:
		if not tower is String: return false
	return true

static func valid_v1(value: Dictionary) -> bool:
	if int(value.get("schema_version", 0)) != 1: return false
	if not value.get("upgrade_list_id") is String: return false
	for key in ["levels", "upgrades", "bag"]:
		if not value.get(key) is Dictionary: return false
	if not _valid_common(value): return false
	if not value.get("last_generation") is float and not value.get("last_generation") is int: return false
	for id: Variant in value.levels:
		if not str(id).is_valid_int() or int(id) <= 0 or not _valid_level_row(value.levels[id]): return false
	return true

static func valid(value: Dictionary) -> bool:
	if int(value.get("schema_version", 0)) != SCHEMA_VERSION: return false
	if not _valid_common(value): return false
	var last_gen: Variant = value.get("last_generation")
	if not last_gen is String or str(last_gen).is_empty(): return false
	if not value.get("levels") is Dictionary or not value.get("upgrades") is Dictionary: return false
	for gen_id: Variant in value.levels:
		if not gen_id is String or str(gen_id).is_empty() or not value.levels[gen_id] is Dictionary: return false
		var bucket: Dictionary = value.levels[gen_id]
		for id: Variant in bucket:
			if not str(id).is_valid_int() or int(id) <= 0 or not _valid_level_row(bucket[id]): return false
	for gen_id: Variant in value.upgrades:
		if not gen_id is String or str(gen_id).is_empty() or not value.upgrades[gen_id] is Dictionary: return false
		var entry: Dictionary = value.upgrades[gen_id]
		if not entry.get("list_id") is String: return false
		if not entry.get("levels") is Dictionary: return false
	return true

static func valid_any(value: Dictionary) -> bool:
	return valid(value) or valid_v1(value)

static func _decode_level_bucket(raw_bucket: Dictionary) -> Dictionary:
	var decoded := {}
	for id: Variant in raw_bucket:
		var row := {}
		for key: Variant in raw_bucket[id]:
			row[int(key) if str(key).is_valid_int() else key] = raw_bucket[id][key]
		decoded[int(id)] = row
	return decoded

static func decode(value: Dictionary) -> Dictionary:
	var out := value.duplicate(true)
	var decoded_gens := {}
	for gen_id: Variant in out.levels:
		decoded_gens[str(gen_id)] = _decode_level_bucket(out.levels[gen_id])
	out.levels = decoded_gens
	return out

func _legacy_to_ref(global_id: int) -> Dictionary:
	for r: Dictionary in legacy.get("ranges", []):
		var from_id := int(r.from)
		var to_id := int(r.to)
		if global_id >= from_id and global_id <= to_id:
			return {"gen_id": str(r.gen_id), "level_idx": int(r.local_from) + (global_id - from_id)}
	return {}

func _migrate_v1(raw_v1: Dictionary, base_template: Dictionary) -> Dictionary:
	var migrated := decode(base_template)
	for key: Variant in raw_v1:
		var skey := str(key)
		if skey in ["schema_version", "levels", "upgrades", "last_generation", "last_victory", "heroes", "seen", "locked_towers"] or skey in OBSOLETE_KEYS:
			continue
		migrated[skey] = raw_v1[key].duplicate(true) if raw_v1[key] is Dictionary or raw_v1[key] is Array else raw_v1[key]
	migrated.schema_version = SCHEMA_VERSION
	var gen_map: Dictionary = legacy.get("gen_map", {"1": "kr1", "2": "kr2", "3": "kr3", "5": "kr5", "6": "kr6"})
	migrated.last_generation = str(gen_map.get(str(int(raw_v1.get("last_generation", 1))), DEFAULT_GEN))
	migrated.heroes = raw_v1.heroes.duplicate(true)
	migrated.seen = raw_v1.seen.duplicate(true)
	migrated.locked_towers = raw_v1.locked_towers.duplicate(true)
	# Migrate flat global level records into per-generation buckets via Dove legacy.lua ranges.
	var gen_buckets := {}
	for gen_id: String in migrated.levels:
		gen_buckets[gen_id] = {}
	for raw_id: Variant in raw_v1.levels:
		var global_id := int(raw_id)
		var ref := _legacy_to_ref(global_id)
		if ref.is_empty(): continue
		var target_gen: String = ref.gen_id
		if not gen_buckets.has(target_gen): gen_buckets[target_gen] = {}
		var row := {}
		for k: Variant in raw_v1.levels[raw_id]:
			row[int(k) if str(k).is_valid_int() else k] = raw_v1.levels[raw_id][k]
		gen_buckets[target_gen][int(ref.level_idx)] = row
	for gen_id: String in migrated.levels:
		if not gen_buckets[gen_id].is_empty():
			migrated.levels[gen_id] = gen_buckets[gen_id]
	# Migrate single global upgrade state into the active generation (default kr1).
	var target_up_gen: String = migrated.last_generation if migrated.upgrades.has(migrated.last_generation) else DEFAULT_GEN
	if not migrated.upgrades.has(target_up_gen):
		migrated.upgrades[target_up_gen] = {"list_id": "1", "levels": {}}
	migrated.upgrades[target_up_gen].list_id = str(raw_v1.upgrade_list_id)
	migrated.upgrades[target_up_gen].levels = raw_v1.upgrades.duplicate(true)
	if raw_v1.has("last_victory") and raw_v1.last_victory is Dictionary:
		var lv: Dictionary = raw_v1.last_victory.duplicate(true)
		if lv.has("level_idx") and not lv.has("gen_id"):
			var ref := _legacy_to_ref(int(lv.level_idx))
			if not ref.is_empty():
				lv.gen_id = ref.gen_id
				lv.level_idx = int(ref.level_idx)
		migrated.last_victory = lv
	return migrated

func initialize(save_path: String = DEFAULT_PATH) -> void:
	path = save_path; save_allowed = true; _notice("")
	var exported := read_json(SLOT_DEFINITION)
	rules = exported.generations
	legacy = exported.get("legacy", {})
	max_stars = int(exported.max_stars)
	data = decode(exported.template)
	definition = read_json(DEFINITION)
	hero_definition = read_json(HERO_DEFINITION); hero_rows.clear()
	for row: Dictionary in hero_definition.heroes: hero_rows[row.name] = row
	var loaded := read_json(path)
	if int(loaded.get("schema_version", 0)) > SCHEMA_VERSION:
		save_allowed = false; _notice("存档来自较新版本，本次进度暂不写入该文件。"); return
	var migrated_v1 := false
	var v1_source := path
	if not valid_any(loaded) and (FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")):
		loaded = read_json(path + ".bak")
		v1_source = path + ".bak"
		_notice("进度文件无法读取，已恢复备份。" if valid_any(loaded) else "存档无法读取，原文件已保留。")
		if not valid_any(loaded): save_allowed = false; return
	if valid(loaded):
		data = decode(loaded)
	elif valid_v1(loaded):
		if FileAccess.file_exists(v1_source) and not FileAccess.file_exists(path + ".bak_v1"):
			DirAccess.copy_absolute(v1_source, path + ".bak_v1")
		data = _migrate_v1(loaded, exported.template)
		migrated_v1 = true
	if not rules.has(str(data.get("last_generation", ""))):
		data.last_generation = DEFAULT_GEN
	_ensure_gen_buckets(generation_id())
	var selected: Array = []
	for id: Variant in heroes.selected:
		if id is String and is_hero_unlocked(id) and not id in selected and selected.size() < 2: selected.append(id)
	heroes.selected = selected
	if migrated_v1:
		save()

func generation_id() -> String:
	var gen := str(data.get("last_generation", DEFAULT_GEN))
	return gen if rules.has(gen) else DEFAULT_GEN

func generation_max_stars(gen_id: String = "") -> int:
	var gen := generation_id() if gen_id.is_empty() else gen_id
	return int(rules.get(gen, {}).get("max_stars", max_stars))

func _ensure_gen_buckets(gen_id: String) -> void:
	if not data.has("levels") or not data.levels is Dictionary: data.levels = {}
	if not data.levels.has(gen_id) or not data.levels[gen_id] is Dictionary: data.levels[gen_id] = {1: {}}
	if not data.has("upgrades") or not data.upgrades is Dictionary: data.upgrades = {}
	if not data.upgrades.has(gen_id) or not data.upgrades[gen_id] is Dictionary:
		data.upgrades[gen_id] = {"list_id": "1", "levels": Upgrades.levels({})}

func _gen_levels(gen_id: String) -> Dictionary:
	if not data.has("levels") or not data.levels is Dictionary: return {}
	if not data.levels.has(gen_id) or not data.levels[gen_id] is Dictionary:
		data.levels[gen_id] = {}
	return data.levels[gen_id]

func generation_upgrades(gen_id: String = "") -> Dictionary:
	var gen := generation_id() if gen_id.is_empty() else gen_id
	_ensure_gen_buckets(gen)
	return data.upgrades[gen]

func current_upgrade_levels(gen_id: String = "") -> Dictionary:
	var bucket := generation_upgrades(gen_id)
	return bucket.get("levels", {}) if bucket.get("levels") is Dictionary else {}

func _gen_key(generation: Variant) -> String:
	if generation is String: return generation if rules.has(generation) else DEFAULT_GEN
	var gen_map: Dictionary = legacy.get("gen_map", {"1": "kr1", "2": "kr2", "3": "kr3", "5": "kr5", "6": "kr6"})
	return str(gen_map.get(str(int(generation)), DEFAULT_GEN))

func _in_generation(id: int, generation: Variant) -> bool:
	var gen := _gen_key(generation)
	for group: Array in rules.get(gen, {}).get("level_ranges", []):
		if id >= int(group[0]) and id <= int(group[-1]): return true
	return false

func hero(id: String) -> Dictionary: return hero_rows.get(id, {})
func selected_hero_ids() -> Array[String]:
	var ids: Array[String] = []; ids.assign(heroes.selected); return ids
func is_hero_unlocked(id: String) -> bool:
	var row := hero(id)
	if row.is_empty(): return false
	var avail: Variant = row.get("available")
	if avail is Dictionary:
		var mode := str(avail.get("mode", "default"))
		if mode == "default": return true
		if mode == "level":
			var gen := str(avail.get("gen", DEFAULT_GEN))
			return int(record(int(avail.get("level", 1)), gen).get("stars", 0)) > 0
		return false
	if row.has("available_level"):
		return int(record(int(row.available_level), DEFAULT_GEN).get("stars", 0)) > 0
	return true
func select_hero(id: String) -> bool:
	if not is_hero_unlocked(id) or id in heroes.selected: return false
	if heroes.selected.size() == 2: heroes.selected[1] = id
	else: heroes.selected.append(id)
	save(); changed.emit(); return true
func deselect_hero(id: String) -> bool:
	if not id in heroes.selected: return false
	heroes.selected.erase(id); save(); changed.emit(); return true
func is_unlocked(id: int, gen_id: String = "") -> bool:
	var gen := generation_id() if gen_id.is_empty() else gen_id
	return _gen_levels(gen).has(id)
func difficulty() -> int: return clampi(int(data.get("difficulty", 2)), 1, 4)
func set_difficulty(value: int) -> bool:
	if value < 1 or value > 4: return false
	if data.has("difficulty") and int(data.difficulty) == value: return false
	data.difficulty = value; save(); changed.emit(); return true
func cycle_difficulty() -> int:
	var next := (difficulty() % 4) + 1
	set_difficulty(next); return next
func is_playable(id: int, mode: int = 1, difficulty_level: int = 2) -> bool:
	return Upgrades.slot_error(data, generation_id()).is_empty() and is_unlocked(id) and CampaignLevels.supports(id, mode, difficulty_level) and (mode == 1 or int(record(id).get("stars", 0)) >= 3)

func upgrade_summary() -> Dictionary:
	var gen := generation_id()
	var error := Upgrades.slot_error(data, gen)
	var bought := Upgrades.levels(current_upgrade_levels(gen)) if error.is_empty() else {}
	var spent := Upgrades.spent(bought)
	var maximum := 0
	for tech: Dictionary in Upgrades.definition().techs.values(): maximum += int(tech.price)
	return {"supported": error.is_empty(), "error": error, "levels": bought, "spent": spent, "total": total_stars(), "available": maxi(0, total_stars() - spent), "hint_available": maxi(0, mini(total_stars(), maximum) - spent)}

func set_upgrade_level(branch: String, target: int) -> bool:
	var gen := generation_id()
	if not Upgrades.slot_error(data, gen).is_empty() or branch not in Upgrades.definition().classes or target < 0 or target > 6: return false
	var next := Upgrades.levels(current_upgrade_levels(gen))
	if int(next[branch]) == target: return false
	next[branch] = target
	return restore_upgrades(next)

func restore_upgrades(snapshot: Dictionary) -> bool:
	var gen := generation_id()
	if not Upgrades.slot_error(data, gen).is_empty(): return false
	if not Upgrades.slot_error({"list_id": "1", "levels": snapshot}).is_empty(): return false
	var next := Upgrades.levels(snapshot)
	if Upgrades.spent(next) > total_stars(): return false
	# Preserve unrecognized keys from other/future versions of the slot format.
	var bucket := generation_upgrades(gen)
	bucket.levels.merge(next, true)
	save(); changed.emit(); return true

func reset_upgrades() -> bool:
	return restore_upgrades({})

func record(id: int, gen_id: String = "") -> Dictionary:
	var gen := generation_id() if gen_id.is_empty() else gen_id
	return _gen_levels(gen).get(id, {})

func mark_seen(id: String) -> bool:
	if id.is_empty() or data.seen.get(id, false): return false
	data.seen[id] = true; return true

func is_enemy_seen(template_name: String) -> bool:
	return bool(data.get("seen", {}).get(template_name, false))

func is_tower_unlocked(tower_name: String) -> bool:
	return tower_name not in data.get("locked_towers", [])

func flush_seen(seen: Dictionary) -> void:
	var dirty := false
	for id: String in seen:
		if seen[id]: dirty = mark_seen(id) or dirty
	if dirty: save()

func total_stars_in(gen_id: String) -> int:
	var total := 0
	for row: Dictionary in _gen_levels(gen_id).values():
		total += int(row.get("stars", 0)) + int(row.has(2)) + int(row.has(3))
	return total

func total_stars() -> int:
	return total_stars_in(generation_id())

func summary() -> Dictionary:
	var row := {"stars": 0, "heroic": 0, "iron": 0}
	for gen_id: String in rules:
		for level: Dictionary in _gen_levels(gen_id).values():
			row.stars += int(level.get("stars", 0)) + int(level.has(2)) + int(level.has(3))
			row.heroic += int(level.has(2)); row.iron += int(level.has(3))
	var victory: Dictionary = data.get("last_victory", {})
	if not _valid_victory(victory): return row
	var vgen := _victory_gen(victory)
	var level := record(int(victory.level_idx), vgen); var mode := int(victory.level_mode)
	if mode == 1: row.stars += maxi(0, int(victory.stars) - int(level.get("stars", 0)))
	elif not level.has(mode):
		row.stars += 1; row["heroic" if mode == 2 else "iron"] += 1
	return row

func _victory_gen(victory: Dictionary) -> String:
	var gen := str(victory.get("gen_id", generation_id()))
	return gen if rules.has(gen) else generation_id()

func _valid_victory(victory: Dictionary) -> bool:
	for key in ["level_idx", "level_mode", "level_difficulty", "stars"]:
		var value: Variant = victory.get(key)
		if not (value is int or value is float) or not is_finite(float(value)) or float(value) != int(value): return false
	var vgen := _victory_gen(victory)
	return is_unlocked(int(victory.level_idx), vgen) and int(victory.level_mode) in [1, 2, 3] and int(victory.level_difficulty) in [1, 2, 3, 4] and int(victory.stars) in [1, 2, 3] and victory.get("unlock_towers") is Array and victory.unlock_towers.all(func(tower): return tower is String)

func record_result(outcome: Dictionary) -> bool:
	if outcome.get("result", "") == "defeat":
		var had := data.has("last_victory")
		data.erase("last_victory"); save(); changed.emit(); return had
	var id := int(outcome.get("level_id", 0))
	var mode := int(outcome.get("mode", 0))
	var gen := _gen_key(outcome.get("gen_id", outcome.get("generation", generation_id())))
	if outcome.get("result", "") != "victory" or mode not in [1, 2, 3] or not is_unlocked(id, gen) or not _in_generation(id, gen): return false
	var stars := stars_for(int(outcome.get("lives", 0))) if mode == 1 else (1 if int(outcome.get("lives", 0)) > 0 else 0)
	if stars == 0: return false
	var victory := {"gen_id": gen, "level_idx": id, "level_mode": int(outcome.mode), "level_difficulty": clampi(int(outcome.get("difficulty", 2)), 1, 4), "stars": stars, "unlock_towers": outcome.get("unlock_towers", []).duplicate()}
	if data.get("last_victory", {}) == victory: return false
	data.last_victory = victory; save(); changed.emit(); return true

func enter_map() -> Dictionary:
	var changes := {"stars": {}, "unlocked": [], "heroic": [], "iron": []}
	var dirty := data.has("last_victory")
	var victory: Dictionary = data.get("last_victory", {})
	if _valid_victory(victory):
		var vgen := _victory_gen(victory)
		var id := int(victory.level_idx); var mode := int(victory.level_mode)
		var row := record(id, vgen); var before := int(row.get("stars", 0))
		if mode == 1 and int(victory.stars) > before:
			row.stars = int(victory.stars)
			changes.stars[str(id)] = {"before": before, "after": int(victory.stars)}
		if mode != 1 and not row.has(mode): changes["heroic" if mode == 2 else "iron"].append(id)
		row[mode] = maxi(int(row.get(mode, 0)), int(victory.level_difficulty))
		for tower: String in victory.unlock_towers: data.locked_towers.erase(tower)
	data.erase("last_victory")
	# Same range-based progression as U.unlock_next_levels_in_ranges. Unlocks
	# persist as empty records, independently of available scenes/resources.
	var gen := generation_id()
	var config: Dictionary = rules.get(gen, {})
	var groups: Array = config.get("level_ranges", [])
	if not groups.is_empty():
		if not is_unlocked(int(groups[0][0]), gen): _unlock(int(groups[0][0]), changes, gen)
		if record(int(config.main_campaign_last), gen).has(1):
			for group: Array in groups.slice(1):
				if not is_unlocked(int(group[0]), gen): _unlock(int(group[0]), changes, gen)
		for group: Array in groups:
			if group.size() < 2: continue
			for id in range(int(group[0]), int(group[1])):
				if record(id, gen).has(1) and not is_unlocked(id + 1, gen):
					_unlock(id + 1, changes, gen); break
	if dirty or not changes.unlocked.is_empty(): save(); changed.emit()
	return changes

func _unlock(id: int, changes: Dictionary, gen_id: String = "") -> void:
	var gen := generation_id() if gen_id.is_empty() else gen_id
	_gen_levels(gen)[id] = {}; changes.unlocked.append(id)

func save() -> bool:
	if not save_allowed: return false
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null: _notice("进度已在本次游戏中生效，但无法保存到本地。"); return false
	file.store_string(JSON.stringify(data)); file.flush()
	var error := file.get_error(); file.close()
	if error != OK: _notice("进度写入失败，本次游戏仍可继续。"); return false
	if valid_any(read_json(path)) and DirAccess.copy_absolute(path, path + ".bak") != OK:
		_notice("进度备份失败，本次游戏仍可继续。"); return false
	if DirAccess.rename_absolute(path + ".tmp", path) != OK:
		_notice("进度保存失败，本次游戏仍可继续。"); return false
	_notice("浏览器未开启本地存储，本次进度可能无法保留。" if OS.has_feature("web") and not OS.is_userfs_persistent() else "")
	return true

func _notice(value: String) -> void:
	notice = value; notice_changed.emit(value)
