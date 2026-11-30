extends RefCounted
## Read-only unit presentation shared by input picking and the HUD. Selection
## never takes ownership of a live entity and expires on death/removal.
const DamageFactors = preload("res://scripts/battle/dove_damage_factors.gd")

static func pick(units: Array, templates: Dictionary, point: Vector2) -> int:
	var candidates := units.filter(func(u): return u.hp > 0 and u.get("can_click",true) and not u.get("hidden", false) and templates[u.template].get("ui", {}).get("can_select", false))
	candidates.sort_custom(func(a, b): return a.pos.y < b.pos.y)
	for unit: Dictionary in candidates:
		var area: Dictionary = unit.get("click_rect",templates[unit.template].ui.click_rect)
		if Rect2(unit.pos + Vector2(area.pos.x, area.pos.y), Vector2(area.size.x, area.size.y)).has_point(point): return unit.id
	return 0

static func snapshot(unit: Dictionary, templates: Dictionary, strings: Dictionary) -> Dictionary:
	if unit.is_empty() or unit.hp <= 0: return {}
	var t: Dictionary = unit.get("combat_template",templates[unit.template])
	var info: Dictionary = t.get("info", {})
	var name_key: String = str(info.get("i18n_key", str(unit.template).to_upper())) + "_NAME"
	var melee_attacks: Array = t.get("melee", {}).get("attacks", [{}])
	var attack: Dictionary = melee_attacks[2] if unit.get("is_bear", false) and melee_attacks.size() >= 3 else melee_attacks[0]
	var factor: float = DamageFactors.value(unit, templates[unit.template])
	var damage_min := roundf((float(attack.get("damage_min", 0)) + float(unit.get("melee_damage_min_bonus", 0))) * factor)
	var damage_max := roundf((float(attack.get("damage_max", 0)) + float(unit.get("melee_damage_max_bonus", 0))) * factor)
	var cooldown: Variant = float(t.melee.cooldown) if attack.get("shared_cooldown", false) and t.get("melee", {}).has("cooldown") else attack.get("cooldown", 0)
	var ranged_min := 0.0
	var ranged_max := 0.0
	var ranged_cooldown := 0.0
	if t.has("ranged") and not unit.get("is_bear", false):
		for ra: Dictionary in t.ranged.get("attacks", []):
			if not ra.get("disabled", false) and ra.has("bullet") and templates.has(ra.bullet):
				var rb: Dictionary = templates[ra.bullet].bullet
				var inc: float = float(rb.get("damage_inc", 0)) * int(ra.get("level", 0))
				ranged_min = roundf((float(rb.get("damage_min", 0)) + inc) * factor)
				ranged_max = roundf((float(rb.get("damage_max", 0)) + inc) * factor)
				ranged_cooldown = float(ra.get("cooldown", 0))
				break
	return {"id": unit.id, "name": unit.get("display_name", strings.get(name_key, name_key)), "portrait": unit.get("portrait", info.get("portrait", "")),
		"hp": unit.hp, "hp_max": unit.max_hp, "damage_min": damage_min, "damage_max": damage_max,
		"cooldown": cooldown, "ranged_damage_min": ranged_min, "ranged_damage_max": ranged_max, "ranged_cooldown": ranged_cooldown,
		"armor": unit.get("armor", t.health.armor), "magic_armor": unit.get("magic_armor", t.health.magic_armor),
		"immune": int(t.health.get("immune_to", 0)), "enemy": t.has("enemy"), "lives": t.get("enemy", {}).get("lives_cost", 0),
		"respawn": unit.get("respawn_override", t.health.dead_lifetime), "speed": float(t.motion.max_speed)+float(unit.get("speed_bonus",0))}

static func armor_text(value: float, immune: bool = false) -> String:
	if immune: return "免疫"
	if value <= 0: return "无"
	return str(int(value * 100))
