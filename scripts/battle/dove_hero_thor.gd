extends RefCounted
## Thor (hero_thor) combat adapter.
## Implements kr1/heroes/hero_thor/templates.lua:
## - 1-10 level_stats (hp, armor, melee dmg, melee_cooldown, lightning_heal)
## - Chain Lightning melee (attacks[2]): side_effect (-1s thunderclap CD), primary electrical damage
##   + mod_tesla_overcharge, delayed ray_hero_thor fan (5/7/9 rays) -> mod_ray_hero_thor DPS
## - Thunderclap ranged (ranged.attacks[1]): hammer_hero_thor bolt -> primary electrical dmg + stun
##   -> delayed AoE electrical dmg + random [2, 3/4/6]s stun + mod_tesla_overcharge + 2-layer FX
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const Alleria = preload("res://scripts/battle/dove_hero_alleria.gd")

static func init_hero(hero: Dictionary, t: Dictionary) -> void:
	hero.ranged_ts = []
	for _i in range(t.ranged.attacks.size()):
		hero.ranged_ts.append(0)
	hero.lightning_heal = float(t.get("lightning_heal", 20.0))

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
	t.melee.cooldown = float(stats.melee_cooldown[level - 1])
	t.melee.attacks[0].cooldown = float(stats.melee_cooldown[level - 1])
	t.melee.attacks[1].cooldown = float(stats.melee_cooldown[level - 1])
	hero.lightning_heal = float(stats.lightning_heal[level - 1])
	t.lightning_heal = hero.lightning_heal
	_upgrade_skill(hero, "chainlightning", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.melee.attacks[1]
		a.disabled = false
		a.level = int(s.level)
		a.chance = float(s.chance[int(s.level) - 1])
		var mod_t: Dictionary = sim.templates[str(a.mod)]
		mod_t.chainlightning.count = int(s.count[int(s.level) - 1])
		mod_t.chainlightning.damage = float(s.damage_max[int(s.level) - 1]))
	_upgrade_skill(hero, "thunderclap", level, func(s: Dictionary) -> void:
		var a: Dictionary = t.ranged.attacks[0]
		a.disabled = false
		a.level = int(s.level)
		var bt: Dictionary = sim.templates[str(a.bullet)]
		var mod_t: Dictionary = sim.templates[str(bt.bullet.mod)]
		mod_t.thunderclap.damage = float(s.damage_max[int(s.level) - 1])
		mod_t.thunderclap.secondary_damage = float(s.secondary_damage_max[int(s.level) - 1])
		mod_t.thunderclap.stun_duration_max = float(s.stun_duration[int(s.level) - 1])
		mod_t.thunderclap.max_range = float(s.max_range[int(s.level) - 1]))

static func _anim_ticks(sim, hero: Dictionary, state: String) -> int:
	return Anim.duration(sim.animations, Anim.key(sim.templates[hero.template].render.sprites[0], state))

static func _gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func chain_side_effect(hero: Dictionary) -> void:
	if hero.template == "hero_thor" and hero.has("ranged_ts") and not hero.ranged_ts.is_empty():
		hero.ranged_ts[0] = int(hero.ranged_ts[0]) - 30

static func try_thunderclap(sim, hero: Dictionary, t: Dictionary) -> bool:
	var a: Dictionary = t.ranged.attacks[0]
	if a.get("disabled", false): return false
	if float(sim.tick - int(hero.ranged_ts[0])) / 30.0 <= float(a.cooldown) * float(t.unit.cooldown_factor):
		return false
	var candidates: Array = Alleria.foremost_enemies_in_range(sim, hero.pos, float(a.get("min_range", 0.0)), float(a.max_range), a)
	if candidates.is_empty(): return false
	var target: Dictionary = candidates[0]
	hero.flip = target.pos.x < hero.pos.x
	if a.has("xp_from_skill"): _gain_skill_xp(hero, str(a.xp_from_skill))
	hero.hero_phase = "thunderclap"
	hero.pending = {
		"started": sim.tick,
		"shoot_at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.shoot_time)),
		"target": target.id,
		"aim": target.pos,
		"fired": false,
	}
	hero.busy_until = sim.tick + _anim_ticks(sim, hero, str(a.animation))
	sim._state(hero, str(a.animation), true)
	return true

static func step_thunderclap(sim, hero: Dictionary, t: Dictionary) -> void:
	var p: Dictionary = hero.pending
	if p.is_empty():
		hero.hero_phase = "active"
		return
	var a: Dictionary = t.ranged.attacks[0]
	if not p.fired and sim.tick >= int(p.shoot_at):
		p.fired = true
		hero.ranged_ts[0] = int(p.started)
		var target: Dictionary = sim.unit_by_id(int(p.target))
		var offset: Vector2 = sim.vec(a.bullet_start_offset[0])
		offset.x *= -1.0 if hero.flip else 1.0
		var origin: Vector2 = hero.pos + offset
		var aim: Vector2 = p.aim
		var tid: int = 0
		if not target.is_empty() and target.hp > 0 and target.pos.distance_to(p.aim) <= float(a.get("max_track_distance", 128.0)):
			aim = target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)
			tid = target.id
		if str(a.get("sound_shoot", "")) != "":
			sim.event.emit("sound", {"id": str(a.sound_shoot)})
		var proj: Dictionary = sim._projectile(str(a.bullet), tid, origin, aim, 1.0, hero)
		proj.level = int(a.get("level", 1))
		proj.source = hero.id
		proj.playback_state = "flying"
	if sim.tick >= int(hero.busy_until):
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle", true)

static func apply_chainlightning(sim, target: Dictionary, level: int, source_str: String, active_chains: Array) -> bool:
	var tmpl: Dictionary = sim.templates["mod_hero_thor_chainlightning"]
	var cl: Dictionary = tmpl.chainlightning
	var source_id: int = int(source_str) if source_str.is_valid_int() else 0
	if not target.is_empty() and target.hp > 0:
		sim.damage(target, float(cl.damage), int(cl.damage_type), source_id)
		if target.hp > 0:
			sim.modifiers.apply(sim, str(cl.mod), target, level, source_str)
	active_chains.append({
		"source_id": source_id,
		"level": level,
		"trigger_at": sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(cl.chain_delay)),
	})
	return true

static func step_chains(sim, active_chains: Array) -> void:
	for job: Dictionary in active_chains.duplicate():
		if sim.tick < int(job.trigger_at): continue
		active_chains.erase(job)
		var source: Dictionary = sim.unit_by_id(int(job.source_id))
		if source.is_empty(): continue
		var cl: Dictionary = sim.templates["mod_hero_thor_chainlightning"].chainlightning
		var offset: Vector2 = sim.vec(cl.offset)
		offset.x *= -1.0 if source.get("flip", false) else 1.0
		var chain_pos: Vector2 = source.pos + offset
		var targets: Array = []
		var rule := {"vis_flags": int(cl.get("vis_flags", 0)), "vis_bans": int(cl.get("vis_bans", 0))}
		for e: Dictionary in sim.enemies:
			if e.hp <= 0 or not Targets.matches(sim, e, rule): continue
			var d: float = sim.distance(chain_pos, e.pos)
			if d >= float(cl.min_range) and d <= float(cl.max_range):
				targets.append(e)
		if targets.is_empty(): continue
		var count: int = int(cl.count)
		for _i in range(count):
			var picked: Dictionary = targets[sim.rng.randi_range(0, targets.size() - 1)]
			var dest: Vector2 = picked.pos + sim.vec(sim.unit_template(picked).unit.hit_offset)
			var proj: Dictionary = sim._projectile(str(cl.bullet), picked.id, chain_pos, dest, 1.0, source)
			proj.level = int(job.level)
			proj.source = int(job.source_id)
			proj.playback_loop = false
			proj.start_at = sim.tick + 1
			proj.hidden = true

static func step_ray(sim, p: Dictionary, b: Dictionary) -> void:
	if sim.tick < int(p.get("start_at", 0)): return
	var target: Dictionary = sim.unit_by_id(int(p.target))
	if not p.has("thor_ray_started"):
		p.thor_ray_started = true
		p.at = sim.tick
		if target.is_empty() or target.hp <= 0:
			p.done = true
			return
		p.hidden = false
		_update_ray_sprite(sim, p, target)
		sim.modifiers.apply(sim, str(b.mod), target, int(p.get("level", 1)), str(p.source))
	if not target.is_empty():
		_update_ray_sprite(sim, p, target)
	var dur: int = Anim.duration(sim.animations, "ray_hero_thor")
	if sim.tick - int(p.at) >= dur:
		p.done = true

static func _update_ray_sprite(sim, p: Dictionary, target: Dictionary) -> void:
	var dest: Vector2 = target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)
	p.to = dest
	p.rotation = (dest - p.pos).angle()
	var tmpl: Dictionary = sim.templates[p.template]
	var sx: float = p.pos.distance_to(dest) / float(tmpl.image_width)
	var sy: float = (0.4 + clampf(sx * 0.6, 0.0, 0.6)) * float(tmpl.get("bounce_scale_y", 1.0))
	p.sprite_scale = Vector2(sx, sy)

static func apply_thunderclap(sim, target: Dictionary, level: int, source_str: String, active_claps: Array) -> bool:
	if target.is_empty(): return false
	var tmpl: Dictionary = sim.templates["mod_hero_thor_thunderclap"]
	var tc: Dictionary = tmpl.thunderclap
	var source_id: int = int(source_str) if source_str.is_valid_int() else 0
	var pos: Vector2 = target.pos
	if target.hp > 0:
		sim.damage(target, float(tc.damage), int(tc.damage_type), source_id)
		if target.hp > 0:
			sim.modifiers.apply(sim, str(tc.mod_stun), target, level, source_str)
	if str(tc.get("sound", "")) != "":
		sim.event.emit("sound", {"id": str(tc.sound)})
	var explode_at: int = sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(tc.explosion_delay))
	var remove_at: int = explode_at + sim.source_unconditional_wait_ticks(explode_at, 24.0 / 30.0)
	active_claps.append({
		"template": "mod_hero_thor_thunderclap",
		"pos": pos,
		"target_id": int(target.id),
		"source_id": source_id,
		"source_str": source_str,
		"level": level,
		"at": sim.tick,
		"explode_at": explode_at,
		"exploded": false,
		"remove_at": remove_at,
	})
	return true

static func step_thunderclaps(sim, active_claps: Array) -> void:
	for job: Dictionary in active_claps.duplicate():
		if not job.exploded and sim.tick >= int(job.explode_at):
			job.exploded = true
			var tc: Dictionary = sim.templates["mod_hero_thor_thunderclap"].thunderclap
			var max_range: float = float(tc.get("max_range", tc.get("radius", 70.0)))
			var rule := {"vis_flags": int(tc.get("vis_flags", 0)), "vis_bans": int(tc.get("vis_bans", 0))}
			for e: Dictionary in sim.enemies:
				if e.id == int(job.target_id) or e.hp <= 0 or not Targets.matches(sim, e, rule): continue
				if sim.distance(job.pos, e.pos) <= max_range:
					sim.damage(e, float(tc.secondary_damage), int(tc.secondary_damage_type), int(job.source_id))
					if e.hp > 0:
						var stun_dur: float = sim.rng.randf_range(float(tc.stun_duration_min), float(tc.stun_duration_max))
						sim.modifiers.apply(sim, str(tc.mod_stun), e, int(job.level), str(job.source_str), stun_dur)
						sim.modifiers.apply(sim, str(tc.mod_fx), e, int(job.level), str(job.source_str))
			sim.add_effect(str(tc.fx), job.pos)
		if sim.tick >= int(job.remove_at):
			active_claps.erase(job)

static func queue(view, active_claps: Array) -> void:
	for job: Dictionary in active_claps:
		view._queue_template(str(job.template), job.pos, "", int(job.at), false, false, 1, false, "", {"playback_loop": false})
