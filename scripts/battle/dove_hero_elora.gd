extends RefCounted
## Elora Wintersong (hero_elora) combat adapter.
## Implements kr1/heroes/hero_elora/templates.lua: Frost Bolts (27% freeze / 100% slow),
## Ice Storm (path-walking ice spikes with DAMAGE_MAGICAL_EXPLOSION),
## Permafrost / Chill (ground slow auras with fade-out), frost aura layer, and run particles.
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const Alleria = preload("res://scripts/battle/dove_hero_alleria.gd")

static func init_hero(hero: Dictionary, t: Dictionary, ranged_order: Array) -> void:
	hero.ranged_ts = []
	for _i in range(t.ranged.attacks.size()):
		hero.ranged_ts.append(0)
	hero.ranged_order = ranged_order
	hero.last_range_ts = 0
	hero.ice_storm_ts_sec = 0.0
	hero.chill_ts_sec = 0.0
	hero.run_particle_at = 0.0
	hero.layers = {
		2: {"visible": false, "state": "hero_elora_frostEffect", "at": 0, "loop": true, "flip": false}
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
	t.melee.attacks[0].damage_min = stats.melee_damage_min[level - 1]
	t.melee.attacks[0].damage_max = stats.melee_damage_max[level - 1]
	for i in range(2):
		var bt: Dictionary = sim.templates[t.ranged.attacks[i].bullet].bullet
		bt.damage_min = stats.ranged_damage_min[level - 1]
		bt.damage_max = stats.ranged_damage_max[level - 1]
	_upgrade_skill(hero, "chill", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.timed_attacks.list[1]
		a.disabled = false
		a.max_range = s.max_range[int(s.level) - 1]
		a.count = s.count[int(s.level) - 1]
		sim.templates[a.bullet].aura.level = int(s.level)
		sim.templates["mod_elora_chill"].slow.factor = s.slow_factor[int(s.level) - 1])
	_upgrade_skill(hero, "ice_storm", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.timed_attacks.list[0]
		a.disabled = false
		a.count = s.count[int(s.level) - 1]
		a.max_range = s.max_range[int(s.level) - 1]
		var bt: Dictionary = sim.templates[a.bullet].bullet
		bt.damage_min = s.damage_min[int(s.level) - 1]
		bt.damage_max = s.damage_max[int(s.level) - 1])

static func _animation_ticks(sim, unit: Dictionary, state: String) -> int:
	return Anim.duration(sim.animations, Anim.key(sim.templates[unit.template].render.sprites[0], state))

static func _gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func sync_frost_layer(hero: Dictionary, visible: bool) -> void:
	if hero.template != "hero_elora": return
	if not hero.has("layers"):
		hero.layers = {}
	if not hero.layers.has(2):
		hero.layers[2] = {"visible": visible, "state": "hero_elora_frostEffect", "at": 0, "loop": true, "flip": false}
	else:
		hero.layers[2].visible = visible
		hero.layers[2].flip = false

static func emit_run_particles(sim, hero: Dictionary) -> void:
	if hero.template != "hero_elora": return
	var ps_name: String = str(sim.templates[hero.template].get("run_particles_name", ""))
	if ps_name.is_empty() or not sim.templates.has(ps_name): return
	var ps: Dictionary = sim.templates[ps_name].particle_system
	var interval: float = 30.0 / float(ps.emission_rate)
	if float(sim.tick) - float(hero.get("run_particle_at", -100.0)) >= interval:
		hero.run_particle_at = float(sim.tick)
		sim.snow._emit(sim, ps_name, hero.pos, float(sim.tick))

static func _nearest_rally_node_on_path(sim, point: Vector2, pi: int) -> int:
	var path: Array = sim.data.paths.paths[pi][0]
	var best_dist := INF
	var best_ni := -1
	for ni in range(path.size()):
		if not sim._path_node_valid(pi, ni, sim.NF_RALLY): continue
		var d: float = point.distance_squared_to(sim.vec(path[ni]))
		if d < best_dist:
			best_dist = d
			best_ni = ni
	return best_ni

static func try_ice_storm(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[0]
	if a.get("disabled", false): return false
	if float(sim.tick) / 30.0 - float(hero.get("ice_storm_ts_sec", 0.0)) <= float(a.cooldown):
		return false
	var candidates: Array = Alleria.foremost_enemies_in_range(sim, hero.pos, 0.0, float(a.max_range), a)
	if candidates.is_empty():
		hero.ice_storm_ts_sec = float(hero.get("ice_storm_ts_sec", 0.0)) + 4.0 / 30.0
		return false
	var target: Dictionary = candidates[0]
	var pi: int = int(target.path)
	var s_ni: int = _nearest_rally_node_on_path(sim, hero.pos, pi)
	if s_ni < 0:
		hero.ice_storm_ts_sec = float(hero.get("ice_storm_ts_sec", 0.0)) + 0.4
		return false
	hero.flip = target.pos.x < hero.pos.x
	hero.hero_phase = "ice_storm"
	hero.pending = {
		"started": sim.tick,
		"cast_at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.cast_time)),
		"pi": pi,
		"spi": int(target.subpath),
		"ni": int(target.node),
		"s_ni": s_ni,
		"flip": hero.flip,
		"resolved": false,
	}
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	if str(a.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(a.sound)})
	return true

static func step_ice_storm(sim, hero: Dictionary, t: Dictionary, ice_spikes: Array) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var a: Dictionary = t.timed_attacks.list[0]
	if not p.resolved and sim.tick >= int(p.cast_at):
		p.resolved = true
		hero.ice_storm_ts_sec = float(p.started) / 30.0
		_gain_skill_xp(hero, "ice_storm")
		var skill: Dictionary = hero.hero.skills.ice_storm
		var count: int = int(skill.count[int(skill.level) - 1])
		var pi: int = int(p.pi)
		var spi: int = int(p.spi)
		var s_ni: int = int(p.s_ni)
		var path_len: int = sim.data.paths.paths[pi][0].size()
		var n_step: int = -2 if int(p.ni) < s_ni else 2
		var ni: int = clampi(int(p.ni) + int(a.nodes_offset) if int(p.ni) < s_ni else int(p.ni), 0, path_len - 1)
		var delay_sec := 0.0
		var bt: Dictionary = sim.templates[str(a.bullet)].bullet
		var factor: float = sim.attack_factor(hero)
		var dmg_bonus: float = float(hero.get("damage_bonus", 0.0))
		for _i in range(count):
			var clamped_ni: int = clampi(ni, 0, path_len - 1)
			var clamped_spi: int = clampi(spi, 0, sim.data.paths.paths[pi].size() - 1)
			var pos: Vector2 = sim.vec(sim.data.paths.paths[pi][clamped_spi][clamped_ni])
			var spike_idx: int = sim.rng.randi_range(1, 2)
			var delay_ticks: int = sim.frames(delay_sec) if delay_sec > 0.0 else 0
			ice_spikes.append({
				"template": str(a.bullet),
				"pos": pos,
				"spike_idx": spike_idx,
				"flip": not bool(p.flip),
				"source_id": hero.id,
				"damage_factor": factor,
				"damage_min": float(bt.damage_min) + dmg_bonus,
				"damage_max": float(bt.damage_max) + dmg_bonus,
				"appear_at": sim.tick + delay_ticks,
				"started": false,
				"hit_at": 0,
				"hit": false,
				"break_at": 0,
				"break_played": false,
				"remove_at": 0,
			})
			delay_sec += sim.rng.randf_range(0.05, 0.1)
			ni += n_step
			spi = (spi + 1) % 3
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func step_ice_spikes(sim, ice_spikes: Array) -> void:
	for sp: Dictionary in ice_spikes.duplicate():
		if sim.tick < int(sp.appear_at): continue
		var tmpl: Dictionary = sim.templates[sp.template]
		var b: Dictionary = tmpl.bullet
		if not sp.started:
			sp.started = true
			sp.pos = sp.pos + Vector2(sim.rng.randi_range(-4, 4), sim.rng.randi_range(-5, 5))
			sp.start_tick = sim.tick
			sp.hit_at = sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(b.hit_time))
			sp.break_at = sp.hit_at + sim.source_unconditional_wait_ticks(sp.hit_at, 1.0)
			sp.remove_at = sp.start_tick + sim.frames(float(b.duration))
			if tmpl.get("sound_events", {}).has("delayed_insert"):
				sim.event.emit("sound", {"id": str(tmpl.sound_events.delayed_insert)})
		if not sp.hit and sim.tick >= int(sp.hit_at):
			sp.hit = true
			var rule := {"vis_flags": int(b.get("damage_flags", 0)), "vis_bans": int(b.get("damage_bans", 0))}
			for enemy: Dictionary in sim.enemies:
				if not Targets.matches(sim, enemy, rule): continue
				if sim.distance(sp.pos, enemy.pos) <= float(b.damage_radius):
					var raw: float = sim.rng.randf_range(float(sp.damage_min), float(sp.damage_max)) * float(sp.damage_factor)
					sim.damage(enemy, raw, int(b.damage_type), int(sp.source_id))
		if not sp.break_played and sim.tick >= int(sp.break_at):
			sp.break_played = true
			if tmpl.get("sound_events", {}).has("ice_break"):
				sim.event.emit("sound", {"id": str(tmpl.sound_events.ice_break)})
		if sim.tick >= int(sp.remove_at):
			ice_spikes.erase(sp)

static func try_chill(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.timed_attacks.list[1]
	if a.get("disabled", false): return false
	if float(sim.tick) / 30.0 - float(hero.get("chill_ts_sec", 0.0)) <= float(a.cooldown):
		return false
	var candidates: Array = Alleria.foremost_enemies_in_range(sim, hero.pos, 0.0, float(a.max_range), a)
	if candidates.is_empty():
		hero.chill_ts_sec = float(hero.get("chill_ts_sec", 0.0)) + 4.0 / 30.0
		return false
	var target: Dictionary = candidates[0]
	var pi: int = int(target.path)
	var s_ni: int = _nearest_rally_node_on_path(sim, hero.pos, pi)
	if s_ni < 0:
		hero.chill_ts_sec = float(hero.get("chill_ts_sec", 0.0)) + 0.4
		return false
	hero.flip = target.pos.x < hero.pos.x
	hero.hero_phase = "chill"
	hero.pending = {
		"started": sim.tick,
		"cast_at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.cast_time)),
		"pi": pi,
		"spi": int(target.subpath),
		"ni": int(target.node),
		"s_ni": s_ni,
		"flip": hero.flip,
		"resolved": false,
	}
	hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	if str(a.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(a.sound)})
	return true

static func step_chill(sim, hero: Dictionary, t: Dictionary, chill_auras: Array) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var a: Dictionary = t.timed_attacks.list[1]
	if not p.resolved and sim.tick >= int(p.cast_at):
		p.resolved = true
		hero.chill_ts_sec = float(p.started) / 30.0
		_gain_skill_xp(hero, "chill")
		var skill: Dictionary = hero.hero.skills.chill
		var count: int = int(skill.count[int(skill.level) - 1])
		var pi: int = int(p.pi)
		var spi: int = int(p.spi)
		var s_ni: int = int(p.s_ni)
		var path_len: int = sim.data.paths.paths[pi][0].size()
		var n_step: int = -int(a.step) if int(p.ni) < s_ni else int(a.step)
		var ni: int = clampi(int(p.ni) + int(a.nodes_offset) if int(p.ni) < s_ni else int(p.ni), 0, path_len - 1)
		var delay_sec := 0.0
		var at: Dictionary = sim.templates[str(a.bullet)].aura
		for _i in range(count):
			var clamped_ni: int = clampi(ni, 0, path_len - 1)
			var clamped_spi: int = clampi(spi, 0, sim.data.paths.paths[pi].size() - 1)
			var pos: Vector2 = sim.vec(sim.data.paths.paths[pi][clamped_spi][clamped_ni])
			var delay_ticks: int = sim.frames(delay_sec) if delay_sec > 0.0 else 0
			chill_auras.append({
				"template": str(a.bullet),
				"pos": pos,
				"variant": sim.rng.randi_range(1, 3),
				"flip": not bool(p.flip),
				"level": int(skill.level),
				"appear_at": sim.tick + delay_ticks,
				"started": false,
				"born_at": sim.tick,
				"last_hit_at": -1000,
				"expires_at": sim.tick + sim.frames(float(at.duration)),
				"fade_at": -1,
				"remove_at": -1,
			})
			delay_sec += 0.05
			ni += n_step
			spi = (spi + 1) % 3
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func step_chill_auras(sim, chill_auras: Array) -> void:
	for ca: Dictionary in chill_auras.duplicate():
		if sim.tick < int(ca.appear_at): continue
		var tmpl: Dictionary = sim.templates[ca.template]
		var a: Dictionary = tmpl.aura
		if not ca.started:
			ca.started = true
			ca.start_tick = sim.tick
			ca.last_hit_at = sim.tick - sim.frames(float(a.cycle_time))
		if int(ca.fade_at) >= 0:
			if sim.tick >= int(ca.remove_at):
				chill_auras.erase(ca)
			continue
		if sim.tick > int(ca.expires_at):
			ca.fade_at = sim.tick
			ca.remove_at = sim.tick + maxi(1, sim.frames(0.2))
			continue
		var cycle_ticks: int = maxi(1, sim.frames(float(a.cycle_time)))
		if sim.tick - int(ca.last_hit_at) >= cycle_ticks:
			ca.last_hit_at = sim.tick
			for enemy: Dictionary in sim.enemies:
				if enemy.hp <= 0: continue
				if not sim.modifiers.flags_match(sim, enemy, a): continue
				if sim.distance(ca.pos, enemy.pos) <= float(a.radius):
					sim.modifiers.apply(sim, str(a.mod), enemy, int(ca.level), "aura_chill_elora")

static func try_ranged(sim, hero: Dictionary, t: Dictionary) -> bool:
	if float(sim.tick - int(hero.get("last_range_ts", 0))) / 30.0 < 0.1: return false
	var awaiting := false
	for idx: int in hero.ranged_order:
		var a: Dictionary = t.ranged.attacks[idx]
		if a.get("disabled", false): continue
		var candidates: Array = Alleria.foremost_enemies_in_range(sim, hero.pos, float(a.min_range), float(a.max_range), a)
		if candidates.is_empty(): continue
		if float(sim.tick - int(hero.ranged_ts[idx])) / 30.0 < float(a.cooldown) * float(t.unit.cooldown_factor):
			awaiting = true
			continue
		if float(a.chance) < 1.0 and sim.rng.randf() > float(a.chance): continue
		var target: Dictionary = candidates[0]
		hero.flip = target.pos.x < hero.pos.x
		sim._state(hero, str(a.animation), true)
		if str(a.get("sound", "")) != "": sim.event.emit("sound", {"id": str(a.sound)})
		hero.hero_phase = "ranged"
		hero.pending = {
			"index": idx,
			"target": target.id,
			"to": target.pos,
			"started": sim.tick,
			"at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.shoot_time)),
			"resolved": false,
		}
		hero.busy_until = sim.tick + _animation_ticks(sim, hero, str(a.animation))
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
		var offsets: Array = a.get("bullet_start_offset", [{"x": 18, "y": 36}])
		var offset: Vector2 = sim.vec(offsets[0])
		offset.x *= -1.0 if hero.flip else 1.0
		var from: Vector2 = hero.pos + offset
		var to: Vector2 = (target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)) if not target.is_empty() else p.to
		var bt: Dictionary = sim.templates[str(a.bullet)].bullet
		var b: Dictionary = sim._projectile(str(a.bullet), target.get("id", 0), from, to, 1.0, hero)
		b.xp_dest_id = hero.id
		var dmg_bonus: float = float(t.unit.damage_buff) + float(hero.get("damage_bonus", 0.0))
		b.damage_min = float(bt.damage_min) + dmg_bonus
		b.damage_max = float(bt.damage_max) + dmg_bonus
		hero.ranged_ts[idx] = int(p.started)
		if a.get("shared_cooldown", false):
			for i in range(t.ranged.attacks.size()):
				if t.ranged.attacks[i].get("shared_cooldown", false):
					hero.ranged_ts[i] = int(p.started)
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func queue(view, ice_spikes: Array, chill_auras: Array) -> void:
	var sim = view.sim
	for ca: Dictionary in chill_auras:
		if not ca.get("started", false): continue
		var alpha := 1.0
		if int(ca.fade_at) >= 0:
			alpha = clampf(1.0 - float(sim.tick - int(ca.fade_at)) / maxf(1.0, float(int(ca.remove_at) - int(ca.fade_at))), 0.0, 1.0)
			if alpha <= 0.0: continue
		view._queue_template(ca.template, ca.pos, "start", int(ca.start_tick), bool(ca.flip), false, 1, false, "", {
			"prefix": "decal_elora_chill_%d" % int(ca.variant),
			"playback_loop": false,
			"alpha": alpha,
		})
	for sp: Dictionary in ice_spikes:
		if not sp.get("started", false): continue
		var idx: int = int(sp.spike_idx)
		var tmpl: Dictionary = sim.templates[sp.template]
		var s1: Dictionary = tmpl.render.sprites[0]
		var anchor_y: float = float(tmpl.get("spike_1_anchor_y", 0.16)) if idx == 1 else float(s1.anchor.y)
		var frame1: String = Anim.frame({"prefix": "elora_ice_spike_%d" % idx, "name": "start", "animated": true, "loop": false}, view.animations, {"state": "start", "elapsed": maxi(0, sim.tick - int(sp.start_tick)), "loop": false})
		view.draw_list.append({
			"scale": Vector2.ONE,
			"frame": frame1,
			"pos": sp.pos,
			"sort_y": sp.pos.y,
			"anchor": Vector2(float(s1.anchor.x), anchor_y),
			"z": int(s1.get("z", 3000)),
			"draw_order": 1,
			"order": view.draw_list.size(),
			"flip": bool(sp.flip),
			"rotation": 0.0,
			"tint": Color.WHITE,
		})
		if sp.get("hit", false):
			var s2: Dictionary = tmpl.render.sprites[1]
			view.draw_list.append({
				"scale": Vector2.ONE,
				"frame": "hero_frost_spikes_decal%d" % idx,
				"pos": sp.pos,
				"sort_y": sp.pos.y,
				"anchor": Vector2(float(s2.anchor.x), anchor_y),
				"z": int(s2.get("z", 1400)),
				"draw_order": 1,
				"order": view.draw_list.size(),
				"flip": false,
				"rotation": 0.0,
				"tint": Color.WHITE,
			})
