extends RefCounted
## Shared graveyard_controller (L10) and swamp_controller (L15/L22) runtime.
## Mirrors kr1/game_scripts.lua:scripts.graveyard_controller.update without level IDs.
const Anim = preload("res://scripts/battle/dove_animation.gd")
const F_FRIEND := 1024

var controllers: Array = []
var empty_at: int = -1

func reset(sim) -> void:
	controllers.clear()
	empty_at = -1
	for e: Dictionary in sim.data.layout.entities_list:
		var t: Dictionary = sim.templates.get(e.template, {})
		if t.has("graveyard"):
			controllers.append({"spec": t.graveyard.duplicate(true), "next": 0, "queue": []})

func eligible(sim, e: Dictionary, g: Dictionary) -> bool:
	if e.hp > 0 or e.get("_in_graveyard", false) or sim.tick - int(e.dead_at) < sim.frames(float(g.dead_time)):
		return false
	var vis: Dictionary = e.get("vis", sim.templates[e.template].vis)
	var has_flag: bool = (int(vis.flags) & int(g.vis_has)) != 0
	var not_banned_flag: bool = (int(vis.flags) & int(g.vis_bans)) == 0
	var not_banned_vis: bool = (int(vis.bans) & int(g.vis_flags)) == 0
	return has_flag and not_banned_flag and not_banned_vis and not e.get("hp_before_timeout", false) and e.template not in g.get("excluded_templates", [])

func step(sim) -> void:
	for item: Dictionary in controllers:
		if sim.tick < int(item.next):
			continue
		var g: Dictionary = item.spec
		if item.queue.is_empty():
			var pool: Array = sim.soldiers if (int(g.vis_has) & F_FRIEND) != 0 else sim.enemies
			item.queue = pool.filter(func(e): return eligible(sim, e, g))
		if item.queue.is_empty():
			item.next = sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(g.check_interval))
			continue
		var corpse: Dictionary = item.queue.pop_front()
		corpse._in_graveyard = true
		for spawn: Array in g.spawns_by_health:
			if float(corpse.max_hp) > float(spawn[1]):
				continue
			var positions: Array = g.get("spawn_pos", [])
			if positions.is_empty():
				break
			var point: Vector2 = sim.vec(positions[sim.rng.randi_range(0, positions.size() - 1)])
			var best: float = INF
			var path: int = -1
			var node: int = 0
			for pi: int in sim.data.paths.paths.size():
				if g.has("pi") and pi != int(g.pi) - 1:
					continue
				for ni: int in sim.data.paths.paths[pi][0].size():
					var d: float = point.distance_squared_to(sim.vec(sim.data.paths.paths[pi][0][ni]))
					if d < best:
						best = d; path = pi; node = ni
			if path < 0:
				continue
			var e: Dictionary = sim._spawn_enemy(str(spawn[0]), sim.rng.randi_range(0, 2), path, "graveyard")
			e.pos = point
			e.node = node
			e.progress = float(node)
			e.forced_waypoint = sim.vec(sim.data.paths.paths[path][e.subpath][node])
			sim._state(e, "raise", true)
			e.playback_loop = false
			e.raise_until = sim.tick + Anim.duration(sim.animations, Anim.key(sim.templates[e.template].render.sprites[0], "raise"))
			e.skeleton_aura_born = sim.tick
			if not g.get("keep_gold", false):
				e.gold_override = 0
			break
		item.next = sim.tick + sim.source_unconditional_wait_ticks(sim.tick, float(g.spawn_interval))

func can_finish(sim, base_ready: bool) -> bool:
	if controllers.is_empty():
		return base_ready
	if not base_ready:
		empty_at = -1
		return false
	if empty_at < 0:
		empty_at = sim.tick
		return false
	var wait_ticks: float = 0.0
	for item: Dictionary in controllers:
		wait_ticks = maxf(wait_ticks, (float(item.spec.dead_time) + float(item.spec.check_interval)) * 30.0) + 2.0
	return sim.tick - empty_at > wait_ticks
