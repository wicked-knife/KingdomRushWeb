extends RefCounted
## Alleria Swiftwind (hero_alleria) and Wildcat (soldier_alleria_wildcat) adapter.
## Implements kr1/heroes/hero_alleria/templates.lua: ranged attacks, multishot,
## missileshot, Call of the Wild summon, and wildcat lifecycle.
const Difficulty = preload("res://scripts/battle/dove_difficulty.gd")
const GridPath = preload("res://scripts/battle/dove_grid_path.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const Anim = preload("res://scripts/battle/dove_animation.gd")

static func init_hero(hero: Dictionary, t: Dictionary, ranged_order: Array) -> void:
	hero.ranged_ts = []
	for _i in range(t.ranged.attacks.size()):
		hero.ranged_ts.append(0)
	hero.ranged_order = ranged_order
	hero.last_range_ts = 0
	hero.wildcat_id = 0
	hero.wildcat_ts_sec = 0.0

static func level_up(sim, hero: Dictionary) -> void:
	var t: Dictionary = sim.templates[hero.template]
	var level: int = int(hero.hero.level)
	var stats: Dictionary = hero.hero.level_stats
	hero.max_hp = float(stats.hp_max[level - 1])
	hero.hp = hero.max_hp
	hero.armor = clampf(float(stats.armor[level - 1]) + float(t.health.get("armor_buff", 0)), 0, 1 if float(stats.armor[level - 1]) >= 1 else 0.99)
	t.melee.attacks[0].damage_min = stats.melee_damage_min[level - 1]
	t.melee.attacks[0].damage_max = stats.melee_damage_max[level - 1]
	var basic_bullet: Dictionary = sim.templates[t.ranged.attacks[0].bullet].bullet
	basic_bullet.damage_min = stats.ranged_damage_min[level - 1]
	basic_bullet.damage_max = stats.ranged_damage_max[level - 1]
	_upgrade_skill(hero, "multishot", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.ranged.attacks[1]
		a.disabled = false
		a.cooldown = s.cooldown[int(s.level) - 1]
		sim.templates[a.bullet].extra_arrows = int(s.count_base) + int(s.count_inc) * int(s.level))
	_upgrade_skill(hero, "callofwild", level, func(s: Dictionary) -> void:
		t.timed_attacks.list[0].disabled = false
		var pet: Dictionary = sim.unit_by_id(int(hero.get("wildcat_id", 0)))
		if not pet.is_empty() and pet.hp > 0:
			wildcat_level_up(sim, pet, s))
	_upgrade_skill(hero, "missileshot", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.ranged.attacks[2]
		a.disabled = false
		sim.templates[a.bullet].bullet.target_num = int(s.count_base) + int(s.count_inc) * int(s.level))

static func _upgrade_skill(hero: Dictionary, name: String, level: int, callback: Callable) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var steps: Array = skill.xp_level_steps
	if level > steps.size() or steps[level - 1] == null: return
	skill.level = int(steps[level - 1])
	callback.call(skill)

static func _animation_ticks(sim, unit: Dictionary, state: String) -> int:
	return Anim.duration(sim.animations, Anim.key(sim.templates[unit.template].render.sprites[0], state))

static func _gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func on_rally(sim, hero: Dictionary) -> void:
	var pet: Dictionary = sim.unit_by_id(int(hero.get("wildcat_id", 0)))
	if pet.is_empty() or pet.hp <= 0: return
	var pos: Vector2 = get_wildcat_pos(sim, hero)
	if pos.is_finite():
		pet.rally_center = pos
		pet.dest = pos
		pet.wildcat_move_pending = true

static func step_callofwild(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.ignore_damage = false
		hero.hero_phase = "active"
		return
	if not p.get("spawned", false) and sim.tick >= int(p.spawn_at):
		p.spawned = true
		spawn_wildcat(sim, hero, p.spawn_pos)
	if sim.tick >= int(hero.busy_until):
		hero.wildcat_ts_sec = float(sim.tick) / 30.0
		hero.ignore_damage = false
		_gain_skill_xp(hero, "callofwild")
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func try_callofwild(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[0]
	if a.get("disabled", false): return false
	if float(sim.tick) / 30.0 - float(hero.get("wildcat_ts_sec", 0.0)) <= float(a.cooldown) * float(t.unit.cooldown_factor):
		return false
	var pet: Dictionary = sim.unit_by_id(int(hero.get("wildcat_id", 0)))
	if not pet.is_empty() and pet.hp > 0:
		hero.wildcat_ts_sec = float(hero.wildcat_ts_sec) + 0.25
		return false
	var spawn_pos: Vector2 = get_wildcat_pos(sim, hero)
	if not spawn_pos.is_finite():
		hero.wildcat_ts_sec = float(hero.wildcat_ts_sec) + 0.25
		return false
	if a.get("sound", "") != "": sim.event.emit("sound", {"id": a.sound})
	hero.ignore_damage = true
	sim._state(hero, a.animation, true)
	hero.hero_phase = "callofwild"
	hero.pending = {
		"spawn_pos": spawn_pos,
		"spawn_at": sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(a.spawn_time)),
		"spawned": false
	}
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, a.animation)
	return true

static func _node_valid_rally(sim, pi: int, ni: int) -> bool:
	var path: Array = sim.data.paths.paths[pi][0]
	if ni < 0 or ni >= path.size(): return false
	var active: Array = sim.data.paths.get("active", [])
	if pi < active.size() and not active[pi]: return false
	if ni < int(sim.data.paths.get("visible_start", {}).get(str(pi + 1), 1)) - 1 or ni > int(sim.data.paths.get("visible_end", {}).get(str(pi + 1), path.size())) - 1:
		return false
	for invalid: Dictionary in sim.data.layout.get("invalid_path_ranges", []):
		if int(invalid.path_id) == pi + 1 and ni + 1 >= int(invalid.get("from", 1)) and ni + 1 <= int(invalid.get("to", path.size())) and (sim.NF_RALLY & ~int(invalid.get("flags", 0xffffffff))) == 0:
			return false
	return true

static func get_wildcat_pos(sim, hero: Dictionary) -> Vector2:
	var a: Dictionary = sim.templates[hero.template].timed_attacks.list[0]
	var origin: Vector2 = hero.rally_center
	var min_d: float = float(a.min_range)
	var max_d: float = float(a.max_range)
	for pi in range(sim.data.paths.paths.size()):
		var sp: Array = sim.data.paths.paths[pi][0]
		for ni in range(sp.size()):
			var o: Vector2 = sim.vec(sp[ni])
			var d: float = o.distance_to(origin)
			if d > min_d and d < max_d and (sim._terrain_flags(o) & ~1) == 0 and _node_valid_rally(sim, pi, ni):
				return o
	return Vector2.INF

static func spawn_wildcat(sim, hero: Dictionary, spawn_pos: Vector2) -> Dictionary:
	var pet: Dictionary = sim._soldier("soldier_alleria_wildcat", "", 0, spawn_pos, spawn_pos)
	pet.dest = spawn_pos
	pet.rally_center = spawn_pos
	pet.rallying = false
	pet.flip = sim.rng.randf() < 0.5
	pet.wildcat_owner = hero.id
	pet.combat_template = sim.templates["soldier_alleria_wildcat"].duplicate(true)
	pet.respawn_override = float(sim.templates[hero.template].timed_attacks.list[0].cooldown)
	pet.source_corpse = true
	pet.regen_counter = 0.0
	pet.last_block_at = 0
	pet.waypoints = []
	pet.can_click = true
	wildcat_level_up(sim, pet, hero.hero.skills.callofwild)
	pet.wildcat_phase = "spawn"
	pet.playback_loop = false
	sim._state(pet, "spawn", true)
	pet.busy_until = sim.tick + _animation_ticks(sim, pet, "spawn")
	hero.wildcat_id = pet.id
	return pet

static func wildcat_level_up(sim, pet: Dictionary, skill: Dictionary) -> void:
	var diff: int = clampi(int(sim.data.level.get("difficulty", 2)), 1, 4)
	var hp_factor: float = float(Difficulty.definition().factors.soldier_hp_max[diff - 1])
	var hp_max: float = float(skill.hp_base) + float(skill.hp_inc) * float(skill.level) * hp_factor
	pet.max_hp = hp_max
	pet.hp = hp_max
	pet.combat_template.health.hp_max = hp_max
	var at: Dictionary = pet.combat_template.melee.attacks[0]
	at.damage_min = int(skill.damage_min_base) + int(skill.damage_inc) * int(skill.level)
	at.damage_max = int(skill.damage_max_base) + int(skill.damage_inc) * int(skill.level)

static func _foremost_cmp(sim, e1: Dictionary, e2: Dictionary) -> bool:
	var f1: int = int(e1.get("vis", sim.templates[e1.template].vis).flags)
	var f2: int = int(e2.get("vis", sim.templates[e2.template].vis).flags)
	var m1: bool = (f1 & 64) != 0
	var m2: bool = (f2 & 64) != 0
	var fly1: bool = (f1 & 128) != 0
	var fly2: bool = (f2 & 128) != 0
	if m1 and not (m2 or fly2): return true
	if not (m1 or fly1) and m2: return false
	var n1: int = sim.data.paths.paths[e1.path][e1.subpath].size() - int(e1.node)
	var n2: int = sim.data.paths.paths[e2.path][e2.subpath].size() - int(e2.node)
	return n1 < n2

static func foremost_enemies_in_range(sim, origin: Vector2, min_range: float, max_range: float, rule: Dictionary) -> Array:
	var found: Array = []
	for e: Dictionary in sim.enemies:
		if not Targets.matches(sim, e, rule): continue
		var d: float = sim.distance(origin, e.pos)
		if d >= min_range and d <= max_range:
			found.append(e)
	found.sort_custom(func(a, b): return _foremost_cmp(sim, a, b))
	return found

static func try_ranged(sim, hero: Dictionary, t: Dictionary) -> bool:
	if float(sim.tick - int(hero.get("last_range_ts", 0))) / 30.0 < 0.1: return false
	var awaiting := false
	for idx: int in hero.ranged_order:
		var a: Dictionary = t.ranged.attacks[idx]
		if a.get("disabled", false): continue
		if float(a.chance) < 1.0 and sim.rng.randf() > float(a.chance): continue
		var candidates: Array = foremost_enemies_in_range(sim, hero.pos, float(a.min_range), float(a.max_range), a)
		if candidates.is_empty(): continue
		var target: Dictionary = candidates[0]
		if float(sim.tick - int(hero.ranged_ts[idx])) / 30.0 < float(a.cooldown) * float(t.unit.cooldown_factor):
			awaiting = true
			continue
		var pred_pos: Vector2 = sim.source_prediction(target, a.get("node_prediction", false))
		hero.flip = pred_pos.x < hero.pos.x
		sim._state(hero, a.animation, true)
		if a.get("sound", "") != "": sim.event.emit("sound", {"id": a.sound})
		hero.hero_phase = "ranged"
		hero.pending = {
			"index": idx,
			"target": target.id,
			"to": pred_pos,
			"started": sim.tick,
			"at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.shoot_time)),
			"resolved": false
		}
		hero.busy_until = sim.tick + _animation_ticks(sim, hero, a.animation)
		return true
	if not awaiting: hero.last_range_ts = sim.tick
	return false

static func step_ranged(sim, hero: Dictionary, t: Dictionary) -> void:
	if hero.pending.is_empty():
		hero.hero_phase = "active"
		return
	var p: Dictionary = hero.pending
	var idx: int = int(p.index)
	var a: Dictionary = t.ranged.attacks[idx]
	if not p.resolved and sim.tick >= int(p.at):
		p.resolved = true
		var target: Dictionary = sim.unit_by_id(int(p.target))
		var bullet_to: Vector2 = p.to
		if a.has("max_track_distance") and not target.is_empty() and target.pos.distance_to(bullet_to) > float(a.max_track_distance):
			hero.pending = {}
			hero.hero_phase = "active"
			sim._state(hero, "idle", true)
			return
		var offsets: Array = a.get("bullet_start_offset", [{"x": 0, "y": 12}])
		var offset: Vector2 = sim.vec(offsets[0])
		offset.x *= -1.0 if hero.flip else 1.0
		var from: Vector2 = hero.pos + offset
		var hit_offset: Vector2 = sim.vec(sim.unit_template(target).unit.hit_offset) if not target.is_empty() else Vector2(0, 12)
		var to: Vector2 = bullet_to + hit_offset
		if str(a.bullet) == "arrow_multishot_hero_alleria":
			_spawn_multishot(sim, hero, a, target, from, to)
		else:
			_spawn_ranged_bullet(sim, hero, a, int(p.target), from, to, float(sim.templates[a.bullet].bullet.flight_time))
		if a.has("xp_from_skill"): _gain_skill_xp(hero, str(a.xp_from_skill))
		hero.ranged_ts[idx] = int(p.started)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func _spawn_ranged_bullet(sim, hero: Dictionary, a: Dictionary, target_id: int, from: Vector2, to: Vector2, flight: float, extra_overrides: Dictionary = {}) -> Dictionary:
	var t_hero: Dictionary = sim.templates[hero.template]
	var bt: Dictionary = sim.templates[a.bullet].bullet
	var b: Dictionary = sim._projectile(str(a.bullet), target_id, from, to, flight, hero)
	b.xp_dest_id = hero.id
	b.level = int(a.get("level", 1))
	var dmg_bonus: float = float(t_hero.unit.damage_buff) + float(hero.get("damage_bonus", 0.0))
	b.damage_min = float(extra_overrides.get("damage_min", bt.damage_min)) + dmg_bonus
	b.damage_max = float(extra_overrides.get("damage_max", bt.damage_max)) + dmg_bonus
	sim.upgrades.apply_arrow_precision(sim, b)
	return b

static func _spawn_multishot(sim, hero: Dictionary, a: Dictionary, target: Dictionary, from: Vector2, main_to: Vector2) -> void:
	var tmpl: Dictionary = sim.templates["arrow_multishot_hero_alleria"]
	var bt: Dictionary = tmpl.bullet
	var extra: int = int(tmpl.get("extra_arrows", 2))
	var extra_range: float = float(tmpl.get("extra_arrows_range", 100))
	var targets: Array = foremost_enemies_in_range(sim, main_to, 0.0, extra_range, {"vis_flags": 2, "vis_bans": 0})
	var flight: float = float(bt.flight_time)
	if not targets.is_empty():
		var rate: int = mini(targets.size(), extra)
		flight = (3.0 + 3.0 * float(rate)) / 30.0
		_spawn_ranged_bullet(sim, hero, a, target.get("id", 0), from, main_to, flight)
		var predicted_health := {}
		var j := 0
		var damage_factor: float = sim.attack_factor(hero) * float(bt.get("damage_factor", 1.0))
		var damage_buff: float = float(sim.templates[hero.template].unit.damage_buff)
		for i in range(extra):
			var t_enemy: Dictionary
			var d_max: float = float(bt.damage_max)
			if i < targets.size():
				t_enemy = targets[i]
			else:
				while j < targets.size() - 1 and float(predicted_health.get(targets[j].id, targets[j].hp)) <= 0.0:
					j += 1
				t_enemy = targets[j]
				d_max -= 20.0
			var clone_to: Vector2 = t_enemy.pos + sim.vec(sim.unit_template(t_enemy).unit.hit_offset)
			_spawn_ranged_bullet(sim, hero, a, t_enemy.id, from, clone_to, flight, {"damage_max": d_max})
			if not predicted_health.has(t_enemy.id): predicted_health[t_enemy.id] = float(t_enemy.hp)
			var raw: float = maxf(1.0, damage_factor * sim.rng.randf_range(float(bt.damage_min) + damage_buff, d_max + damage_buff))
			predicted_health[t_enemy.id] = float(predicted_health[t_enemy.id]) - sim.predict_damage(t_enemy, raw, int(bt.damage_type))
	else:
		_spawn_ranged_bullet(sim, hero, a, target.get("id", 0), from, main_to, flight)
		if not target.is_empty() and target.hp > 0:
			for _i in range(extra):
				_spawn_ranged_bullet(sim, hero, a, target.id, from, main_to, flight, {"damage_max": float(bt.damage_max) - 20.0})

static func _wildcat_pick_target(sim, pet: Dictionary, t: Dictionary) -> Dictionary:
	if float(sim.tick - int(pet.last_block_at)) / 30.0 < 0.1: return {}
	var chosen := {}
	var nearest := INF
	for enemy: Dictionary in sim.enemies:
		if not Targets.matches(sim, enemy, {"vis_flags": 1, "vis_bans": 128 | 256}) or (sim._terrain_flags(enemy.pos) & 256) != 0: continue
		if sim.templates[enemy.template].enemy.has("max_blockers") and not enemy.blockers.is_empty(): continue
		var d2: float = pet.rally_center.distance_squared_to(enemy.pos)
		if sim.distance(pet.rally_center, enemy.pos) <= float(t.melee.range) and d2 < nearest:
			chosen = enemy
			nearest = d2
	if chosen.is_empty(): pet.last_block_at = sim.tick
	return chosen

static func step_wildcat(sim, pet: Dictionary) -> void:
	var t: Dictionary = pet.get("combat_template", sim.templates[pet.template])
	if pet.get("wildcat_phase", "active") == "spawn":
		if sim.tick < int(pet.busy_until): return
		pet.wildcat_phase = "active"
		sim._state(pet, "idle", true)
	if pet.hp <= 0: return
	if int(pet.get("stun_count", 0)) > 0:
		pet.pending = {}
		sim._state(pet, "idle")
		return
	if pet.get("wildcat_move_pending", false):
		sim._unblock(pet)
		pet.pending = {}
		pet.wildcat_move_pending = false
		var points: Variant = GridPath.new().waypoints(sim.data.terrain, pet.pos, pet.dest, pet.dest, int(t.nav_grid.valid_terrains))
		pet.waypoints = points if points != null else []
		pet.wildcat_phase = "moving"
		pet.vis = t.vis.duplicate(true)
		pet.vis.bans = 0xffffffff
		pet.erase("walk_point")
		pet.walk_arrived = false
	if pet.get("wildcat_phase", "active") == "moving":
		if pet.get("walk_arrived", false) and pet.pos.is_equal_approx(pet.dest):
			pet.wildcat_phase = "active"
			pet.vis = t.vis.duplicate(true)
			sim._state(pet, "idle", true)
		else:
			if not pet.has("walk_point") or pet.get("walk_arrived", false):
				pet.walk_point = pet.waypoints.pop_front() if not pet.waypoints.is_empty() else pet.dest
				pet.walk_unsnapped = not pet.waypoints.is_empty()
			var delta: Vector2 = pet.walk_point - pet.pos
			var distance: float = float(t.motion.max_speed) * sim.STEP * sim.modifiers.speed(pet.id, sim)
			pet.flip = delta.x < 0
			sim._state(pet, "running")
			pet.walk_arrived = delta.length() <= distance
			pet.pos = pet.pos + delta.normalized() * distance if pet.walk_unsnapped or not pet.walk_arrived else pet.walk_point
			return
	var target: Dictionary = sim.unit_by_id(int(pet.target))
	if target.is_empty() or target.hp <= 0 or not pet.id in target.blockers or not Targets.matches(sim, target, {"vis_flags": 1, "vis_bans": 128 | 256}):
		sim._unblock(pet)
		target = _wildcat_pick_target(sim, pet, t)
	elif target.blockers.find(pet.id) > 0 and pet.pending.is_empty():
		var alternate: Dictionary = sim._soldier_target(pet, true)
		if not alternate.is_empty():
			sim._unblock(pet)
			target = alternate
	if not target.is_empty():
		if pet.target == 0:
			pet.target = target.id
			target.blockers.append(pet.id)
			target.blocker = target.blockers[0]
		var slot: Vector2 = sim.melee_slot(pet, target)
		if sim._soldier_move(pet, slot, float(t.motion.max_speed)): return
		pet.flip = target.pos.x < pet.pos.x
		sim._melee(pet, target, t)
	else:
		if sim._soldier_move(pet, pet.dest, float(t.motion.max_speed)): return
		sim._state(pet, "idle")
		if float(sim.tick - int(pet.last_hit)) / 30.0 > float(t.regen.last_hit_standoff_time):
			pet.regen_counter = float(pet.get("regen_counter", 0.0)) + sim.STEP
			if float(pet.regen_counter) > float(t.regen.cooldown):
				pet.hp = minf(float(pet.max_hp), float(pet.hp) + ceilf(float(pet.max_hp) * float(sim.data.hero_rules.soldier_regen_factor)))
				pet.regen_counter = 0.0

static func wildcat_died(sim, pet: Dictionary, damage_type: int) -> void:
	if pet.get("wildcat_death_handled", false): return
	pet.wildcat_death_handled = true
	pet.can_click = false
	var owner: Dictionary = sim.unit_by_id(int(pet.get("wildcat_owner", 0)))
	if not owner.is_empty() and int(owner.get("wildcat_id", 0)) == int(pet.id):
		owner.wildcat_id = 0
		owner.wildcat_ts_sec = float(sim.tick) / 30.0
	if (damage_type & int(sim.data.hero_rules.death_hide_types)) != 0:
		pet.hidden = true
		if (damage_type & 8192) != 0:
			sim.add_effect("fx_soldier_desintegrate", pet.pos)
		elif (damage_type & 32768) != 0:
			var t: Dictionary = sim.templates[pet.template]
			sim.add_effect("fx_unit_explode", pet.pos)
			sim.add_effect("decal_blood_pool", pet.pos, {"state": t.unit.blood_color})
			sim.event.emit("sound", {"id": "DeathEplosion"})
