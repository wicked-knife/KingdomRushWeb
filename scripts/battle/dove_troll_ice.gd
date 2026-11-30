extends RefCounted
## Glacial Heights & Ha'Kraj Plateau (L18-19) behaviors:
## - enemy_troll_skater (TERRAIN_ICE skating, F_BLOCK ban, mod_troll_skater speed boost)
## - eb_ulgukhai (shielded/invulnerable while walking unblocked, vulnerable when engaged)
## - decal_scrat (10-click ice-break easter egg) & decal_click_play (decal_frozen_mushroom)
const Anim = preload("res://scripts/battle/dove_animation.gd")
const TERRAIN_ICE := 2048

static func init_skater(sim, enemy: Dictionary) -> void:
	var t: Dictionary = sim.templates[enemy.template]
	enemy.source_corpse = true
	enemy.vis = t.vis.duplicate(true)
	enemy.skater = {"on_ice": false}

static func step_skater(sim, enemy: Dictionary, t: Dictionary) -> bool:
	var on_ice: bool = int(enemy.get("silence_count", 0)) == 0 and (sim._terrain_flags(enemy.pos) & TERRAIN_ICE) != 0
	if on_ice != bool(enemy.skater.on_ice):
		var bans_extra: int = int(t.skate.vis_bans_extra)
		if on_ice:
			enemy.skater.on_ice = true
			enemy.vis.bans = int(enemy.vis.bans) | bans_extra
			sim._unblock(enemy)
			enemy.walk_angles = t.skate.walk_angles
			sim.modifiers.apply(sim, str(t.skate.mod), enemy, 1, str(enemy.id))
		else:
			enemy.skater.on_ice = false
			enemy.vis.bans = int(enemy.vis.bans) & ~bans_extra
			enemy.erase("walk_angles")
			var mod_name: String = str(t.skate.mod)
			for m: Dictionary in sim.modifiers.active.duplicate():
				if m.target == enemy.id and m.template == mod_name:
					sim.modifiers._release(sim, m)
					sim.modifiers.active.erase(m)
	return false

static func init_ulgukhai(sim, enemy: Dictionary) -> void:
	var t: Dictionary = sim.templates[enemy.template]
	enemy.source_corpse = true
	enemy.boss = {"death_handled": false}
	enemy.mixed_melee_job = {}
	enemy.vis = t.vis.duplicate(true)
	var extra_bans: int = int(t.get("shielded_extra_vis_bans", 0))
	enemy.vis.bans = int(enemy.vis.bans) | extra_bans
	enemy.ignore_damage = true
	enemy.ulgukhai = {"shielded": true, "death_started": false}
	if t.get("sound_events", {}).has("insert"):
		sim.event.emit("sound", {"id": t.sound_events.insert})

static func step_ulgukhai(sim, enemy: Dictionary, t: Dictionary) -> bool:
	if enemy.hp <= 0:
		if not enemy.boss.death_handled:
			var death_len: int = Anim.duration(sim.animations, Anim.key(t.render.sprites[0], "death"))
			if not enemy.ulgukhai.get("death_started", false):
				enemy.ulgukhai.death_started = true
				enemy.state = "death"
				enemy.state_at = sim.tick
				enemy.playback_loop = false
				if t.get("sound_events", {}).has("death"):
					sim.event.emit("sound", {"id": t.sound_events.death})
			if sim.tick - int(enemy.state_at) >= death_len:
				enemy.boss.death_handled = true
				sim.event.emit("boss_killed", {"id": enemy.id, "template": enemy.template})
		return true
	if int(enemy.get("stun_count", 0)) > 0:
		enemy.mixed_melee_job = {}
		enemy.last_dir = Vector2.ZERO
		sim._state(enemy, "idle")
		return true
	var blocker_alive := false
	if int(enemy.blocker) != 0:
		var s: Dictionary = sim.unit_by_id(int(enemy.blocker))
		blocker_alive = not s.is_empty() and s.hp > 0 and int(s.target) == int(enemy.id)
	var engaged: bool = blocker_alive or not enemy.mixed_melee_job.is_empty()
	var extra_bans: int = int(t.get("shielded_extra_vis_bans", 0))
	if engaged and bool(enemy.ulgukhai.shielded):
		enemy.ulgukhai.shielded = false
		enemy.ignore_damage = false
		enemy.vis.bans = int(enemy.vis.bans) & ~extra_bans
	elif not engaged and not bool(enemy.ulgukhai.shielded):
		enemy.ulgukhai.shielded = true
		enemy.ignore_damage = true
		enemy.vis.bans = int(enemy.vis.bans) | extra_bans
	return sim.Behaviors.EnemyMelee.step(sim, enemy, t)

static func click_scrat(sim, decal: Dictionary) -> bool:
	if decal.get("phase", "idle") != "idle":
		return false
	var t: Dictionary = sim.templates[decal.template]
	var touch_fx: String = str(t.get("touch_fx", ""))
	if not touch_fx.is_empty() and sim.templates.has(touch_fx):
		sim.add_effect(touch_fx, decal.pos)
		var snd: String = str(sim.templates[touch_fx].get("sound_events", {}).get("insert", ""))
		if not snd.is_empty():
			sim.event.emit("sound", {"id": snd})
	decal.clicks = int(decal.clicks) + 1
	if int(decal.clicks) >= 10:
		decal.phase = "play"
		decal.state = "play"
		decal.state_at = sim.tick
		decal.layers = {
			1: {"state": "play", "at": sim.tick, "loop": false, "visible": true},
			2: {"state": "idle", "at": 0, "loop": false, "visible": true},
		}
	return true

static func step_scrat(sim, decal: Dictionary) -> void:
	if decal.get("phase", "idle") != "play":
		return
	var sprite0: Dictionary = sim.templates[decal.template].render.sprites[0]
	var dur: int = Anim.duration(sim.animations, Anim.key(sprite0, "play"))
	if sim.tick - int(decal.state_at) >= dur:
		decal.phase = "end"
		decal.state = "end"
		decal.state_at = sim.tick
		decal.layers = {
			1: {"state": "play", "at": int(decal.state_at), "loop": false, "visible": false},
			2: {"state": "end", "at": sim.tick, "loop": false, "visible": true},
		}

static func click_play_decal(sim, decal: Dictionary) -> bool:
	var cp: Dictionary = sim.templates[decal.template].get("click_play", {})
	if bool(cp.get("play_once", false)) and bool(decal.get("played", false)):
		return false
	decal.played = true
	decal.state = "clicked"
	decal.state_at = sim.tick
	decal.playback_loop = false
	var snd: String = str(cp.get("clicked_sound", ""))
	if not snd.is_empty():
		sim.event.emit("sound", {"id": snd})
	return true
