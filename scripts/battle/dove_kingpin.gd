extends RefCounted
## Kingpin (eb_kingpin) boss coroutine and attached kingpin_damage_aura.
## Mirrors kr1/boss_scripts.lua:scripts.eb_kingpin.update and aura_apply_damage.update.
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")

static func initialize(sim, enemy: Dictionary) -> void:
	var t: Dictionary = sim.templates[enemy.template]
	enemy.source_corpse = true
	enemy.boss = {"death_handled": false}
	if not sim.animations.has("eb_kingpin_walkingUp"):
		enemy.walk_angles = ["walkingRightLeft", "walkingRightLeft", "walkingDown"]
	enemy.kingpin = {
		"stop_ts": sim.tick,
		"aura_at": sim.tick,
		"phase": "walk",
		"stop_start": 0,
		"wait_at": 0,
		"anim1_end": 0,
		"anim2_end": 0,
		"stop_end": 0,
		"attack_idx": 0,
		"applied": false,
	}
	if t.get("sound_events", {}).has("insert"):
		sim.event.emit("sound", {"id": t.sound_events.insert})

static func _step_damage_aura(sim, enemy: Dictionary, t: Dictionary) -> void:
	if not t.has("auras") or t.auras.list.is_empty(): return
	var aura_name: String = str(t.auras.list[0].get("name", ""))
	if aura_name.is_empty() or not sim.templates.has(aura_name): return
	var a: Dictionary = sim.templates[aura_name].aura
	var kp: Dictionary = enemy.kingpin
	var cycle_ticks: int = maxi(1, sim.frames(float(a.cycle_time)))
	if sim.tick - int(kp.aura_at) < cycle_ticks: return
	kp.aura_at = sim.tick
	var factor: float = sim.attack_factor(enemy)
	for s: Dictionary in sim.soldiers:
		if s.hp <= 0: continue
		if not sim.modifiers.flags_match(sim, s, a): continue
		if sim.distance(enemy.pos, s.pos) > float(a.radius): continue
		var amt: float = float(sim.rng.randi_range(int(a.damage_min), int(a.damage_max))) * factor
		sim.damage(s, amt, int(a.damage_type), enemy.id)

static func _apply_stop_attack(sim, enemy: Dictionary, t: Dictionary, idx: int) -> void:
	var a: Dictionary = t.timed_attacks.list[idx]
	if idx == 0:
		if enemy.hp < enemy.max_hp:
			sim.modifiers.apply(sim, a.mod, enemy, 1, str(enemy.id))
	else:
		for other: Dictionary in sim.enemies:
			if other.id == enemy.id or other.hp <= 0 or other.hp >= other.max_hp: continue
			if not sim.modifiers.flags_match(sim, other, a): continue
			if sim.distance(enemy.pos, other.pos) <= float(a.max_range):
				sim.modifiers.apply(sim, a.mod, other, 1, str(enemy.id))

static func step(sim, enemy: Dictionary, t: Dictionary) -> bool:
	var kp: Dictionary = enemy.kingpin
	if enemy.hp <= 0:
		if not enemy.boss.death_handled:
			var death_len: int = Anim.duration(sim.animations, Anim.key(t.render.sprites[0], "death"))
			if not kp.get("death_started", false):
				kp.death_started = true
				enemy.state = "death"
				enemy.state_at = sim.tick
				enemy.playback_loop = false
				if t.get("sound_events", {}).has("death"):
					sim.event.emit("sound", {"id": t.sound_events.death})
			if sim.tick - int(enemy.state_at) >= death_len:
				enemy.boss.death_handled = true
				sim.event.emit("boss_killed", {"id": enemy.id, "template": enemy.template})
		return true
	_step_damage_aura(sim, enemy, t)
	if int(enemy.get("stun_count", 0)) > 0:
		kp.phase = "walk"
		enemy.last_dir = Vector2.ZERO
		sim._state(enemy, "idle")
		return true
	if kp.phase == "walk":
		if float(sim.tick - int(kp.stop_ts)) / 30.0 > float(t.stop_cooldown):
			var idx: int = sim.rng.randi_range(0, t.timed_attacks.list.size() - 1)
			var a: Dictionary = t.timed_attacks.list[idx]
			var anim_len: int = Anim.duration(sim.animations, Anim.key(t.render.sprites[0], a.animation))
			kp.phase = "wait"
			kp.attack_idx = idx
			kp.stop_start = sim.tick
			kp.wait_at = sim.tick + sim.source_wait_ticks(sim.tick, float(t.stop_wait))
			kp.anim1_end = sim.tick + anim_len
			kp.anim2_end = 0
			kp.stop_end = sim.tick + sim.frames(float(t.stop_time))
			kp.applied = false
			enemy.last_dir = Vector2.ZERO
			sim._state(enemy, a.animation, true)
			return true
		return false
	enemy.last_dir = Vector2.ZERO
	var a: Dictionary = t.timed_attacks.list[int(kp.attack_idx)]
	if kp.phase == "wait":
		if not kp.applied and sim.tick >= int(kp.wait_at):
			kp.applied = true
			_apply_stop_attack(sim, enemy, t, int(kp.attack_idx))
		if sim.tick >= int(kp.anim1_end):
			var anim_len: int = Anim.duration(sim.animations, Anim.key(t.render.sprites[0], a.animation))
			kp.phase = "repeat"
			kp.anim2_end = sim.tick + anim_len
			sim._state(enemy, a.animation, true)
		return true
	if kp.phase == "repeat":
		if sim.tick >= int(kp.anim2_end):
			if sim.tick < int(kp.stop_end):
				kp.phase = "hold"
			else:
				kp.phase = "walk"
				kp.stop_ts = sim.tick
				return false
		return true
	if kp.phase == "hold":
		if sim.tick >= int(kp.stop_end):
			kp.phase = "walk"
			kp.stop_ts = sim.tick
			return false
		return true
	return false
