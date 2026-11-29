extends SceneTree
## Dual-hero gameplay & Hero Alleria Swiftwind headless verification against Dove 2.1.0.6 oracle.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Setup = preload("res://scripts/services/battle_setup.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Heroes = preload("res://scripts/battle/dove_heroes.gd")
const Alleria = preload("res://scripts/battle/dove_hero_alleria.gd")
const UnitInfo = preload("res://scripts/battle/dove_unit_info.gd")

var failures: Array[String] = []
var checks := 0
var scenarios := 0
var comparisons := {}
var def_cache := {}

func _init() -> void: call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func difference(a: Variant, b: Variant, path: String = "") -> String:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size(): return path + " keys"
		for key in a:
			if not b.has(key): return path + " missing " + str(key)
			var found := difference(a[key], b[key], path + "/" + str(key))
			if found != "": return found
	elif a is Array and b is Array:
		if a.size() != b.size(): return path + " count " + str(a.size()) + " != " + str(b.size())
		for i in a.size():
			var found := difference(a[i], b[i], path + "/" + str(i))
			if found != "": return found
	elif (a is float or a is int) and (b is float or b is int):
		if absf(float(a) - float(b)) > 0.0001: return path + ": " + str(a) + " != " + str(b)
	elif a != b:
		return path + ": " + str(a) + " != " + str(b)
	return ""

func compare(name: String, expected: Variant, actual: Variant) -> void:
	var found := difference(expected, actual, name)
	comparisons[name] = {"expected": expected, "actual": actual, "first_difference": found}
	check(found == "", found)
	scenarios += 1

func load_base(id: int, mode: int = 1, difficulty: int = 2) -> Dictionary:
	var key := "%d_%d_%d" % [id, mode, difficulty]
	if not def_cache.has(key):
		def_cache[key] = Levels.load_definition(id, mode, difficulty)
	return def_cache[key].duplicate(true)

func arena(id: int = 6, mode: int = 1, selected: Array = ["hero_alleria"], upgrades: Dictionary = {}, difficulty: int = 2):
	var definition := Setup.create(load_base(id, mode, difficulty), {"heroes": {"selected": selected}, "upgrades": upgrades})
	check(not definition.is_empty(), "setup load level %d %s: %s" % [id, str(selected), Setup.last_error])
	var sim = Sim.new(definition, 42)
	while not sim.notices.is_empty(): sim.command("confirm")
	return sim

func hero_of(sim, template_name: String = "hero_alleria") -> Dictionary:
	for s: Dictionary in sim.soldiers:
		if s.has("hero") and s.template == template_name: return s
	return {}

func set_level(sim, h: Dictionary, level: int) -> void:
	for l in range(1, level + 1):
		h.hero.level = l
		Heroes.level_up(sim, h)
	h.hero_phase = "active"
	h.health_bar_hidden = false

func verify_alleria_stats(ref: Dictionary) -> void:
	var sim = arena(6, 1, ["hero_alleria"])
	var h: Dictionary = hero_of(sim)
	var result: Array = []
	for l in range(1, 11):
		set_level(sim, h, l)
		var t: Dictionary = sim.templates.hero_alleria
		var ab: Dictionary = sim.templates.arrow_hero_alleria.bullet
		var mb: Dictionary = sim.templates.arrow_multishot_hero_alleria
		var ms: Dictionary = sim.templates.arrow_hero_alleria_missile.bullet
		var cow: Dictionary = h.hero.skills.callofwild
		var cat_n := 0.0; var cat_e := 0.0; var cat_min := 0; var cat_max := 0
		if int(cow.level) > 0:
			var pet := Alleria.spawn_wildcat(sim, h, h.pos)
			cat_n = pet.max_hp
			cat_min = int(pet.combat_template.melee.attacks[0].damage_min)
			cat_max = int(pet.combat_template.melee.attacks[0].damage_max)
			sim.soldiers.erase(pet)
			h.wildcat_id = 0
			var sim_e = arena(6, 1, ["hero_alleria"], {}, 1)
			var he: Dictionary = hero_of(sim_e)
			set_level(sim_e, he, l)
			var pet_e := Alleria.spawn_wildcat(sim_e, he, he.pos)
			cat_e = pet_e.max_hp
		result.append({
			"level": l, "hp": h.hp, "armor": h.armor,
			"regen": ceilf(h.max_hp * float(sim.data.hero_rules.soldier_regen_factor)),
			"melee_min": t.melee.attacks[0].damage_min, "melee_max": t.melee.attacks[0].damage_max,
			"ranged_min": ab.damage_min, "ranged_max": ab.damage_max,
			"multishot": h.hero.skills.multishot.level,
			"multishot_cd": t.ranged.attacks[1].cooldown,
			"extra_arrows": mb.extra_arrows,
			"missileshot": h.hero.skills.missileshot.level,
			"target_num": ms.target_num,
			"callofwild": cow.level,
			"wildcat_hp_normal": cat_n, "wildcat_hp_easy": cat_e,
			"wildcat_min": cat_min, "wildcat_max": cat_max
		})
	compare("alleria_levels", ref.levels, result)
	var anims := {}
	for k: String in ref.animation_lengths:
		if k in ["hero_alleria_shootSpecial", "hero_alleria_walk"]: continue
		check(sim.animations.has(k), "animation exists: " + k)
		if sim.animations.has(k): anims[k] = sim.animations[k].frames.size()
	var expected_anims := {}
	for k: String in ref.animation_lengths:
		if k in ["hero_alleria_shootSpecial", "hero_alleria_walk"]: continue
		expected_anims[k] = ref.animation_lengths[k]
	compare("alleria_animations", expected_anims, anims)
	compare("alleria_melee_order", ref.melee_order.map(func(i): return int(i) - 1), h.attack_order)
	compare("alleria_ranged_order", ref.ranged_order.map(func(i): return int(i) - 1), h.ranged_order)
	# Wildcat info snapshot at level 10
	set_level(sim, h, 10)
	var pet10 := Alleria.spawn_wildcat(sim, h, h.pos)
	var info := UnitInfo.snapshot(pet10, sim.templates, sim.data.ui.strings)
	compare("wildcat_info", ref.wildcat_info, {"hp": info.hp, "hp_max": info.hp_max, "damage_min": info.damage_min, "damage_max": info.damage_max, "respawn": info.respawn})

func verify_ranged_attacks(ref: Dictionary) -> void:
	for row: Dictionary in ref.ranged_attacks:
		var sim = arena(6, 1, ["hero_alleria"])
		var h: Dictionary = hero_of(sim)
		set_level(sim, h, 10)
		h.pos = Vector2(200, 200); h.dest = h.pos; h.rally_center = h.pos
		var e: Dictionary = sim._spawn_enemy("enemy_goblin", 0)
		e.pos = Vector2(320, 200); e.hp = 1000; e.max_hp = 1000
		var idx := int(row.index)
		var a: Dictionary = sim.templates.hero_alleria.ranged.attacks[idx]
		sim.tick = int(row.start)
		h.hero_phase = "ranged"
		h.pending = {"index": idx, "target": e.id, "to": e.pos, "started": sim.tick, "at": sim.tick + sim.source_wait_ticks(sim.tick, float(a.shoot_time)), "resolved": false}
		h.busy_until = sim.tick + Heroes.animation_ticks(sim, h, a.animation)
		sim._state(h, a.animation, true)
		var shoot_tick := -1
		while h.hero_phase == "ranged":
			var before: int = sim.projectiles.size()
			Alleria.step_ranged(sim, h, sim.templates.hero_alleria)
			if sim.projectiles.size() > before and shoot_tick < 0: shoot_tick = sim.tick
			if h.hero_phase != "ranged": break
			sim.tick += 1
		compare("ranged_%d_%d" % [idx, int(row.start)], row, {"index": idx, "start": int(row.start), "shoot": shoot_tick, "stop": sim.tick, "xp_queued": h.hero.xp_queued})
	# Interrupt before shoot_time produces no arrow, no XP, no cooldown commit
	var sim_i = arena(6, 1, ["hero_alleria"])
	var hi: Dictionary = hero_of(sim_i); set_level(sim_i, hi, 10)
	hi.pos = Vector2(200, 200); hi.dest = hi.pos; hi.rally_center = hi.pos
	hi.hero_phase = "ranged"; hi.pending = {"index": 1, "target": 0, "to": Vector2(320, 200), "started": 100, "at": 112, "resolved": false}; hi.busy_until = 126
	sim_i.tick = 105; hi.hero_move_pending = true; sim_i.heroes.step(sim_i, hi)
	check(sim_i.projectiles.is_empty() and float(hi.hero.xp_queued) == 0.0 and int(hi.ranged_ts[1]) == 0, "move before shoot_time cancels ranged attack without XP or cooldown")
	# Normal arrow hit awards applied_damage * 2.9 XP
	var sim_xp = arena(6, 1, ["hero_alleria"])
	var hx: Dictionary = hero_of(sim_xp); set_level(sim_xp, hx, 1)
	var ex: Dictionary = sim_xp._spawn_enemy("enemy_goblin", 0)
	ex.pos = Vector2(320, 200); ex.hp = 500; ex.max_hp = 500; ex.armor = 0
	var b := Alleria._spawn_ranged_bullet(sim_xp, hx, sim_xp.templates.hero_alleria.ranged.attacks[0], ex.id, Vector2(200, 212), ex.pos + Vector2(0, 12), 0.5)
	for _t in range(20):
		sim_xp.tick += 1
		for p: Dictionary in sim_xp.projectiles.duplicate(): sim_xp._bullet_step(p)
		sim_xp.projectiles = sim_xp.projectiles.filter(func(p): return not p.done)
		if sim_xp.projectiles.is_empty(): break
	var dealt: float = 500.0 - float(ex.hp)
	check(dealt > 0 and is_equal_approx(float(hx.hero.xp_queued), dealt * 2.9), "arrow_hero_alleria awards applied_damage * 2.9 XP")
	scenarios += 2

func verify_multishot(ref: Dictionary) -> void:
	for row: Dictionary in ref.multishot:
		var sim = arena(6, 1, ["hero_alleria"])
		var h: Dictionary = hero_of(sim)
		var lv := 10 if str(row.name).begins_with("rank5") else 2
		set_level(sim, h, lv)
		var main_target := {}
		if row.name == "rank1_3targets":
			for spec in [[320, 200, 500, 90], [340, 200, 500, 80], [360, 200, 500, 70]]:
				var e: Dictionary = sim._spawn_enemy("enemy_goblin", 0)
				e.pos = Vector2(spec[0], spec[1]); e.hp = spec[2]; e.max_hp = spec[2]; e.node = spec[3]
				if main_target.is_empty(): main_target = e
		elif row.name == "rank5_2targets_overflow":
			for spec in [[320, 200, 100, 90], [340, 200, 500, 80]]:
				var e: Dictionary = sim._spawn_enemy("enemy_goblin", 0)
				e.pos = Vector2(spec[0], spec[1]); e.hp = spec[2]; e.max_hp = spec[2]; e.node = spec[3]
				if main_target.is_empty(): main_target = e
		else:
			main_target = sim._spawn_enemy("enemy_goblin", 0)
			main_target.pos = Vector2(600, 600); main_target.hp = 500; main_target.max_hp = 500
		var a: Dictionary = sim.templates.hero_alleria.ranged.attacks[1]
		Alleria._spawn_multishot(sim, h, a, main_target, Vector2(200, 212), Vector2(320, 212))
		check(sim.projectiles.size() == 1 + row.clones.size(), "multishot arrow count for " + row.name)
		var main_p: Dictionary = sim.projectiles[0]
		check(int(main_p.duration) == sim.frames(float(row.main_flight)), "multishot main flight duration for " + row.name)
		var overflow_clones := 0
		for i in range(1, sim.projectiles.size()):
			var cl: Dictionary = sim.projectiles[i]
			if is_equal_approx(float(cl.damage_max), 30.0): overflow_clones += 1
		var expected_overflow := 0
		for c: Dictionary in row.clones:
			if is_equal_approx(float(c.damage_max), 30.0): expected_overflow += 1
		check(overflow_clones == expected_overflow, "multishot overflow damage_max-20 count for " + row.name)
		# Verify particle trail spawns on step
		sim.tick += 1
		sim._bullet_step(main_p)
		check(sim.effects.any(func(f): return f.template == "ps_arrow_multishot_hero_alleria"), "multishot emits ps_arrow_multishot_hero_alleria trail")
		scenarios += 1

func verify_missileshot(ref: Dictionary) -> void:
	for row: Dictionary in ref.missileshot:
		var sim = arena(6, 1, ["hero_alleria"])
		var h: Dictionary = hero_of(sim)
		var lv := 2 if row.name.begins_with("lv2") else (10 if row.name.begins_with("lv10") else 6)
		set_level(sim, h, lv)
		var ids: Array = []
		var count := 1 if row.name.contains("1target") else 5
		for i in range(count):
			var e: Dictionary = sim._spawn_enemy("enemy_goblin", 0)
			e.pos = Vector2(300 + i * 50, 200); e.hp = 500; e.max_hp = 500; e.node = 100 - i * 10
			ids.append(e.id)
		var a: Dictionary = sim.templates.hero_alleria.ranged.attacks[2]
		Alleria._spawn_ranged_bullet(sim, h, a, ids[0], Vector2(200, 212), Vector2(300, 212), float(sim.templates.arrow_hero_alleria_missile.bullet.flight_time))
		var hit_log: Array = []
		var prev_hp := {}
		for id: int in ids: prev_hp[id] = 500.0
		for _t in range(1, 200):
			sim.tick += 1
			for p: Dictionary in sim.projectiles.duplicate(): sim._bullet_step(p)
			sim.projectiles = sim.projectiles.filter(func(p): return not p.done)
			for id: int in ids:
				var e: Dictionary = sim.unit_by_id(id)
				if float(e.hp) < float(prev_hp[id]):
					var delta: float = float(prev_hp[id]) - float(e.hp)
					# Single target can take multiple bounces on the same tick (60..120 per hit)
					var est_hits := maxi(1, roundi(delta / 90.0)) if count == 1 else 1
					for _k in range(est_hits):
						hit_log.append({"tick": sim.tick, "target_idx": ids.find(id)})
					prev_hp[id] = float(e.hp)
			if sim.projectiles.is_empty(): break
		check(hit_log.size() == row.hits.size(), "missileshot hit count %s: %d vs %d" % [row.name, hit_log.size(), row.hits.size()])
		if count > 1 and hit_log.size() == row.hits.size():
			for i in range(hit_log.size()):
				check(hit_log[i].target_idx == int(row.hits[i].target_id) - 2, "missileshot target order %s[%d]" % [row.name, i])
				check(hit_log[i].tick == int(row.hits[i].tick), "missileshot hit tick %s[%d]: %d vs %d" % [row.name, i, hit_log[i].tick, int(row.hits[i].tick)])
		check(sim.effects.any(func(f): return f.template == "ps_arrow_hero_alleria_missile"), "missileshot emits ps_arrow_hero_alleria_missile trail")
		scenarios += 1

func verify_wildcat(ref: Dictionary) -> void:
	# 1. Exact path_db:get_all_valid_pos match on level 6 & 12
	for row: Dictionary in ref.wildcat_pos:
		var sim = arena(int(row.level_id), 1, ["hero_alleria"])
		var h: Dictionary = hero_of(sim)
		h.rally_center = sim.vec(row.origin); h.dest = h.rally_center
		var pos := Alleria.get_wildcat_pos(sim, h)
		compare("wildcat_pos_%d" % int(row.level_id), row.pos, {"x": pos.x, "y": pos.y})
	# 2. Full Call of the Wild lifecycle: summon cast immunity, spawn anim, follow rally, level-up upgrade, death hide + 12s cooldown
	var sim = arena(6, 1, ["hero_alleria"])
	var h: Dictionary = hero_of(sim)
	set_level(sim, h, 4)
	var origin: Vector2 = sim.vec(ref.wildcat_pos[0].origin)
	h.pos = origin; h.dest = origin; h.rally_center = origin
	sim.tick = 400
	sim.heroes.step(sim, h)
	check(h.hero_phase == "callofwild" and h.get("ignore_damage", false), "callofwild enters cast phase with full immunity")
	var hp_before: float = h.hp
	check(sim.damage(h, 50, 2) == 0 and h.hp == hp_before, "Alleria ignores damage during callofwild cast")
	var spawned_tick := -1
	while h.hero_phase == "callofwild":
		sim.tick += 1
		sim.heroes.step(sim, h)
		if int(h.wildcat_id) != 0 and spawned_tick < 0: spawned_tick = sim.tick
	var expected_spawn: int = 400 + sim.source_unconditional_wait_ticks(400, 10.0 / 30.0)
	check(spawned_tick == expected_spawn, "wildcat spawns at unconditional 10/30s (tick %d, got %d)" % [expected_spawn, spawned_tick])
	check(not h.get("ignore_damage", false) and float(h.hero.xp_queued) == 35.0, "callofwild end clears immunity and awards rank 1 XP (35)")
	var pet: Dictionary = sim.unit_by_id(int(h.wildcat_id))
	check(not pet.is_empty() and pet.state == "spawn" and not pet.playback_loop and is_equal_approx(pet.max_hp, 200.0), "wildcat enters non-looping spawn animation with rank 1 HP 200")
	# Advance past spawn animation (19 frames)
	for _i in range(25):
		sim.tick += 1
		sim._soldier_step(pet)
	check(pet.wildcat_phase == "active" and pet.state == "idle", "wildcat transitions from spawn to active idle")
	# Level Alleria to 7 -> live wildcat upgrades immediately to 450 HP and full heals
	pet.hp = 50
	set_level(sim, h, 7)
	check(is_equal_approx(pet.max_hp, 450.0) and is_equal_approx(pet.hp, 450.0) and int(pet.combat_template.melee.attacks[0].damage_max) == 12, "leveling callofwild immediately upgrades and heals live wildcat")
	# Rally move Alleria -> wildcat follows
	var rally_dest: Vector2 = sim.vec(sim.data.paths.paths[0][0][mini(110, sim.data.paths.paths[0][0].size() - 1)])
	check(sim.command("move_hero", {"id": h.id, "pos": rally_dest}), "Alleria move_hero succeeds")
	sim.tick += 1; sim.heroes.step(sim, h)
	check(pet.get("wildcat_move_pending", false), "Alleria rally triggers wildcat rally follow")
	for _i in range(100):
		sim.tick += 1
		sim._soldier_step(pet)
		if pet.wildcat_phase == "active" and pet.pos.is_equal_approx(pet.dest): break
	check(pet.pos.is_equal_approx(pet.dest), "wildcat reaches new rally position")
	# Wildcat death clears owner pet, resets owner cooldown, plays death anim once, obeys hide_after_death, removes after dead_lifetime (60 ticks)
	var death_tick: int = int(sim.tick)
	sim.damage(pet, 1000, 2)
	check(int(h.wildcat_id) == 0 and is_equal_approx(float(h.wildcat_ts_sec), float(death_tick) / 30.0), "wildcat death clears owner pet ref and starts 12s cooldown")
	check(pet.state == "death" and not pet.playback_loop and not pet.can_click and sim.templates.soldier_alleria_wildcat.unit.hide_after_death, "wildcat death plays non-looping death with hide_after_death")
	# Cannot re-summon before 12s (360 ticks)
	h.hero_phase = "active"; h.pos = origin; h.dest = origin; h.rally_center = origin
	sim.tick = death_tick + 350
	sim.heroes.step(sim, h)
	check(h.hero_phase != "callofwild", "cannot re-summon wildcat before 12s cooldown")
	sim.tick = death_tick + 365
	sim.heroes.step(sim, h)
	check(h.hero_phase == "callofwild", "re-summons wildcat after 12s cooldown")
	scenarios += 4

func verify_dual_heroes_and_synergy() -> void:
	# 1. Archer upgrade synergy on arrow_hero_alleria (archer_piercing + archer_precision + archer_el_bloodletting_shoot on full-tech stage)
	var sim_u = arena(12, 1, ["hero_alleria"], {"archers": 6})
	var ab: Dictionary = sim_u.templates.arrow_hero_alleria.bullet
	check(is_equal_approx(float(ab.get("reduce_armor", 0)), 0.1) and "mod_blood_elves" in ab.get("mods", []), "archer upgrades automatically apply reduce_armor and bloodletting to arrow_hero_alleria")
	var hu: Dictionary = hero_of(sim_u)
	set_level(sim_u, hu, 10)
	var crit_normal := 0
	var crit_multi := 0
	var crit_missile := 0
	var e_crit: Dictionary = sim_u._spawn_enemy("enemy_goblin", 0)
	e_crit.pos = Vector2(320, 200); e_crit.hp = 50000; e_crit.max_hp = 50000
	for _i in range(60):
		var bn := Alleria._spawn_ranged_bullet(sim_u, hu, sim_u.templates.hero_alleria.ranged.attacks[0], e_crit.id, Vector2(200, 212), e_crit.pos, 0.5)
		if bn.get("critical", false):
			crit_normal += 1
			check(is_equal_approx(float(bn.damage_max), float(sim_u.templates.arrow_hero_alleria.bullet.damage_max) * 2.0), "arrow_hero_alleria precision doubles damage_max")
		var bm := Alleria._spawn_ranged_bullet(sim_u, hu, sim_u.templates.hero_alleria.ranged.attacks[2], e_crit.id, Vector2(200, 212), e_crit.pos, 0.5)
		if bm.get("critical", false): crit_missile += 1
	sim_u.projectiles.clear()
	for _i in range(30):
		Alleria._spawn_multishot(sim_u, hu, sim_u.templates.hero_alleria.ranged.attacks[1], e_crit, Vector2(200, 212), e_crit.pos)
	for p_item: Dictionary in sim_u.projectiles:
		if p_item.get("critical", false): crit_multi += 1
	check(crit_normal > 0 and crit_normal < 60 and crit_multi == 0 and crit_missile == 0, "Dove 2.1.1.5 archer_precision applies to arrow_hero_alleria (normal=%d) and excludes multishot (%d) / missile (%d)" % [crit_normal, crit_multi, crit_missile])
	# 2. Dual heroes (Malik + Alleria) on Level 6 and Level 12
	for lvl in [6, 12]:
		var sim = arena(lvl, 1, ["hero_malik", "hero_alleria"])
		var battle_heroes: Array = sim.soldiers.filter(func(s): return s.has("hero"))
		check(battle_heroes.size() == 2 and battle_heroes[0].template == "hero_malik" and battle_heroes[1].template == "hero_alleria", "level %d spawns both Malik and Alleria in slot order" % lvl)
		var m: Dictionary = battle_heroes[0]; var a: Dictionary = battle_heroes[1]
		# Complete intro
		for _t in range(40): sim.step()
		check(m.hero_phase == "active" and a.hero_phase == "active", "both heroes finish intro on level %d" % lvl)
		# Independent move commands & independent XP/death
		var p1: Vector2 = sim.vec(sim.data.paths.paths[0][0][mini(60, sim.data.paths.paths[0][0].size() - 1)])
		var p2: Vector2 = sim.vec(sim.data.paths.paths[0][0][mini(95, sim.data.paths.paths[0][0].size() - 1)])
		check(sim.command("move_hero", {"id": m.id, "pos": p1}) and sim.command("move_hero", {"id": a.id, "pos": p2}), "independent move commands accepted on level %d" % lvl)
		sim.step()
		check(m.hero_phase == "moving" and a.hero_phase == "moving" and not m.dest.is_equal_approx(a.dest), "both heroes move independently")
		# Kill Malik via poison (passes move_immune) while Alleria stays active & controllable
		sim.damage(m, 9999, 65536)
		sim.step()
		check(m.hp <= 0 and m.hero_phase == "death" and a.hp > 0 and a.hero_phase != "death", "killing Malik does not affect Alleria on level %d" % lvl)
		check(not sim.command("move_hero", {"id": m.id, "pos": p1}) and sim.command("move_hero", {"id": a.id, "pos": p1}), "dead hero rejects move while living hero remains controllable")
		# Independent XP progression
		a.hero.xp_queued = 5000
		check(Heroes.update_xp(sim, a) and int(a.hero.level) == 2 and int(m.hero.level) == 1, "Alleria XP level-up is independent of Malik")
		# Reset isolation
		var frozen := var_to_str(sim.base_templates)
		sim.reset(42)
		var after: Array = sim.soldiers.filter(func(s): return s.has("hero"))
		check(after.size() == 2 and int(after[0].hero.level) == 1 and int(after[1].hero.level) == 1 and frozen == var_to_str(sim.base_templates), "reset restores both heroes cleanly without polluting base_templates")
		scenarios += 3
	# 3. Heroic / Iron locked_hero still excludes both heroes
	for mode in [2, 3]:
		var sim_lock = arena(6, mode, ["hero_malik", "hero_alleria"])
		check(sim_lock.soldiers.filter(func(s): return s.has("hero")).is_empty(), "locked_hero mode %d excludes both heroes" % mode)
	# 4. Preview-only hero + implemented hero spawns only implemented hero
	var sim_mix = arena(6, 1, ["hero_gerald", "hero_alleria"])
	var mix_heroes: Array = sim_mix.soldiers.filter(func(s): return s.has("hero"))
	check(mix_heroes.size() == 1 and mix_heroes[0].template == "hero_alleria", "mixed preview+playable selection spawns only playable hero")
	scenarios += 2

func run() -> void:
	var ref: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/dove_hero_alleria_source.json"))
	verify_alleria_stats(ref)
	verify_ranged_attacks(ref)
	verify_multishot(ref)
	verify_missileshot(ref)
	verify_wildcat(ref)
	verify_dual_heroes_and_synergy()
	var report := {"passed": failures.is_empty(), "checks": checks, "behavior_scenarios": scenarios, "failures": failures, "comparisons": comparisons, "browser_tested": false}
	preload("res://tests/report_writer.gd").json_file("res://reports/dual_heroes_logic.json", report)
	print("DUAL_HEROES: ", JSON.stringify({"passed": failures.is_empty(), "checks": checks, "behavior_scenarios": scenarios, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
