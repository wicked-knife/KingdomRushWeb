extends RefCounted
## Ingvar Bearclaw (hero_ingvar) combat adapter.
## Implements kr1/heroes/hero_ingvar/templates.lua: Viking melee + DAMAGE_RUDE AoE,
## Ancestors' Call (1-4 soldier_ingvar_ancestor with bear cooldown compensation),
## Bear Form (toBear/toViking, prefix swap hero_ingvar_bear, DAMAGE_BASE_TYPES immunity,
## 3-hit melee combo hit_times={10,25,41}, aura_ingvar_bear_regenerate +5 HP/s).
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const Malik = preload("res://scripts/battle/dove_hero_malik.gd")

static func init_hero(hero: Dictionary, _t: Dictionary) -> void:
	hero.is_bear = false
	hero.prefix = "hero_ingvar"
	hero.immune_to = 0
	hero.ancestors_ts_sec = 0.0
	hero.bear_ts_sec = 0.0
	hero.bear_regen_ts_sec = 0.0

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
	t.melee.attacks[0].damage_min = stats.melee_damage_min[level - 1]
	t.melee.attacks[0].damage_max = stats.melee_damage_max[level - 1]
	t.melee.attacks[1].damage_min = float(stats.melee_damage_min[level - 1]) * float(t.melee.attacks[1].damage_factor)
	t.melee.attacks[1].damage_max = float(stats.melee_damage_max[level - 1]) * float(t.melee.attacks[1].damage_factor)
	_upgrade_skill(hero, "ancestors_call", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.timed_attacks.list[0]
		a.disabled = false
		a.count = int(s.count[int(s.level) - 1])
		var e: Dictionary = sim.templates[str(a.entity)]
		e.health.hp_max = s.hp_max[int(s.level) - 1]
		e.melee.attacks[0].damage_min = s.damage_min[int(s.level) - 1]
		e.melee.attacks[0].damage_max = s.damage_max[int(s.level) - 1]
		e.motion.max_speed = s.max_speed[int(s.level) - 1])
	_upgrade_skill(hero, "bear", level, func(s: Dictionary) -> void:
		var ba: Dictionary = t.timed_attacks.list[1]
		ba.disabled = false
		ba.duration = float(s.duration[int(s.level) - 1])
		var ma: Dictionary = t.melee.attacks[2]
		ma.damage_min = s.damage_min[int(s.level) - 1]
		ma.damage_max = s.damage_max[int(s.level) - 1])

static func _anim_ticks(sim, hero: Dictionary, state: String) -> int:
	var pfx: String = str(hero.get("prefix", sim.templates[hero.template].render.sprites[0].prefix))
	var key := pfx + "_" + state
	if sim.animations.has(key):
		return Anim.duration(sim.animations, key)
	return Anim.duration(sim.animations, Anim.key(sim.templates[hero.template].render.sprites[0], state))

static func _gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func step_bear_regen(sim, hero: Dictionary) -> void:
	if hero.template != "hero_ingvar" or hero.hp <= 0 or not hero.get("is_bear", false): return
	var aura_t: Dictionary = sim.templates.get("aura_ingvar_bear_regenerate", {})
	if aura_t.is_empty(): return
	var now: float = float(sim.tick) / 30.0
	if now - float(hero.get("bear_regen_ts_sec", 0.0)) >= float(aura_t.regen.cooldown):
		hero.bear_regen_ts_sec = now
		hero.hp = minf(float(hero.max_hp), float(hero.hp) + float(aura_t.regen.health))

static func start_go_bear(sim, hero: Dictionary, t: Dictionary) -> void:
	var ba: Dictionary = t.timed_attacks.list[1]
	t.sound_events.change_rally_point = t.sound_events.change_rally_point_bear
	t.melee.attacks[0].disabled = true
	t.melee.attacks[1].disabled = true
	t.melee.attacks[2].disabled = false
	hero.immune_to = int(ba.immune_to)
	if str(ba.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(ba.sound)})
	hero.hero_phase = "to_bear"
	hero.pending = {}
	hero.prefix = "hero_ingvar"
	hero.busy_until = sim.tick + _anim_ticks(sim, hero, "toBear")
	sim._state(hero, "toBear", true)

static func step_to_bear(sim, hero: Dictionary) -> void:
	if sim.tick < int(hero.busy_until): return
	hero.prefix = "hero_ingvar_bear"
	hero.bear_ts_sec = float(sim.tick) / 30.0
	hero.bear_regen_ts_sec = float(sim.tick) / 30.0
	hero.is_bear = true
	hero.hero_phase = "active"
	sim._state(hero, "idle", true)

static func start_go_viking(sim, hero: Dictionary, t: Dictionary, after: String = "", compensation: float = 0.0) -> void:
	t.sound_events.change_rally_point = t.sound_events.change_rally_point_viking
	t.melee.attacks[0].disabled = false
	t.melee.attacks[1].disabled = false
	t.melee.attacks[2].disabled = true
	hero.is_bear = false
	hero.hero_phase = "to_viking"
	hero.pending = {"after": after, "compensation": compensation}
	hero.busy_until = sim.tick + _anim_ticks(sim, hero, "toViking")
	sim._state(hero, "toViking", true)

static func step_to_viking(sim, hero: Dictionary, t: Dictionary) -> void:
	if sim.tick < int(hero.busy_until): return
	var p: Dictionary = hero.pending
	var after: String = str(p.get("after", ""))
	var comp: float = float(p.get("compensation", 0.0))
	hero.prefix = "hero_ingvar"
	hero.immune_to = 0
	hero.bear_ts_sec = float(sim.tick) / 30.0 - comp
	hero.pending = {}
	hero.hero_phase = "active"
	if after == "death" or hero.hp <= 0:
		sim.heroes.death_step(sim, hero, t)
		return
	sim._state(hero, "idle", true)
	if after == "ancestors":
		_begin_ancestors_cast(sim, hero, t)

static func try_bear(sim, hero: Dictionary, t: Dictionary) -> bool:
	var ba: Dictionary = t.timed_attacks.list[1]
	var now: float = float(sim.tick) / 30.0
	if not hero.get("is_bear", false):
		if ba.get("disabled", false): return false
		if now - float(hero.get("bear_ts_sec", 0.0)) <= float(ba.cooldown) * float(t.unit.cooldown_factor): return false
		if float(hero.hp) >= float(hero.max_hp) * float(ba.transform_health_factor): return false
		_gain_skill_xp(hero, "bear")
		start_go_bear(sim, hero, t)
		return true
	elif now - float(hero.get("bear_ts_sec", 0.0)) >= float(ba.duration):
		start_go_viking(sim, hero, t)
		return true
	return false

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

static func try_ancestors(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[0]
	if a.get("disabled", false): return false
	var now: float = float(sim.tick) / 30.0
	if now - float(hero.get("ancestors_ts_sec", 0.0)) <= float(a.cooldown) * float(t.unit.cooldown_factor):
		return false
	if hero.get("is_bear", false):
		var ba: Dictionary = t.timed_attacks.list[1]
		var compensation: float = maxf(0.0, float(ba.duration) - (now - float(hero.get("bear_ts_sec", 0.0))))
		start_go_viking(sim, hero, t, "ancestors", compensation)
		return true
	return _begin_ancestors_cast(sim, hero, t)

static func _begin_ancestors_cast(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[0]
	var node := _nearest_rally_node(sim, hero.pos)
	if node.is_empty():
		hero.ancestors_ts_sec = float(hero.get("ancestors_ts_sec", 0.0)) + 0.4
		return false
	hero.hero_phase = "ancestors"
	hero.pending = {
		"started": sim.tick,
		"cast_at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.cast_time)),
		"sound_at": sim.tick + sim.frames(float(a.get("sound_args", {}).get("delay", 0.0))),
		"sound_played": false,
		"resolved": false,
		"pi": int(node.pi),
		"ni": int(node.ni),
	}
	hero.busy_until = sim.tick + _anim_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	return true

static func step_ancestors(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var a: Dictionary = t.timed_attacks.list[0]
	if not p.sound_played and sim.tick >= int(p.sound_at):
		p.sound_played = true
		if str(a.get("sound", "")) != "":
			sim.event.emit("sound", {"id": str(a.sound)})
	if not p.resolved and sim.tick >= int(p.cast_at):
		p.resolved = true
		_gain_skill_xp(hero, "ancestors_call")
		hero.ancestors_ts_sec = float(sim.tick) / 30.0
		var pi: int = int(p.pi)
		var base_ni: int = int(p.ni)
		var no_min: int = int(a.nodes_offset[0])
		var no_max: int = int(a.nodes_offset[1])
		var st: Dictionary = sim.templates[str(a.entity)]
		var raise_dur: int = Anim.duration(sim.animations, Anim.key(st.render.sprites[0], "raise"))
		var count: int = int(a.get("count", 1))
		for _i in range(count):
			var spi: int = sim.rng.randi_range(0, sim.data.paths.paths[pi].size() - 1)
			var sign_dir: int = -1 if sim.rng.randf() < 0.5 else 1
			var offset: int = sim.rng.randi_range(no_min, no_max) * sign_dir
			var e_ni: int = base_ni + offset if sim._path_node_valid(pi, base_ni + offset, sim.NF_RALLY) else base_ni
			var pos: Vector2 = sim.vec(sim.data.paths.paths[pi][spi][clampi(e_ni, 0, sim.data.paths.paths[pi][spi].size() - 1)])
			var s: Dictionary = sim._soldier(str(a.entity), "", 0, pos, pos)
			s.dest = pos
			s.rally_center = pos
			s.rallying = false
			s.owner_hero_id = hero.id
			s.born_at = sim.tick
			s.expires = sim.tick + sim.frames(float(st.reinforcement.duration))
			s.source_corpse = true
			s.can_click = true
			s.raise_until = sim.tick + raise_dur
			sim._state(s, "raise", true)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func start_bear_attack(sim, hero: Dictionary, target: Dictionary, t: Dictionary, index: int) -> bool:
	var attack: Dictionary = t.melee.attacks[index]
	if not attack.has("hit_times"): return false
	var hit_ticks: Array = []
	for ht in attack.hit_times:
		hit_ticks.append(sim.tick + sim.source_wait_ticks(sim.tick, float(ht)))
	var anim_name := "attack"
	if attack.has("animations") and attack.animations is Array:
		for item in attack.animations:
			if item is String and not item.is_empty():
				anim_name = item
				break
	hero.pending = {
		"index": index,
		"target": target.id,
		"started": sim.tick,
		"hit_ticks": hit_ticks,
		"hit_idx": 0,
	}
	hero.hero_phase = "bear_attack"
	hero.busy_until = sim.tick + _anim_ticks(sim, hero, anim_name)
	sim._state(hero, anim_name, true)
	if str(attack.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(attack.sound)})
	return true

static func step_bear_attack(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var idx: int = int(p.index)
	var attack: Dictionary = t.melee.attacks[idx]
	var hit_ticks: Array = p.hit_ticks
	var hit_idx: int = int(p.hit_idx)
	while hit_idx < hit_ticks.size() and sim.tick >= int(hit_ticks[hit_idx]):
		if hit_idx == 0:
			hero.attack_ts[idx] = int(p.started)
		hit_idx += 1
		p.hit_idx = hit_idx
		var target: Dictionary = sim.unit_by_id(int(p.target))
		if not target.is_empty() and target.hp > 0 and hero.id in target.blockers:
			if str(attack.get("sound_hit", "")) != "":
				sim.event.emit("sound", {"id": str(attack.sound_hit)})
			Malik.hit(sim, hero, target, attack)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)
