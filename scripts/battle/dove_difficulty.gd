extends RefCounted
## Explicit Dove all/difficulty.lua template patcher. Values come from data/difficulty/definition.json.
const PATH := "res://data/difficulty/definition.json"
const Catalog = preload("res://scripts/dove_asset_catalog.gd")
const DEFAULT_LABELS := ["休闲", "普通", "老兵", "不可能"]
static var _definition := {}

static func definition() -> Dictionary:
	if _definition.is_empty():
		var parsed: Dictionary = Catalog.read_json(PATH)
		if not parsed.is_empty(): _definition = parsed
	return _definition

static func label_for(level: int) -> String:
	var labels: Array = definition().get("labels", DEFAULT_LABELS)
	var index := clampi(level, 1, 4) - 1
	return str(labels[index]) if index < labels.size() else DEFAULT_LABELS[index]

static func validate(data: Dictionary) -> String:
	var cfg := definition()
	if cfg.is_empty() or int(cfg.get("schema_version", 0)) != 1:
		return "difficulty definition is missing or invalid"
	if cfg.get("source", {}).get("commit", "") != data.get("source", {}).get("commit", ""):
		return "difficulty source differs from current Dove catalog"
	var factors: Variant = cfg.get("factors", {})
	if not factors is Dictionary:
		return "difficulty factors are missing"
	for key: String in ["soldier_hp_max", "enemy_hp_max", "enemy_speed", "enemy_gold", "tower_gold", "enemy_ranged_attack_cooldown", "enemy_timed_attack_cooldown", "enemy_armor", "hero_xp_gain"]:
		if not factors.get(key) is Array or factors[key].size() != 4:
			return "difficulty factor table is incomplete: " + key
	var level := int(data.get("level", {}).get("difficulty", 2))
	if level < 1 or level > int(cfg.get("max_difficulty", 4)):
		return "unsupported difficulty: " + str(level)
	return ""

static func resolve_table(value: Variant, level: int) -> Variant:
	if not value is Array or value.is_empty(): return value
	# Preserves Dove all/difficulty.lua PT(): a 4-entry table picks entry 4 on Veteran (3).
	if value.size() >= 4 and level == 3:
		return value[3]
	if level >= 1 and level <= value.size():
		return value[level - 1]
	return value[mini(2, value.size() - 1)]

static func _pt(dict: Variant, key: String, level: int) -> bool:
	if not dict is Dictionary or not dict.has(key) or not dict[key] is Array:
		return false
	dict[key] = resolve_table(dict[key], level)
	return true

static func apply(data: Dictionary) -> void:
	var cfg := definition()
	assert(not cfg.is_empty(), "Missing difficulty definition: " + PATH)
	var level := clampi(int(data.get("level", {}).get("difficulty", 2)), 1, int(cfg.get("max_difficulty", 4)))
	var idx := level - 1
	var factors: Dictionary = cfg.factors
	var constants: Dictionary = cfg.constants
	var flying_flag := int(constants.get("F_FLYING", 128))
	var instakill_threshold := float(constants.get("IMPOSSIBLE_INSTAKILL_HP_THRESHOLD", 2000))
	var hp_factor_soldier := float(factors.soldier_hp_max[idx])
	var hp_factor_enemy := float(factors.enemy_hp_max[idx])
	var speed_factor_enemy := float(factors.enemy_speed[idx])
	var gold_factor_enemy := float(factors.enemy_gold[idx])
	var gold_factor_tower := float(factors.tower_gold[idx])
	var armor_factor_enemy := float(factors.enemy_armor[idx])
	var ranged_cd_factor := float(factors.enemy_ranged_attack_cooldown[idx])
	var timed_cd_factor := float(factors.enemy_timed_attack_cooldown[idx])
	var templates: Dictionary = data.templates
	for t: Dictionary in templates.values():
		if t.has("soldier"):
			var hero_stats: Variant = t.get("hero", {}).get("level_stats", {}) if t.get("hero") is Dictionary else {}
			if hero_stats is Dictionary and hero_stats.get("hp_max") is Array:
				var m: Array = hero_stats.hp_max
				for i in range(m.size()):
					m[i] = floori(float(m[i]) * hp_factor_soldier)
			elif t.get("health") is Dictionary and not _pt(t.health, "hp_max", level) and hp_factor_soldier != 1.0:
				if t.health.has("hp_max") and t.health.hp_max != null:
					t.health.hp_max = floori(float(t.health.hp_max) * hp_factor_soldier)
		if t.has("enemy"):
			var health: Variant = t.get("health")
			var hp_max_is_table := _pt(health, "hp_max", level)
			if not hp_max_is_table and health is Dictionary and health.has("hp_max") and hp_factor_enemy != 1.0:
				var raw_hp := float(health.hp_max)
				if level == 4 and raw_hp > instakill_threshold:
					var delta := raw_hp - instakill_threshold
					health.instakill_resistance = 1.0 - (instakill_threshold + delta * exp(-delta / instakill_threshold)) / raw_hp
				var flags := int(t.get("vis", {}).get("flags", 0)) if t.get("vis") is Dictionary else 0
				if (flags & flying_flag) != 0:
					health.hp_max = floori(raw_hp * (0.25 + 0.75 * hp_factor_enemy))
				else:
					health.hp_max = floori(raw_hp * hp_factor_enemy)
			var motion: Variant = t.get("motion")
			if motion is Dictionary and motion.has("max_speed") and not _pt(motion, "max_speed", level) and speed_factor_enemy != 1.0:
				motion.max_speed = float(motion.max_speed) * speed_factor_enemy
			var enemy_comp: Variant = t.get("enemy")
			if enemy_comp is Dictionary and enemy_comp.has("gold") and not _pt(enemy_comp, "gold", level) and gold_factor_enemy != 1.0:
				enemy_comp.gold = floori(float(enemy_comp.gold) * gold_factor_enemy)
			_pt(t.get("death_spawns"), "quantity", level)
			_pt(enemy_comp, "lives_cost", level)
			if health is Dictionary and health.has("armor") and not _pt(health, "armor", level) and armor_factor_enemy != 1.0 and armor_factor_enemy != 0.0:
				health.armor = (float(health.armor) + armor_factor_enemy) / (1.0 + armor_factor_enemy)
			_pt(health, "magic_armor", level)
			_pt(motion, "speed_limit", level)
			if t.get("melee") is Dictionary and t.melee.get("attacks") is Array:
				for a: Variant in t.melee.attacks:
					_pt(a, "damage_max", level)
					_pt(a, "damage_min", level)
					_pt(a, "cooldown", level)
			if t.get("ranged") is Dictionary:
				if t.ranged.has("cooldown") and t.ranged.cooldown != null and not _pt(t.ranged, "cooldown", level) and ranged_cd_factor != 1.0:
					t.ranged.cooldown = ceili(float(t.ranged.cooldown) * ranged_cd_factor)
				if t.ranged.get("attacks") is Array:
					for a: Variant in t.ranged.attacks:
						if a is Dictionary and a.has("cooldown") and a.cooldown != null and not _pt(a, "cooldown", level) and ranged_cd_factor != 1.0:
							a.cooldown = ceili(float(a.cooldown) * ranged_cd_factor)
			if t.get("timed_attacks") is Dictionary and t.timed_attacks.get("list") is Array:
				for a: Variant in t.timed_attacks.list:
					if not a is Dictionary: continue
					for cd_key: String in ["cooldown", "max_cooldown", "min_cooldown"]:
						if a.has(cd_key) and a[cd_key] != null and not _pt(a, cd_key, level) and timed_cd_factor != 1.0:
							a[cd_key] = ceili(float(a[cd_key]) * timed_cd_factor)
					for pt_key: String in ["max_count", "damage_max", "damage_min", "max_clones", "max_per_cast"]:
						_pt(a, pt_key, level)
			_pt(t, "power_block_duration", level)
		if t.get("tower") is Dictionary:
			if t.tower.has("price") and t.tower.price != null and not _pt(t.tower, "price", level) and gold_factor_tower != 1.0:
				t.tower.price = floori(float(t.tower.price) * gold_factor_tower)
		if t.get("aura") is Dictionary:
			_pt(t.aura, "damage_max", level)
			_pt(t.aura, "damage_min", level)
		if t.get("modifier") is Dictionary:
			_pt(t.modifier, "duration", level)
		if t.get("bullet") is Dictionary:
			_pt(t.bullet, "damage_max", level)
			_pt(t.bullet, "damage_min", level)
	if templates.has("necromancer_aura"):
		var necro: Dictionary = templates.necromancer_aura
		if necro.has("min_health_for_knight"):
			necro.min_health_for_knight = float(necro.min_health_for_knight) * hp_factor_enemy
		elif necro.get("aura") is Dictionary and necro.aura.has("min_health_for_knight"):
			necro.aura.min_health_for_knight = float(necro.aura.min_health_for_knight) * hp_factor_enemy
	if templates.has("tower_arcane_wizard"):
		var arcane_powers: Variant = templates.tower_arcane_wizard.get("powers", {})
		var disintegrate: Variant = arcane_powers.get("disintegrate", {}) if arcane_powers is Dictionary else {}
		if disintegrate is Dictionary and disintegrate.get("upper_damage") is Array:
			var upper: Array = disintegrate.upper_damage
			for i in range(mini(3, upper.size())):
				upper[i] = float(upper[i]) * hp_factor_enemy
	if data.get("rules") is Dictionary:
		data.rules.enemy_hp_factor = 1.0
		data.rules.enemy_speed_factor = 1.0
		data.rules.enemy_gold_factor = 1.0
