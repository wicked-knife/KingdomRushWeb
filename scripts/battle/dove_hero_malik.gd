extends RefCounted
## Malik Hammerfury (hero_malik) combat adapter.
## Explicit source attacks (melee, smash, fissure) and fissure aura propagation.
const Targets = preload("res://scripts/battle/dove_targeting.gd")

static func level_up(sim, hero: Dictionary) -> void:
	var t: Dictionary = sim.templates[hero.template]
	var level: int = int(hero.hero.level)
	var stats: Dictionary = hero.hero.level_stats
	hero.max_hp = float(stats.hp_max[level - 1])
	hero.hp = hero.max_hp
	hero.armor = clampf(float(stats.armor[level - 1]) + float(t.health.get("armor_buff", 0)), 0, 1 if float(stats.armor[level - 1]) >= 1 else 0.99)
	for index in [0, 1]:
		t.melee.attacks[index].damage_min = stats.melee_damage_min[level - 1]
		t.melee.attacks[index].damage_max = stats.melee_damage_max[level - 1]
	for name: String in ["smash", "fissure"]:
		var skill: Dictionary = hero.hero.skills[name]
		var steps: Array = skill.xp_level_steps
		if level > steps.size() or steps[level - 1] == null: continue
		var rank: int = int(steps[level - 1])
		skill.level = rank
		var attack: Dictionary = t.melee.attacks[2 if name == "smash" else 3]
		attack.disabled = false
		if name == "smash":
			attack.damage_min = skill.damage_min[rank - 1]
			attack.damage_max = skill.damage_max[rank - 1]
			attack.mod_chance = skill.stun_chance[rank - 1]
		else:
			var aura: Dictionary = sim.templates[attack.hit_aura].aura
			aura.level = rank
			aura.damage_min = skill.damage_min[rank - 1]
			aura.damage_max = skill.damage_max[rank - 1]

static func choose_attack(sim, hero: Dictionary, target: Dictionary, t: Dictionary) -> int:
	for index: int in hero.attack_order:
		var attack: Dictionary = t.melee.attacks[index]
		var cooldown: float = float(t.melee.cooldown if attack.get("shared_cooldown", false) and t.melee.has("cooldown") else attack.get("cooldown", 0)) * float(t.unit.cooldown_factor)
		if attack.get("disabled", false) or float(sim.tick) / 30.0 - float(hero.attack_ts[index]) / 30.0 <= cooldown or not Targets.matches(sim, target, attack): continue
		if float(attack.chance) < 1.0 and sim.rng.randf() >= float(attack.chance):
			hero.attack_ts[index] = sim.tick
			continue
		if attack.has("min_count"):
			var count := 0
			for enemy: Dictionary in sim.enemies:
				if Targets.matches(sim, enemy, attack) and sim.distance(hero.pos, enemy.pos) <= float(attack.damage_radius): count += 1
			if count < int(attack.min_count): continue
		return index
	return -1

static func hit(sim, hero: Dictionary, target: Dictionary, attack: Dictionary) -> void:
	var amount: float = (sim.rng.randi_range(int(attack.get("damage_min", 0)), int(attack.get("damage_max", 0))) + float(sim.templates[hero.template].unit.damage_buff) + float(hero.get("damage_bonus", 0.0))) * sim.attack_factor(hero)
	var applied: float = sim.damage(target, amount, int(attack.damage_type), hero.id)
	hero.hero.xp_queued += applied * float(attack.get("xp_gain_factor", 0))
	if attack.has("mod") and (not attack.has("mod_chance") or sim.rng.randf() < float(attack.mod_chance)):
		sim.modifiers.apply(sim, attack.mod, target, maxi(1, int(attack.get("level", 1))), str(hero.id))
	if str(attack.get("side_effect", "")) == "game_scripts.hero_thor.chain_side_effect":
		sim.heroes.Thor.chain_side_effect(hero)

static func attack_step(sim, hero: Dictionary, t: Dictionary, fissures: Array) -> void:
	if hero.pending.is_empty():
		hero.hero_phase = "active"
		return
	var p: Dictionary = hero.pending
	var attack: Dictionary = t.melee.attacks[int(p.index)]
	if not p.resolved and sim.tick >= int(p.at):
		p.resolved = true
		hero.attack_ts[int(p.index)] = int(p.started)
		if attack.get("shared_cooldown", false):
			for index in t.melee.attacks.size():
				if t.melee.attacks[index].get("shared_cooldown", false): hero.attack_ts[index] = int(p.started)
		if attack.get("sound_hit", "") != "": sim.event.emit("sound", {"id": attack.sound_hit})
		var point: Vector2 = hero.pos + sim.vec(attack.get("hit_offset", {"x": 0, "y": 0})) * Vector2(-1 if hero.flip else 1, 1)
		var target: Dictionary = sim.unit_by_id(int(p.target))
		if attack.type == "area":
			for enemy: Dictionary in sim.enemies:
				if Targets.matches(sim, enemy, {"vis_flags": attack.get("damage_flags", 0), "vis_bans": attack.get("damage_bans", 0)}) and sim.distance(point, enemy.pos) <= float(attack.damage_radius):
					hit(sim, hero, enemy, attack)
			if attack.has("hit_aura"):
				fissures.append({"template": attack.hit_aura, "pos": point, "target": int(p.target), "source": hero.id, "aura": sim.templates[attack.hit_aura].aura.duplicate(true), "at": sim.tick + 1, "spread": 0, "paths": []})
			for key: String in ["hit_fx", "hit_decal"]:
				if attack.has(key): sim.add_effect(attack[key], point)
		elif not target.is_empty() and target.hp > 0 and hero.id in target.blockers:
			var dodge: Dictionary = sim.templates[target.template].get("dodge", {})
			if dodge.is_empty() or (int(attack.damage_type) & 33554432) != 0 or int(target.get("stun_count", 0)) > 0 or not sim.templates[target.template].enemy.get("can_do_magic", true) or sim.rng.randf() > float(dodge.chance):
				hit(sim, hero, target, attack)
				if attack.has("hit_decal"): sim.add_effect(str(attack.hit_decal), point)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func node_valid(sim, pi: int, ni: int) -> bool:
	if ni < 0 or ni >= sim.data.paths.paths[pi][0].size(): return false
	var active: Array = sim.data.paths.get("active", [])
	if pi < active.size() and not active[pi]: return false
	if ni < int(sim.data.paths.get("visible_start", {}).get(str(pi + 1), 1)) - 1 or ni > int(sim.data.paths.get("visible_end", {}).get(str(pi + 1), sim.data.paths.paths[pi][0].size())) - 1: return false
	for invalid: Dictionary in sim.data.layout.get("invalid_path_ranges", []):
		if int(invalid.path_id) == pi + 1 and ni + 1 >= int(invalid.get("from", 1)) and ni + 1 <= int(invalid.get("to", sim.data.paths.paths[pi][0].size())) and (0xffffffff & ~int(invalid.get("flags", 0xffffffff))) == 0: return false
	return true

static func nearest_nodes(sim, point: Vector2) -> Array:
	var found: Array = []
	for pi in sim.data.paths.paths.size():
		var best := INF
		var index := -1
		var path: Array = sim.data.paths.paths[pi][0]
		for ni in path.size():
			var distance: float = point.distance_squared_to(sim.vec(path[ni]))
			if distance < best and node_valid(sim, pi, ni):
				best = distance
				index = ni
		if index >= 0: found.append({"pi": pi, "ni": index, "distance": best})
	found.sort_custom(func(a, b): return a.distance < b.distance)
	return found

static func node_pos(sim, pi: int, spi: int, ni: int) -> Vector2:
	var path: Array = sim.data.paths.paths[pi][spi]
	return sim.vec(path[clampi(ni, 0, path.size() - 1)])

static func fissure_hit(sim, f: Dictionary, point: Vector2) -> void:
	sim.add_effect(str(f.aura.fx), point)
	var t: Dictionary = sim.templates[f.template]
	for enemy: Dictionary in sim.enemies:
		if not Targets.matches(sim, enemy, f.aura) or sim.distance(point, enemy.pos) > float(f.aura.damage_radius): continue
		sim.damage(enemy, sim.rng.randi_range(int(f.aura.damage_min), int(f.aura.damage_max)), int(f.aura.damage_type))
		if sim.modifiers.flags_match(sim, enemy, t.stun): sim.modifiers.apply(sim, t.stun.mod, enemy, 1, str(f.source))

static func step_auras(sim, fissures: Array) -> void:
	for f: Dictionary in fissures.duplicate():
		if sim.tick < int(f.at): continue
		if f.paths.is_empty():
			fissure_hit(sim, f, f.pos)
			var target: Dictionary = sim.unit_by_id(int(f.target))
			var closest: Array = nearest_nodes(sim, f.pos) if target.is_empty() else [{"pi": int(target.path), "ni": int(target.node)}]
			if closest.is_empty():
				fissures.erase(f)
				continue
			f.paths = [{"pi": int(closest[0].pi), "ni1": int(closest[0].ni), "ni2": int(closest[0].ni)}]
			f.at = wait_until(sim.tick, float(f.aura.spread_delay))
			continue
		var first: Dictionary = f.paths[0]
		var step_nodes: int = int(f.aura.spread_nodes)
		for ni: int in [int(first.ni1) + step_nodes, int(first.ni2) - step_nodes]:
			var nodes: Array = nearest_nodes(sim, node_pos(sim, int(first.pi), 0, ni))
			if nodes.size() > 1 and not f.paths.any(func(p): return p.pi == nodes[1].pi):
				f.paths.append({"pi": int(nodes[1].pi), "ni1": int(nodes[1].ni), "ni2": int(nodes[1].ni)})
		f.spread += 1
		for path: Dictionary in f.paths:
			path.ni1 += step_nodes
			path.ni2 -= step_nodes
			for ni: int in [path.ni1, path.ni2]: fissure_hit(sim, f, node_pos(sim, int(path.pi), 0, ni))
		if int(f.spread) > 1:
			for path: Dictionary in f.paths:
				for spi in [1, 2]:
					for ni: int in [int(path.ni1) - step_nodes, int(path.ni2) + step_nodes]: fissure_hit(sim, f, node_pos(sim, int(path.pi), spi, ni))
		if int(f.spread) >= int(f.aura.level): fissures.erase(f)
		else: f.at = wait_until(sim.tick, float(f.aura.spread_delay))

static func wait_until(tick: int, seconds: float) -> int:
	var target: float = tick / 30.0 + seconds
	var stop := tick + maxi(1, floori(seconds * 30))
	while stop / 30.0 < target: stop += 1
	return stop
