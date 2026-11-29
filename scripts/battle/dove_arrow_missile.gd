extends RefCounted
## Frozen all/scripts.lua arrow_missile: ballistic flight, then seek after a miss,
## target death, or multi-target bounce (target_num > 1 for Alleria's missileshot).
const Targets = preload("res://scripts/battle/dove_targeting.gd")

static func step(sim, p: Dictionary, b: Dictionary) -> bool:
	if sim.tick <= int(p.last_step): return false
	p.last_step = sim.tick
	var target: Dictionary = sim.unit_by_id(p.target)
	var elapsed: int = sim.tick - p.at
	if not p.seeking:
		p.pos.x += p.velocity.x * sim.STEP
		p.pos.y += (p.velocity.y + float(b.g) * 0.5 * sim.STEP) * sim.STEP
		p.rotation = p.velocity.angle()
		p.velocity.y += float(b.g) * sim.STEP
		if elapsed < int(p.duration) and not target.is_empty() and target.hp > 0:
			trail(sim, p, b)
			return false
		p.seeking = true
		p.hit_distance = float(b.hit_distance)
		if not target.is_empty() and target.hp > 0 and p.pos.distance_to(target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)) < float(p.hit_distance):
			return true
		if int(p.get("target_num", 1)) > 1:
			p.target_num = int(p.target_num) - 1
	if target.is_empty() or target.hp <= 0 or not sim.modifiers.flags_match(sim, target, b):
		var ref_pos: Vector2 = target.pos if not target.is_empty() else p.pos
		target = sim._target(ref_pos, float(b.get("retarget_range", 300)), false, b)
		if target.is_empty(): return true
		p.target = target.id
		if p.has("hitted_targets"): p.hitted_targets[target.id] = true
	p.to = target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)
	var speed: float = p.velocity.length()
	if p.pos.distance_to(p.to) <= speed * sim.STEP:
		p.hit_distance = maxf(speed * sim.STEP, float(b.hit_distance) * 1.2)
		return true
	var angle: float = p.velocity.angle_to(p.to - p.pos)
	if absf(angle) > float(b.get("max_seek_angle", PI / 6)):
		var turn: float = float(b.get("turn_speed", 5 * PI / 3)) * sim.STEP
		if p.velocity.angle() > PI / 3 and p.velocity.angle() < 2 * PI / 3: turn *= 2
		p.velocity = p.velocity.rotated(turn)
	else:
		speed = clampf(speed + 30 * ceilf(speed / 30 * float(b.get("acceleration_factor", 0.12))), float(b.get("min_speed", 300)), float(b.get("max_speed", 500)))
		p.velocity = p.pos.direction_to(p.to) * speed
	p.pos += p.velocity * sim.STEP
	p.rotation = p.velocity.angle()
	trail(sim, p, b)
	return false

static func retarget_next(sim, p: Dictionary, b: Dictionary) -> bool:
	var hitted: Dictionary = p.get("hitted_targets", {})
	var retarget_range: float = float(b.get("retarget_range", 300))
	var max_seek: float = float(b.get("max_seek_angle", PI / 6))
	var candidates: Array = []
	for e: Dictionary in sim.enemies:
		if e.hp <= 0 or hitted.has(e.id) or not Targets.matches(sim, e, b): continue
		if sim.distance(p.pos, e.pos) <= retarget_range: candidates.append(e)
	candidates.sort_custom(func(a, c):
		var na: int = sim.data.paths.paths[a.path][a.subpath].size() - int(a.node)
		var nc: int = sim.data.paths.paths[c.path][c.subpath].size() - int(c.node)
		return na < nc)
	p.target_num = int(p.get("target_num", 1)) - 1
	var chosen := {}
	if not candidates.is_empty():
		for i in range(candidates.size()):
			var candidate: Dictionary = candidates[i]
			var d_angle: float = p.velocity.angle_to(candidate.pos - p.pos)
			if absf(d_angle) < max_seek or i == candidates.size() - 1:
				chosen = candidate
				break
	else:
		chosen = sim.unit_by_id(int(p.target))
		if chosen.is_empty() or chosen.hp <= 0 or not Targets.matches(sim, chosen, b):
			return false
	if chosen.is_empty(): return false
	p.target = chosen.id
	hitted[chosen.id] = true
	p.hitted_targets = hitted
	p.seeking = true
	p.to = chosen.pos + sim.vec(sim.unit_template(chosen).unit.hit_offset)
	p.last_step = sim.tick
	return true

static func retarget_miss(sim, p: Dictionary, b: Dictionary) -> bool:
	p.target_num = int(p.get("target_num", 1)) - 1
	var target: Dictionary = sim.unit_by_id(int(p.target))
	if target.is_empty() or target.hp <= 0: return false
	p.seeking = true
	p.to = target.pos + sim.vec(sim.unit_template(target).unit.hit_offset)
	p.last_step = sim.tick
	return true

static func trail(sim, p: Dictionary, b: Dictionary) -> void:
	var radius: float = b.get("hide_radius", 0)
	p.hidden = radius > 0 and int(p.get("target_num", 1)) <= 1 and (p.pos.distance_to(p.from) < radius or p.pos.distance_to(p.to) < radius)
	var name: String = b.get("particles_name", "")
	if p.hidden or not sim.templates.has(name): return
	var ps: Dictionary = sim.templates[name].particle_system
	sim.effects.append({"template": name, "pos": p.pos, "at": sim.tick, "duration": sim.frames(ps.particle_lifetime[0]), "rotation": p.rotation})
