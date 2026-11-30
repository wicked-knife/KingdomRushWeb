extends RefCounted
## Sir Gerald Lightseeker (hero_gerald) combat adapter.
## Implements kr1/heroes/hero_gerald/templates.lua: Block & Counter (dodge),
## Holy Strike (never_interrupt AoE + silence), Courage (ally heal/buff),
## and Paladin reinforcement summon.
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const Malik = preload("res://scripts/battle/dove_hero_malik.gd")

static func init_hero(hero: Dictionary, t: Dictionary) -> void:
	hero.courage_ts_sec = 0.0
	hero.paladin_ts_sec = 0.0
	hero.dodge_state = {
		"chance": float(t.dodge.chance_base),
		"active": false,
		"last_attack": {},
		"attacker_id": 0,
	}

static func _upgrade_skill(hero: Dictionary, name: String, level: int, callback: Callable) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var steps: Array = skill.xp_level_steps
	var rank := 0
	for i in range(mini(level, steps.size())):
		if steps[i] != null:
			rank = int(steps[i])
	if rank <= 0: return
	skill.level = rank
	callback.call(skill)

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
	_upgrade_skill(hero, "block_counter", level, func(s: Dictionary) -> void:
		hero.dodge_state.chance = float(t.dodge.chance_base) + float(t.dodge.chance_inc) * float(s.level))
	_upgrade_skill(hero, "courage", level, func(_s: Dictionary) -> void:
		t.timed_attacks.list[0].disabled = false)
	_upgrade_skill(hero, "paladin", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.timed_attacks.list[1]
		a.disabled = false
		var e: Dictionary = sim.templates[a.entity]
		e.health.hp_max = s.hp_max[int(s.level) - 1]
		e.melee.attacks[0].damage_min = s.melee_damage_min[int(s.level) - 1]
		e.melee.attacks[0].damage_max = s.melee_damage_max[int(s.level) - 1]
		e.melee.attacks[1].damage_min = s.melee_damage_min[int(s.level) - 1]
		e.melee.attacks[1].damage_max = s.melee_damage_max[int(s.level) - 1]
		e.motion.max_speed = s.max_speed[int(s.level) - 1])
	_upgrade_skill(hero, "holy_strike", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.melee.attacks[2]
		a.disabled = false
		a.damage_min = s.damage_min[int(s.level) - 1]
		a.damage_max = s.damage_max[int(s.level) - 1])

static func _animation_ticks(sim, unit: Dictionary, state: String) -> int:
	return Anim.duration(sim.animations, Anim.key(sim.templates[unit.template].render.sprites[0], state))

static func _gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func can_dodge(sim, hero: Dictionary, attacker: Dictionary, attack: Dictionary, is_ranged: bool) -> bool:
	if hero.template != "hero_gerald" or hero.hp <= 0: return false
	if int(hero.get("stun_count", 0)) > 0: return false
	if hero.get("hero_phase", "") in ["intro", "moving", "death", "tombstone", "respawn"]: return false
	var skill: Dictionary = hero.hero.skills.block_counter
	if int(skill.level) <= 0: return false
	var t: Dictionary = sim.templates[hero.template]
	if is_ranged and not t.dodge.get("ranged", false): return false
	if (int(attack.get("damage_type", 0)) & 33554432) != 0: return false
	var is_special: bool = is_ranged or str(attack.get("type", "")) == "area"
	var chance: float = float(hero.dodge_state.chance) * (0.6 if is_special else 1.0)
	if sim.rng.randf() > chance: return false
	if not attacker.is_empty():
		var vis_flags: int = int(attacker.get("vis", sim.templates[attacker.template].get("vis", {})).get("flags", 0))
		if (vis_flags & 32) != 0 and sim.rng.randf() > float(t.dodge.low_chance_factor):
			return false
	hero.dodge_state.active = true
	hero.dodge_state.last_attack = attack.duplicate(true)
	hero.dodge_state.attacker_id = int(attacker.get("id", 0))
	return true

static func consume_dodge(sim, hero: Dictionary, t: Dictionary) -> bool:
	var ds: Dictionary = hero.get("dodge_state", {})
	if not ds.get("active", false): return false
	if hero.hero_phase == "attack" and not hero.pending.is_empty():
		var cur: Dictionary = t.melee.attacks[int(hero.pending.index)]
		if cur.get("never_interrupt", false):
			ds.active = false
			return false
	ds.active = false
	var skill: Dictionary = hero.hero.skills.block_counter
	if int(skill.level) <= 0: return false
	_gain_skill_xp(hero, "block_counter")
	var ca: Dictionary = t.dodge.counter_attack
	var la: Dictionary = ds.get("last_attack", {})
	var mult: float = (float(ca.reflected_damage_factor) + float(ca.reflected_damage_factor_inc) * float(skill.level)) * sim.attack_factor(hero)
	var d_min: float = float(la.get("damage_min", 1.0)) * mult
	var d_max: float = float(la.get("damage_max", 1.0)) * mult
	var target_id: int = int(ds.get("attacker_id", 0))
	if target_id == 0: target_id = int(hero.target)
	var target: Dictionary = sim.unit_by_id(target_id)
	if not target.is_empty():
		hero.flip = target.pos.x < hero.pos.x
	hero.hero_phase = "counter"
	hero.pending = {
		"target": target_id,
		"damage_min": d_min,
		"damage_max": d_max,
		"at": sim.tick + sim.source_wait_ticks(sim.tick, float(ca.hit_time)),
		"resolved": false,
	}
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(ca.animation))
	sim._state(hero, str(ca.animation), true)
	if str(ca.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(ca.sound)})
	return true

static func step_counter(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var ca: Dictionary = t.dodge.counter_attack
	if not p.resolved and sim.tick >= int(p.at):
		p.resolved = true
		var target: Dictionary = sim.unit_by_id(int(p.target))
		if not target.is_empty() and target.hp > 0:
			var amount: float = sim.rng.randf_range(float(p.damage_min), float(p.damage_max))
			sim.damage(target, amount, int(ca.damage_type), hero.id)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func _nearest_rally_node(sim, point: Vector2) -> Dictionary:
	var best_dist := INF
	var found := {}
	for pi in range(sim.data.paths.paths.size()):
		var path: Array = sim.data.paths.paths[pi][0]
		for ni in range(path.size()):
			if not sim._path_node_valid(pi, ni, sim.NF_RALLY): continue
			var pos: Vector2 = sim.vec(path[ni])
			var d: float = point.distance_squared_to(pos)
			if d < best_dist:
				best_dist = d
				found = {"pi": pi, "ni": ni}
	return found

static func try_paladin(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[1]
	if a.get("disabled", false): return false
	if float(sim.tick) / 30.0 - float(hero.get("paladin_ts_sec", 0.0)) <= float(a.cooldown) * float(t.unit.cooldown_factor):
		return false
	var node := _nearest_rally_node(sim, hero.pos)
	if node.is_empty():
		hero.paladin_ts_sec = float(hero.get("paladin_ts_sec", 0.0)) + 0.4
		return false
	hero.paladin_ts_sec = float(sim.tick) / 30.0
	_gain_skill_xp(hero, "paladin")
	if str(a.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(a.sound)})
	var pi: int = int(node.pi)
	var ni: int = int(node.ni)
	var spi: int = sim.rng.randi_range(0, sim.data.paths.paths[pi].size() - 1)
	var spawn_pos: Vector2 = sim.vec(sim.data.paths.paths[pi][spi][ni])
	var s: Dictionary = sim._soldier(str(a.entity), "", 0, spawn_pos, spawn_pos)
	var st: Dictionary = sim.templates[str(a.entity)]
	s.dest = spawn_pos
	s.rally_center = spawn_pos
	s.rallying = false
	s.owner_hero_id = hero.id
	s.born_at = sim.tick
	s.expires = sim.tick + sim.frames(float(st.reinforcement.duration))
	s.source_corpse = true
	s.can_click = true
	hero.hero_phase = "paladin"
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	return true

static func step_paladin(sim, hero: Dictionary) -> void:
	if sim.tick >= int(hero.busy_until):
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func _courage_targets(sim, hero: Dictionary, a: Dictionary) -> Array:
	var out: Array = []
	for s: Dictionary in sim.soldiers:
		if s.hp <= 0: continue
		if not Targets.matches(sim, s, a): continue
		if sim.distance(hero.pos, s.pos) <= float(a.range):
			out.append(s)
	return out

static func try_courage(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[0]
	if a.get("disabled", false): return false
	if float(sim.tick) / 30.0 - float(hero.get("courage_ts_sec", 0.0)) <= float(a.cooldown) * float(t.unit.cooldown_factor):
		return false
	var triggers := _courage_targets(sim, hero, a)
	if triggers.size() < int(a.min_count):
		hero.courage_ts_sec = float(hero.get("courage_ts_sec", 0.0)) + 4.0 / 30.0
		return false
	hero.hero_phase = "courage"
	hero.pending = {
		"started": sim.tick,
		"shoot_at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.shoot_time)),
		"sound_at": sim.tick + sim.frames(float(a.get("sound_args", {}).get("delay", 0.0))),
		"sound_played": false,
		"resolved": false,
	}
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	return true

static func step_courage(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var a: Dictionary = t.timed_attacks.list[0]
	if not p.sound_played and sim.tick >= int(p.sound_at):
		p.sound_played = true
		if str(a.get("sound", "")) != "":
			sim.event.emit("sound", {"id": str(a.sound)})
	if not p.resolved and sim.tick >= int(p.shoot_at):
		p.resolved = true
		var targets := _courage_targets(sim, hero, a)
		if not targets.is_empty():
			hero.courage_ts_sec = float(p.started) / 30.0
			_gain_skill_xp(hero, "courage")
			var rank: int = int(hero.hero.skills.courage.level)
			for s: Dictionary in targets:
				sim.modifiers.apply(sim, str(a.mod), s, rank, str(hero.id))
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)
