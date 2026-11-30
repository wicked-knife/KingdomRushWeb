extends RefCounted
## Rotten Forest (L15) & Fungal Forest (L22) bosses, spawners, and portals:
## - eb_greenmuck (ranged bomb barrage + area melee + s15_rotten_spawner interrupt on death)
## - eb_myconid (spores poison + myconid_spawner mushroom bursts + on-death 12 mushroom burst)
## - s15_rotten_spawner (wave-indexed periodic enemy_rotten_tree spawner)
## - decal_demon_portal_big (wave path-driven alpha fade in/out)
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const TERRAIN_LAND := 1

var rotten_spawners: Array = []
var myconid_spawners: Array = []
var myconid_death_wait_until: int = -1
var myconid_seen: bool = false

func reset(sim) -> void:
	rotten_spawners.clear()
	myconid_spawners.clear()
	myconid_death_wait_until = -1
	myconid_seen = false
	for e: Dictionary in sim.data.layout.entities_list:
		var t: Dictionary = sim.templates.get(e.template, {})
		if t.get("template_name", "") == "s15_rotten_spawner":
			rotten_spawners.append({
				"template": e.template,
				"entity": str(t.get("entity", "enemy_rotten_tree")),
				"spawn_margin": t.get("spawn_margin", [30, 60]),
				"spawn_timers": t.get("spawn_timers", []),
				"cooldown": 10.0,
				"max_count": 0,
				"last_wave": 0,
				"ts": 0,
				"interrupted": false,
			})

func init_greenmuck(sim, enemy: Dictionary) -> void:
	var t: Dictionary = sim.templates[enemy.template]
	enemy.source_corpse = true
	enemy.boss = {"death_handled": false}
	enemy.mixed_melee_job = {}
	enemy.greenmuck = {
		"shoot_ts": sim.tick,
		"casting": {},
		"death_started": false,
	}
	if t.get("sound_events", {}).has("insert"):
		sim.event.emit("sound", {"id": t.sound_events.insert})

func step_greenmuck(sim, enemy: Dictionary, t: Dictionary) -> bool:
	var gm: Dictionary = enemy.greenmuck
	if enemy.hp <= 0:
		if not enemy.boss.death_handled:
			var death_len: int = Anim.duration(sim.animations, Anim.key(t.render.sprites[0], "death"))
			if not gm.get("death_started", false):
				gm.death_started = true
				enemy.state = "death"
				enemy.state_at = sim.tick
				enemy.playback_loop = false
				if t.get("sound_events", {}).has("death"):
					sim.event.emit("sound", {"id": t.sound_events.death})
			if sim.tick - int(enemy.state_at) >= death_len:
				enemy.boss.death_handled = true
				for sp: Dictionary in rotten_spawners:
					sp.interrupted = true
				sim.event.emit("boss_killed", {"id": enemy.id, "template": enemy.template})
		return true
	if int(enemy.get("stun_count", 0)) > 0:
		gm.casting = {}
		enemy.mixed_melee_job = {}
		enemy.last_dir = Vector2.ZERO
		sim._state(enemy, "idle")
		return true
	var ba: Dictionary = t.timed_attacks.list[0]
	var cast: Dictionary = gm.casting
	if not cast.is_empty():
		enemy.last_dir = Vector2.ZERO
		if not cast.fired and sim.tick >= int(cast.shoot_at):
			cast.fired = true
			_fire_greenmuck_bombs(sim, enemy, ba)
		if sim.tick >= int(cast.end_at):
			gm.casting = {}
			gm.shoot_ts = sim.tick
		return true
	var can_magic: bool = int(enemy.get("silence_count", 0)) == 0
	if can_magic and float(sim.tick - int(gm.shoot_ts)) / 30.0 >= float(ba.cooldown) and enemy.mixed_melee_job.is_empty():
		var targets: Array = _greenmuck_targets(sim, ba)
		if targets.is_empty():
			gm.shoot_ts = sim.tick - sim.frames(float(ba.cooldown)) + sim.frames(0.5)
		else:
			enemy.last_dir = Vector2.ZERO
			sim._state(enemy, str(ba.animation), true)
			gm.casting = {
				"fired": false,
				"shoot_at": sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(ba.shoot_time)),
				"end_at": sim.tick + Anim.duration(sim.animations, Anim.key(t.render.sprites[0], str(ba.animation))),
			}
			return true
	return sim.Behaviors.EnemyMelee.step(sim, enemy, t)

static func _greenmuck_targets(sim, ba: Dictionary) -> Array:
	var found: Array = []
	for s: Dictionary in sim.soldiers:
		if s.hp <= 0:
			continue
		if not sim.modifiers.flags_match(sim, s, ba):
			continue
		found.append(s)
	return found

static func _fire_greenmuck_bombs(sim, enemy: Dictionary, ba: Dictionary) -> void:
	var targets: Array = _greenmuck_targets(sim, ba)
	if targets.is_empty():
		return
	# Fisher-Yates shuffle with deterministic sim.rng
	for i in range(targets.size() - 1, 0, -1):
		var j: int = sim.rng.randi_range(0, i)
		var tmp: Variant = targets[i]
		targets[i] = targets[j]
		targets[j] = tmp
	var o: Vector2 = sim.vec(ba.bullet_start_offset)
	var from: Vector2 = enemy.pos + Vector2(-o.x if enemy.flip else o.x, o.y)
	var bspec: Dictionary = sim.templates[str(ba.bullet)].bullet
	var count: int = mini(int(ba.count), targets.size())
	for i in range(count):
		var target: Dictionary = targets[i]
		var to: Vector2 = target.pos
		var dist: float = from.distance_to(to)
		var flight: float = float(bspec.get("flight_time_base", 0.5666667)) + dist * float(bspec.get("flight_time_factor", 0.00238095))
		sim._projectile(str(ba.bullet), target.id, from, to, flight, enemy)

func init_myconid(sim, enemy: Dictionary) -> void:
	var t: Dictionary = sim.templates[enemy.template]
	enemy.source_corpse = true
	enemy.boss = {"death_handled": false}
	myconid_seen = true
	enemy.myconid = {
		"spore_ts": sim.tick,
		"summon_index": 0,
		"casting": {},
		"death_started": false,
		"death_spawn_at": -1,
		"death_spawned": false,
	}
	if t.get("sound_events", {}).has("insert"):
		sim.event.emit("sound", {"id": t.sound_events.insert})

func step_myconid(sim, enemy: Dictionary, t: Dictionary) -> bool:
	var mc: Dictionary = enemy.myconid
	if enemy.hp <= 0:
		if not mc.death_started:
			mc.death_started = true
			enemy.state = "death"
			enemy.state_at = sim.tick
			enemy.playback_loop = false
			var wait_ticks: int = sim.source_unconditional_wait_ticks(sim.tick, float(t.on_death_spawn_wait))
			mc.death_spawn_at = sim.tick + wait_ticks
			myconid_death_wait_until = maxi(myconid_death_wait_until, int(mc.death_spawn_at) + 1)
			if t.get("sound_events", {}).has("death"):
				sim.event.emit("sound", {"id": t.sound_events.death})
		if not mc.death_spawned and sim.tick >= int(mc.death_spawn_at):
			mc.death_spawned = true
			_queue_myconid_spawner(sim, enemy, t, int(t.on_death_spawn_count), 0)
			enemy.boss.death_handled = true
			sim.event.emit("boss_killed", {"id": enemy.id, "template": enemy.template})
		return true
	if int(enemy.get("stun_count", 0)) > 0:
		mc.casting = {}
		enemy.last_dir = Vector2.ZERO
		sim._state(enemy, "idle")
		return true
	var sa: Dictionary = t.timed_attacks.list[0]
	var cast: Dictionary = mc.casting
	if not cast.is_empty():
		enemy.last_dir = Vector2.ZERO
		if not cast.fx_done and sim.tick >= int(cast.fx_at):
			cast.fx_done = true
			var fx_pos: Vector2 = enemy.pos + sim.vec(sa.get("fx_offset", {"x": 0, "y": 0}))
			sim.add_effect(str(sa.fx), fx_pos)
		if not cast.mod_done and sim.tick >= int(cast.mod_at):
			cast.mod_done = true
			for s: Dictionary in sim.soldiers:
				if s.hp <= 0:
					continue
				if not sim.modifiers.flags_match(sim, s, sa):
					continue
				if sim.distance(enemy.pos, s.pos) <= float(sa.radius):
					sim.modifiers.apply(sim, str(sa.mod), s, 1, str(enemy.id))
		if not cast.spawn_done and sim.tick >= int(cast.spawn_at):
			cast.spawn_done = true
			var counts: Array = sa.summon_counts
			var idx: int = mini(int(mc.summon_index), counts.size() - 1)
			_queue_myconid_spawner(sim, enemy, t, int(counts[idx]), enemy.id)
			mc.summon_index = int(mc.summon_index) + 1
		if sim.tick >= int(cast.end_at):
			mc.casting = {}
			mc.spore_ts = sim.tick
		return true
	var can_magic: bool = int(enemy.get("silence_count", 0)) == 0
	if can_magic and int(enemy.node) + 1 > int(sa.min_nodes) and float(sim.tick - int(mc.spore_ts)) / 30.0 >= float(sa.cooldown):
		var waits: Array = sa.wait_times
		var w_fx: int = sim.source_wait_ticks(sim.tick, float(waits[0]))
		var w_mod: int = w_fx + sim.source_wait_ticks(sim.tick + w_fx, float(waits[1]))
		var w_sp: int = w_mod + sim.source_wait_ticks(sim.tick + w_mod, float(waits[2]))
		var w_end: int = w_sp + sim.source_wait_ticks(sim.tick + w_sp, float(sa.final_wait))
		enemy.last_dir = Vector2.ZERO
		enemy.pending = {}
		sim._state(enemy, str(sa.animation), true)
		if sa.has("sound"):
			sim.event.emit("sound", {"id": sa.sound})
		mc.casting = {
			"fx_at": sim.tick + w_fx,
			"mod_at": sim.tick + w_mod,
			"spawn_at": sim.tick + w_sp,
			"end_at": sim.tick + w_end,
			"fx_done": false,
			"mod_done": false,
			"spawn_done": false,
		}
		return true
	return false

func _queue_myconid_spawner(sim, boss: Dictionary, boss_t: Dictionary, count: int, owner_id: int) -> void:
	var sp_name: String = str(boss_t.get("spawner_entity", "myconid_spawner"))
	if not sim.templates.has(sp_name):
		return
	var sp: Dictionary = sim.templates[sp_name].spawner
	myconid_spawners.append({
		"template": sp_name,
		"entity": str(sp.entity),
		"path": int(boss.path),
		"node": int(boss.node),
		"remaining": count,
		"max_cycle": 1.0 / float(maxi(1, count)),
		"offset_range": sp.get("random_node_offset_range", [-2, 9]),
		"next_at": sim.tick,
		"owner_id": owner_id,
		"sound": str(sp.get("spawn_sound", "")),
	})

func step_spawners(sim) -> void:
	# 1. L15 s15_rotten_spawner
	for sp: Dictionary in rotten_spawners.duplicate():
		if sp.interrupted:
			rotten_spawners.erase(sp)
			continue
		if sim.wave != int(sp.last_wave):
			var timers: Array = sp.spawn_timers
			var idx: int = sim.wave - 1
			if idx >= 0 and idx < timers.size() and timers[idx] is Array:
				sp.cooldown = float(timers[idx][0])
				sp.max_count = int(timers[idx][1])
			sp.last_wave = sim.wave
			sp.ts = sim.tick
		if int(sp.max_count) <= 0:
			continue
		if float(sim.tick - int(sp.ts)) / 30.0 > float(sp.cooldown):
			sp.ts = sim.tick
			for _i in range(int(sp.max_count)):
				_spawn_rotten_tree(sim, sp)
	# 2. L22 myconid_spawner
	for sp: Dictionary in myconid_spawners.duplicate():
		if int(sp.remaining) <= 0:
			myconid_spawners.erase(sp)
			continue
		if sim.tick < int(sp.next_at):
			continue
		sp.remaining = int(sp.remaining) - 1
		var off_min: int = int(sp.offset_range[0])
		var off_max: int = int(sp.offset_range[1])
		var route_len: int = sim.data.paths.paths[int(sp.path)][0].size()
		var ni: int = clampi(int(sp.node) + sim.rng.randi_range(off_min, off_max), 1, route_len - 2)
		var sub: int = sim.rng.randi_range(0, 2)
		var e: Dictionary = sim._spawn_enemy(str(sp.entity), sub, int(sp.path), "myconid_spawner")
		e.node = ni
		e.progress = float(ni)
		e.pos = sim.vec(sim.data.paths.paths[int(sp.path)][sub][ni])
		sim._state(e, "raise", true)
		e.playback_loop = false
		e.raise_until = sim.tick + Anim.duration(sim.animations, Anim.key(sim.templates[e.template].render.sprites[0], "raise"))
		if not str(sp.sound).is_empty():
			sim.event.emit("sound", {"id": str(sp.sound)})
		sp.next_at = sim.tick + maxi(1, sim.frames(sim.rng.randf_range(0.0, float(sp.max_cycle))))

static func _spawn_rotten_tree(sim, sp: Dictionary) -> void:
	var paths: Array = sim.data.paths.paths
	if paths.is_empty():
		return
	var margin_start: int = int(sp.spawn_margin[0])
	var margin_end: int = int(sp.spawn_margin[1])
	var chosen_pi: int = -1
	var chosen_spi: int = 0
	var chosen_ni: int = 0
	for _attempt in range(20):
		var pi: int = sim.rng.randi_range(0, paths.size() - 1)
		var route: Array = paths[pi][0]
		var lo: int = mini(margin_start, route.size() - 2)
		var hi: int = maxi(lo, route.size() - 1 - margin_end)
		if hi <= lo:
			continue
		var ni: int = sim.rng.randi_range(lo, hi)
		var spi: int = sim.rng.randi_range(0, paths[pi].size() - 1)
		var pt: Vector2 = sim.vec(paths[pi][spi][ni])
		if (sim._terrain_flags(pt) & TERRAIN_LAND) != 0 and (sim._terrain_flags(pt) & 256) == 0:
			chosen_pi = pi; chosen_spi = spi; chosen_ni = ni
			break
	if chosen_pi < 0:
		chosen_pi = sim.rng.randi_range(0, mini(2, paths.size() - 1))
		chosen_spi = sim.rng.randi_range(0, paths[chosen_pi].size() - 1)
		var route: Array = paths[chosen_pi][0]
		chosen_ni = clampi(sim.rng.randi_range(30, maxi(30, route.size() - 60)), 1, route.size() - 2)
	var e: Dictionary = sim._spawn_enemy(str(sp.entity), chosen_spi, chosen_pi, "s15_rotten_spawner")
	e.node = chosen_ni
	e.progress = float(chosen_ni)
	e.pos = sim.vec(paths[chosen_pi][chosen_spi][chosen_ni])
	e.gold_override = 0
	sim._state(e, "raise", true)
	e.playback_loop = false
	e.raise_until = sim.tick + Anim.duration(sim.animations, Anim.key(sim.templates[e.template].render.sprites[0], "raise"))

static func step_demon_portal(sim, decal: Dictionary) -> void:
	var out_nodes: Array = decal.get("out_nodes", [])
	var active_now := false
	for idx in [sim.wave - 1, sim.wave]:
		if idx < 0 or idx >= sim.data.waves.groups.size():
			continue
		if idx == sim.wave and sim.next_wave_tick < 0 and sim.wave > 0:
			continue
		for w: Dictionary in sim.data.waves.groups[idx].waves:
			var pi: int = int(w.get("path_index", 0)) - 1
			if pi >= 0 and pi < out_nodes.size() and out_nodes[pi] != null:
				active_now = true
				break
		if active_now:
			break
	if active_now != bool(decal.get("portal_active", false)):
		decal.portal_active = active_now
		decal.tween_at = sim.tick
	var elapsed: float = float(sim.tick - int(decal.get("tween_at", -1000))) / 30.0
	var frac: float = clampf(elapsed / 1.3333333, 0.0, 1.0)
	decal.alpha = frac if bool(decal.get("portal_active", false)) else (1.0 - frac)
	decal.hidden = decal.alpha <= 0.001

func pending_myconid_spawns(sim) -> bool:
	if not myconid_spawners.is_empty():
		return true
	if myconid_death_wait_until >= 0 and sim.tick < myconid_death_wait_until:
		return true
	return false
