extends RefCounted
## Shared multi-hero runtime lifecycle, rally movement, XP/level-up, death/respawn,
## and explicit dispatch to hero-specific combat modules (Malik, Alleria, ...).
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const GridPath = preload("res://scripts/battle/dove_grid_path.gd")
const Malik = preload("res://scripts/battle/dove_hero_malik.gd")
const Alleria = preload("res://scripts/battle/dove_hero_alleria.gd")
const Gerald = preload("res://scripts/battle/dove_hero_gerald.gd")
const Elora = preload("res://scripts/battle/dove_hero_elora.gd")
const Ingvar = preload("res://scripts/battle/dove_hero_ingvar.gd")
const Thor = preload("res://scripts/battle/dove_hero_thor.gd")
var fissures: Array = []
var ice_spikes: Array = []
var chill_auras: Array = []
var thor_chains: Array = []
var thor_thunderclaps: Array = []
var idle_rng := RandomNumberGenerator.new()

static func attack_order(attacks: Array) -> Array:
	var rows: Array = []
	for i in range(attacks.size()):
		var a: Dictionary = attacks[i]
		var chance: float = float(a.chance[-1]) if a.get("chance", 1) is Array else float(a.get("chance", 1))
		var cooldown: Variant = a.get("cooldown", null)
		if cooldown is Array: cooldown = cooldown[-1]
		rows.append([i, chance, cooldown])
	rows.sort_custom(func(o1, o2):
		if o1[1] != o2[1]: return o1[1] < o2[1]
		if o1[2] != null and o2[2] != null and float(o1[2]) != float(o2[2]): return float(o1[2]) > float(o2[2])
		return o1[0] < o2[0])
	var out: Array = []
	for row: Array in rows: out.append(int(row[0]))
	return out

static func _spawn_point(sim, hero_index: int) -> Vector2:
	var custom: Variant = sim.data.layout.get("custom_spawn_pos", null)
	if custom is Array and hero_index < custom.size() and custom[hero_index] is Dictionary:
		var entry: Dictionary = custom[hero_index]
		if entry.has("pos"): return sim.vec(entry.pos)
		if entry.has("x"): return sim.vec(entry)
	elif custom is Dictionary and custom.has("x"):
		return sim.vec(custom)
	for entry: Dictionary in sim.data.layout.entities_list:
		if entry.template == "decal_defend_point": return sim.vec(entry.pos)
	return Vector2.ZERO

func reset(sim) -> void:
	fissures.clear()
	ice_spikes.clear()
	chill_auras.clear()
	thor_chains.clear()
	thor_thunderclaps.clear()
	idle_rng.seed = int(sim.data.get("level", {}).get("id", 1)) * 1009 + 7
	var selected: Array = sim.data.get("battle_heroes", [])
	for hero_index in range(selected.size()):
		var name: String = str(selected[hero_index])
		var t: Dictionary = sim.templates[name]
		t.health.hp_max = t.hero.level_stats.hp_max[0]
		var point := _spawn_point(sim, hero_index)
		var hero: Dictionary = sim._soldier(name, "", 0, point, point)
		hero.hero = t.hero.duplicate(true)
		hero.hero.level = 1
		hero.hero.xp = 0
		hero.hero.xp_queued = 0
		hero.attack_ts = []
		if t.has("melee"):
			for _i in range(t.melee.attacks.size()): hero.attack_ts.append(0)
			hero.attack_order = attack_order(t.melee.attacks)
		else:
			hero.attack_order = []
		if name == "hero_alleria":
			Alleria.init_hero(hero, t, attack_order(t.ranged.attacks))
		elif name == "hero_gerald":
			Gerald.init_hero(hero, t)
		elif name == "hero_elora":
			Elora.init_hero(hero, t, attack_order(t.ranged.attacks))
		elif name == "hero_ingvar":
			Ingvar.init_hero(hero, t)
		elif name == "hero_thor":
			Thor.init_hero(hero, t)
		hero.dest = point
		hero.rally_center = point
		hero.rallying = false
		hero.waypoints = []
		hero.regen_counter = 0.0
		hero.last_block_at = 0
		hero.idle_flip_ts = -1000
		hero.idle_flip_counter = 0.0
		hero.hero_phase = "intro"
		hero.playback_loop = false
		hero.health_bar_hidden = true
		hero.can_click = true
		level_up(sim, hero)
		var lvl_anim := _levelup_state(sim, hero)
		sim._state(hero, lvl_anim, true)
		hero.busy_until = sim.tick + animation_ticks(sim, hero, lvl_anim)
		voice(sim, t, "insert")

static func _levelup_state(sim, hero: Dictionary) -> String:
	var sprite: Dictionary = sim.templates[hero.template].render.sprites[0]
	if sim.animations.has(Anim.key(sprite, "levelup")): return "levelup"
	if sim.animations.has(Anim.key(sprite, "levelUp")): return "levelUp"
	return "levelup"

static func animation_ticks(sim, hero: Dictionary, state: String) -> int:
	var pfx: String = str(hero.get("prefix", ""))
	if not pfx.is_empty() and sim.animations.has(pfx + "_" + state):
		return Anim.duration(sim.animations, pfx + "_" + state)
	return Anim.duration(sim.animations, Anim.key(sim.templates[hero.template].render.sprites[0], state))

static func voice(sim, t: Dictionary, event: String) -> void:
	if t.get("sound_events", {}).has(event): sim.event.emit("sound", {"id": t.sound_events[event]})

static func level_up(sim, hero: Dictionary) -> void:
	match str(hero.template):
		"hero_malik": Malik.level_up(sim, hero)
		"hero_alleria": Alleria.level_up(sim, hero)
		"hero_gerald": Gerald.level_up(sim, hero)
		"hero_elora": Elora.level_up(sim, hero)
		"hero_ingvar": Ingvar.level_up(sim, hero)
		"hero_thor": Thor.level_up(sim, hero)

static func try_dodge(sim, defender: Dictionary, attacker: Dictionary, attack: Dictionary, is_ranged: bool = false) -> bool:
	if defender.is_empty() or defender.hp <= 0: return false
	if defender.template == "hero_gerald":
		return Gerald.can_dodge(sim, defender, attacker, attack, is_ranged)
	var dodge: Dictionary = sim.templates[defender.template].get("dodge", {})
	if dodge.is_empty(): return false
	if int(defender.get("stun_count", 0)) > 0: return false
	if (int(attack.get("damage_type", 0)) & 33554432) != 0: return false
	return sim.rng.randf() <= float(dodge.get("chance", 0.0))

static func gain_skill_xp(hero: Dictionary, name: String) -> void:
	var skill: Dictionary = hero.hero.skills[name]
	var rank: int = int(skill.level)
	if rank > 0:
		hero.hero.xp_queued += float(skill.xp_gain[rank - 1]) if skill.has("xp_gain") else rank * float(skill.xp_gain_factor)

static func update_xp(sim, hero: Dictionary) -> bool:
	if float(hero.hero.xp_queued) == 0: return false
	var rules: Dictionary = sim.data.hero_rules
	var difficulty: int = int(sim.data.level.difficulty)
	var multiplier: float = float(rules.hero_xp_gain_per_difficulty_mode[difficulty - 1])
	if int(sim.data.level.id) <= 9: multiplier *= 0.1 * int(sim.data.level.id)
	hero.hero.xp += floorf(float(hero.hero.xp_queued) * multiplier + 0.5)
	hero.hero.xp_queued = 0
	var level: int = int(hero.hero.level)
	if level >= 10 or float(hero.hero.xp) < float(rules.hero_xp_thresholds[level - 1]): return false
	hero.hero.level = level + 1
	level_up(sim, hero)
	sim.event.emit("sound", {"id": "HeroLevelUp"})
	sim.event.emit("hero_level_up", {"id": hero.id, "level": hero.hero.level})
	return true

static func move_command(sim, hero: Dictionary, point: Vector2) -> bool:
	if hero.is_empty() or not hero.has("hero") or hero.hp <= 0 or hero.hero_phase == "respawn": return false
	var t: Dictionary = sim.templates[hero.template]
	if not sim.valid_ground(point, int(t.nav_grid.valid_terrains_dest)): return false
	if t.hero_rally.requires_node_nearby and not sim._valid_node_nearby(point, 1.0, sim.NF_RALLY): return false
	var points: Variant = GridPath.new().waypoints(sim.data.terrain, hero.pos, hero.dest, point, int(t.nav_grid.valid_terrains))
	if points == null: return false
	hero.waypoints = points
	hero.dest = point
	hero.rally_center = point
	hero.hero_move_pending = true
	return true

static func step_waypoints(unit: Dictionary, distance: float) -> bool:
	var start_pos: Vector2 = unit.pos
	var remaining: float = maxf(0.0, distance)
	while true:
		if not unit.has("walk_point"):
			unit.walk_point = unit.waypoints.pop_front() if not unit.waypoints.is_empty() else unit.dest
		var target: Vector2 = unit.walk_point
		var delta: Vector2 = target - unit.pos
		var seg_len: float = delta.length()
		if seg_len <= remaining + 0.0001:
			unit.pos = target
			remaining = maxf(0.0, remaining - seg_len)
			if not unit.waypoints.is_empty():
				unit.walk_point = unit.waypoints.pop_front()
				if remaining <= 0.0001:
					break
				continue
			if not unit.pos.is_equal_approx(unit.dest):
				unit.walk_point = unit.dest
				if remaining <= 0.0001:
					break
				continue
			unit.pos = unit.dest
			unit.erase("walk_point")
			var final_move: Vector2 = unit.pos - start_pos
			if absf(final_move.x) > maxf(0.25, absf(final_move.y) * 0.35):
				unit.flip = final_move.x < 0.0
			return false
		unit.pos = unit.pos + (delta / seg_len) * remaining
		break
	var move_delta: Vector2 = unit.pos - start_pos
	if absf(move_delta.x) > maxf(0.25, absf(move_delta.y) * 0.35):
		unit.flip = move_delta.x < 0.0
	return true

func _step_idle_flip(sim, hero: Dictionary, t: Dictionary) -> void:
	if int(hero.get("stun_count", 0)) > 0: return
	var spec: Dictionary = t.get("idle_flip", {})
	var cooldown: float = float(spec.get("cooldown", 5.0))
	var chance: float = float(spec.get("chance", 0.4))
	var last_ts: int = int(hero.get("idle_flip_ts", -1000))
	if sim.tick - last_ts > 2 or sim.tick < last_ts:
		hero.idle_flip_counter = 0.0
	hero.idle_flip_ts = sim.tick
	hero.idle_flip_counter = float(hero.get("idle_flip_counter", 0.0)) + sim.STEP
	if float(hero.idle_flip_counter) > cooldown:
		hero.idle_flip_counter = 0.0
		if idle_rng.randf() < chance:
			hero.flip = not bool(hero.flip)

func step(sim, hero: Dictionary) -> void:
	var t: Dictionary = sim.templates[hero.template]
	if hero.hero_phase in ["intro", "levelup"]:
		if sim.tick < int(hero.busy_until): return
		hero.hero_phase = "active"
		hero.health_bar_hidden = false
		Elora.sync_frost_layer(hero, true)
		sim._state(hero, "idle", true)
		if hero.hp <= 0: death_step(sim, hero, t)
		return
	if hero.template == "hero_alleria" and hero.hero_phase == "callofwild":
		Alleria.step_callofwild(sim, hero, t)
		return
	if hero.template == "hero_ingvar":
		Ingvar.step_bear_regen(sim, hero)
		if hero.hero_phase == "to_bear":
			Ingvar.step_to_bear(sim, hero)
			return
		if hero.hero_phase == "to_viking":
			Ingvar.step_to_viking(sim, hero, t)
			return
	if hero.hp <= 0 or hero.hero_phase == "respawn":
		death_step(sim, hero, t)
		return
	if int(hero.get("stun_count", 0)) > 0:
		if hero.hero_phase == "moving":
			hero.vis = t.vis.duplicate(true)
			hero.move_immune = 0
			hero.erase("walk_point")
			hero.waypoints = []
		hero.pending = {}
		hero.hero_phase = "active"
		sim._state(hero, "idle")
		return
	if hero.template == "hero_gerald" and Gerald.consume_dodge(sim, hero, t):
		return
	if hero.template == "hero_gerald" and hero.hero_phase == "counter":
		Gerald.step_counter(sim, hero, t)
		return
	if hero.get("hero_move_pending", false):
		if hero.template == "hero_alleria": Alleria.on_rally(sim, hero)
		sim._unblock(hero)
		hero.pending = {}
		hero.hero_move_pending = false
		hero.hero_phase = "moving"
		hero.vis = t.vis.duplicate(true)
		hero.vis.bans = 0xffffffff
		hero.move_immune = int(t.hero_rally.immune_to)
		hero.erase("walk_point")
		hero.walk_arrived = false
		voice(sim, t, "change_rally_point")
	if hero.hero_phase == "moving":
		if hero.template == "hero_elora": Elora.emit_run_particles(sim, hero)
		var distance: float = float(t.motion.max_speed) * sim.STEP * sim.modifiers.speed(hero.id, sim)
		if step_waypoints(hero, distance):
			sim._state(hero, "running")
			return
		hero.hero_phase = "active"
		hero.vis = t.vis.duplicate(true)
		hero.move_immune = 0
		sim._state(hero, "idle", true)
		return
	if hero.hero_phase == "attack":
		attack_step(sim, hero, t)
		return
	if hero.template == "hero_alleria" and hero.hero_phase == "ranged":
		Alleria.step_ranged(sim, hero, t)
		return
	if hero.template == "hero_gerald":
		if hero.hero_phase == "paladin": Gerald.step_paladin(sim, hero); return
		if hero.hero_phase == "courage": Gerald.step_courage(sim, hero, t); return
	if hero.template == "hero_elora":
		if hero.hero_phase == "ice_storm": Elora.step_ice_storm(sim, hero, t, ice_spikes); return
		if hero.hero_phase == "chill": Elora.step_chill(sim, hero, t, chill_auras); return
		if hero.hero_phase == "ranged": Elora.step_ranged(sim, hero, t); return
	if hero.template == "hero_ingvar":
		if hero.hero_phase == "ancestors": Ingvar.step_ancestors(sim, hero, t); return
		if hero.hero_phase == "bear_attack": Ingvar.step_bear_attack(sim, hero, t); return
	if hero.template == "hero_thor":
		if hero.hero_phase == "thunderclap": Thor.step_thunderclap(sim, hero, t); return
	if update_xp(sim, hero):
		if not hero.get("is_bear", false):
			var lvl_anim := _levelup_state(sim, hero)
			hero.hero_phase = "levelup"
			hero.busy_until = sim.tick + animation_ticks(sim, hero, lvl_anim)
			sim._state(hero, lvl_anim, true)
			return
	if hero.template == "hero_alleria" and Alleria.try_callofwild(sim, hero, t):
		return
	if hero.template == "hero_gerald":
		if Gerald.try_paladin(sim, hero, t): return
		if Gerald.try_courage(sim, hero, t): return
	if hero.template == "hero_elora":
		if Elora.try_ice_storm(sim, hero, t): return
		if Elora.try_chill(sim, hero, t): return
		if int(hero.target) != 0 and Elora.try_ranged(sim, hero, t): return
	if hero.template == "hero_ingvar":
		if Ingvar.try_bear(sim, hero, t): return
		if Ingvar.try_ancestors(sim, hero, t): return
	if hero.template == "hero_thor":
		if Thor.try_thunderclap(sim, hero, t): return
	var target: Dictionary = sim.unit_by_id(int(hero.target))
	if target.is_empty() or target.hp <= 0 or not hero.id in target.blockers or not Targets.matches(sim, target, {"vis_flags": 1, "vis_bans": 256}):
		sim._unblock(hero)
		target = pick_target(sim, hero, t)
	elif target.blockers.find(hero.id) > 0:
		var alternate: Dictionary = sim._soldier_target(hero, true)
		if not alternate.is_empty():
			sim._unblock(hero)
			target = alternate
	if not target.is_empty():
		if hero.target == 0:
			hero.target = target.id
			target.blockers.append(hero.id)
			target.blocker = target.blockers[0]
		var slot: Vector2 = sim.melee_slot(hero, target)
		var arrived: bool = hero.pos.is_equal_approx(slot)
		if sim._soldier_move(hero, slot, float(t.motion.max_speed)) or not arrived:
			if hero.pos.is_equal_approx(slot):
				hero.flip = target.pos.x < hero.pos.x
			return
		hero.flip = target.pos.x < hero.pos.x
		var index := choose_attack(sim, hero, target, t)
		if index >= 0:
			var attack: Dictionary = t.melee.attacks[index]
			if hero.template == "hero_ingvar" and Ingvar.start_bear_attack(sim, hero, target, t, index):
				return
			if attack.has("xp_from_skill"): gain_skill_xp(hero, attack.xp_from_skill)
			hero.pending = {"index": index, "target": target.id, "started": sim.tick, "at": sim.tick + sim.source_wait_ticks(sim.tick, float(attack.hit_time)), "resolved": false}
			hero.hero_phase = "attack"
			hero.busy_until = sim.tick + animation_ticks(sim, hero, attack.animation)
			sim._state(hero, attack.animation, true)
			if attack.get("sound", "") != "": sim.event.emit("sound", {"id": attack.sound})
		elif hero.state == "running": sim._state(hero, "idle", true)
	else:
		if hero.template == "hero_alleria" and Alleria.try_ranged(sim, hero, t):
			return
		if hero.template == "hero_elora" and Elora.try_ranged(sim, hero, t):
			return
		if sim._soldier_move(hero, hero.dest, float(t.motion.max_speed)): return
		sim._state(hero, "idle")
		_step_idle_flip(sim, hero, t)
		if float(sim.tick - int(hero.last_hit)) / 30.0 > float(t.regen.last_hit_standoff_time):
			hero.regen_counter += sim.STEP
			if float(hero.regen_counter) > float(t.regen.cooldown):
				hero.hp = minf(float(hero.max_hp), float(hero.hp) + ceilf(float(hero.max_hp) * float(sim.data.hero_rules.soldier_regen_factor)))
				hero.regen_counter = 0.0

static func pick_target(sim, hero: Dictionary, t: Dictionary) -> Dictionary:
	if float(sim.tick - int(hero.last_block_at)) / 30.0 < 0.1: return {}
	var chosen := {}
	var nearest := INF
	for enemy: Dictionary in sim.enemies:
		if not Targets.matches(sim, enemy, {"vis_flags": 1, "vis_bans": 256}) or (sim._terrain_flags(enemy.pos) & 256) != 0: continue
		if sim.templates[enemy.template].enemy.has("max_blockers") and not enemy.blockers.is_empty(): continue
		var distance: float = hero.rally_center.distance_squared_to(enemy.pos)
		if sim.distance(hero.rally_center, enemy.pos) <= float(t.melee.range) and distance < nearest:
			chosen = enemy
			nearest = distance
	if chosen.is_empty(): hero.last_block_at = sim.tick
	return chosen

static func choose_attack(sim, hero: Dictionary, target: Dictionary, t: Dictionary) -> int:
	return Malik.choose_attack(sim, hero, target, t)

func attack_step(sim, hero: Dictionary, t: Dictionary) -> void:
	Malik.attack_step(sim, hero, t, fissures)

static func death_step(sim, hero: Dictionary, t: Dictionary) -> void:
	if hero.hero_phase not in ["death", "tombstone", "respawn"]:
		if hero.template == "hero_ingvar" and hero.get("is_bear", false):
			hero.health_bar_hidden = true
			hero.can_click = false
			hero.pending = {}
			hero.move_immune = 0
			hero.vis = t.vis.duplicate(true)
			sim._unblock(hero)
			Ingvar.start_go_viking(sim, hero, t, "death", 0.0)
			return
		hero.hero_phase = "death"
		hero.hero_death_at = sim.tick
		hero.health_bar_hidden = true
		hero.can_click = false
		hero.pending = {}
		hero.move_immune = 0
		if hero.template == "hero_ingvar":
			hero.is_bear = false
			hero.prefix = "hero_ingvar"
			hero.immune_to = 0
			t.melee.attacks[0].disabled = false
			t.melee.attacks[1].disabled = false
			t.melee.attacks[2].disabled = true
			t.sound_events.change_rally_point = t.sound_events.change_rally_point_viking
		hero.vis = t.vis.duplicate(true)
		Elora.sync_frost_layer(hero, false)
		sim._unblock(hero)
		sim._state(hero, "death", true)
		var kind: int = int(hero.get("last_damage_types", 0))
		if (kind & int(sim.data.hero_rules.death_hide_types)) != 0:
			hero.hidden = true
			if (kind & 8192) != 0: sim.add_effect("fx_soldier_desintegrate", hero.pos)
			elif (kind & 32768) != 0:
				sim.add_effect("fx_unit_explode", hero.pos)
				sim.add_effect("decal_blood_pool", hero.pos, {"state": t.unit.blood_color})
				sim.event.emit("sound", {"id": "DeathEplosion"})
		else: voice(sim, t, "death")
	if hero.hero_phase == "respawn":
		if sim.tick < int(hero.busy_until): return
		hero.hp = hero.max_hp
		hero.dead_at = -1
		hero.hidden = false
		hero.ignore_damage = false
		hero.last_damage_types = 0
		hero.health_bar_hidden = false
		hero.hero_phase = "active"
		hero.last_hit = sim.tick
		hero.can_click = true
		Elora.sync_frost_layer(hero, true)
		sim._state(hero, "idle", true)
		return
	var elapsed: int = sim.tick - int(hero.hero_death_at)
	if hero.hero_phase == "death" and elapsed >= maxi(sim.frames(float(hero.hero.tombstone_show_time)), animation_ticks(sim, hero, "death")):
		hero.hero_phase = "tombstone"
		hero.hidden = true
		sim.effects.append({"template": hero.hero.tombstone_decal, "pos": hero.pos, "at": sim.tick, "duration": sim.frames(float(t.health.dead_lifetime)) - elapsed, "hero_tombstone": hero.id})
	if elapsed >= sim.frames(float(t.health.dead_lifetime)):
		sim.effects = sim.effects.filter(func(f): return int(f.get("hero_tombstone", 0)) != int(hero.id))
		hero.hidden = false
		hero.ignore_damage = true
		hero.hero_phase = "respawn"
		hero.busy_until = sim.tick + animation_ticks(sim, hero, "respawn")
		sim._state(hero, "respawn", true)
		voice(sim, t, "respawn")

func apply_thor_mod(sim, template: String, target: Dictionary, level: int, source: String) -> bool:
	if template == "mod_hero_thor_chainlightning":
		return Thor.apply_chainlightning(sim, target, level, source, thor_chains)
	if template == "mod_hero_thor_thunderclap":
		return Thor.apply_thunderclap(sim, target, level, source, thor_thunderclaps)
	return false

func step_auras(sim) -> void:
	Malik.step_auras(sim, fissures)
	Elora.step_ice_spikes(sim, ice_spikes)
	Elora.step_chill_auras(sim, chill_auras)
	Thor.step_chains(sim, thor_chains)
	Thor.step_thunderclaps(sim, thor_thunderclaps)

func queue(view) -> void:
	Elora.queue(view, ice_spikes, chill_auras)
	Thor.queue(view, thor_thunderclaps)

func step_wildcat(sim, pet: Dictionary) -> void:
	Alleria.step_wildcat(sim, pet)

func wildcat_died(sim, pet: Dictionary, damage_type: int) -> void:
	Alleria.wildcat_died(sim, pet, damage_type)
