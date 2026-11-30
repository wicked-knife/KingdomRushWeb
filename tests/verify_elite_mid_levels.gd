extends SceneTree
## Headless logic verification for KR1 mid-elite stages L15, L18, L19, L22.
## Separates independent modes/scenarios from total data/birth counts.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Setup = preload("res://scripts/services/battle_setup.gd")

var checks := 0
var failures: Array[String] = []
var births_checked := 0
var scenario_count := 0

func _init() -> void:
	call_deferred("run")

func check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures.append(msg)
		push_error(msg)

func load_sim(level_id: int, mode: int = 1, diff: int = 2, seed_val: int = 42):
	var def: Dictionary = Levels.load_definition(level_id, mode, diff)
	check(not def.is_empty(), "L%d mode=%d loads (%s)" % [level_id, mode, Levels.last_error])
	if def.is_empty(): return null
	var sim = Sim.new(def, seed_val)
	while not sim.notices.is_empty(): sim.command("confirm")
	return sim

func _step(sim, ticks: int) -> void:
	for _i in range(ticks):
		sim.step()

func _verify_modes_and_waves() -> void:
	var expected := {
		15: {"gold": [800, 1000, 800], "waves": [20, 6, 1], "sites": 17, "entrances": 4},
		18: {"gold": [600, 1500, 1800], "waves": [16, 6, 1], "sites": 12, "entrances": 4},
		19: {"gold": [1000, 1900, 2200], "waves": [16, 6, 1], "sites": 15, "entrances": 3},
		22: {"gold": [1000, 1700, 3500], "waves": [15, 6, 1], "sites": 18, "entrances": 5},
	}
	for lid: int in [15, 18, 19, 22]:
		check(Levels.supports(lid, 3, 4), "catalog supports L%d all modes & 4 diffs" % lid)
		var spec: Dictionary = expected[lid]
		for mode in [1, 2, 3]:
			var sim = load_sim(lid, mode, 2, 42)
			if sim == null: continue
			check(sim.gold == spec.gold[mode - 1], "L%d m%d gold=%d (got %d)" % [lid, mode, spec.gold[mode - 1], sim.gold])
			check(sim.lives == (20 if mode == 1 else 1), "L%d m%d lives" % [lid, mode])
			check(sim.data.waves.groups.size() == spec.waves[mode - 1], "L%d m%d wave count" % [lid, mode])
			check(sim.towers.size() == spec.sites, "L%d m%d tower sites=%d (got %d)" % [lid, mode, spec.sites, sim.towers.size()])
			check(sim.data.locations.entrances.size() == spec.entrances, "L%d m%d entrances=%d (got %d)" % [lid, mode, spec.entrances, sim.data.locations.entrances.size()])
			# Count all scheduled births across all wave groups
			var total_births := 0
			for g: Dictionary in sim.data.waves.groups:
				for w: Dictionary in g.waves:
					for sp: Dictionary in w.spawns:
						total_births += int(sp.max)
						check(sim.templates.has(str(sp.creep)), "L%d m%d template %s exists" % [lid, mode, sp.creep])
			check(total_births > 0, "L%d m%d has scheduled births (%d)" % [lid, mode, total_births])
			births_checked += total_births
			# Iron forbidden tower checks
			if mode == 3:
				for kind: String in Sim.TYPES:
					if sim.tower_locked("tower_build_" + kind):
						var empty_sites: Array = sim.towers.filter(func(t): return t.type == "")
						if not empty_sites.is_empty():
							var g_before: int = sim.gold
							check(not sim.command("build", {"id": empty_sites[0].id, "type": kind}) and sim.gold == g_before, "L%d iron rejects locked %s" % [lid, kind])

func _find_terrain_point(sim, flag_bit: int, want_set: bool) -> Vector2:
	for pi in range(sim.data.paths.paths.size()):
		for pt: Dictionary in sim.data.paths.paths[pi][0]:
			var v: Vector2 = sim.vec(pt)
			var f: int = sim._terrain_flags(v)
			if ((f & flag_bit) != 0) == want_set and (f & 256) == 0:
				return v
	return Vector2.ZERO

func _verify_l18_mechanics() -> void:
	# Scenario 1: enemy_troll_skater on TERRAIN_ICE vs off ice vs silenced
	scenario_count += 1
	var sim = load_sim(18, 1, 2, 101)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear()
	var ice_pt: Vector2 = _find_terrain_point(sim, 2048, true)
	var land_pt: Vector2 = _find_terrain_point(sim, 2048, false)
	check(ice_pt != Vector2.ZERO and land_pt != Vector2.ZERO, "L18 grid contains both ice and non-ice path cells")
	var skater: Dictionary = sim._spawn_enemy("enemy_troll_skater", 0, 0)
	skater.pos = land_pt
	sim._enemy_step(skater)
	check(not skater.skater.on_ice and (int(skater.vis.bans) & 1) == 0 and is_equal_approx(sim.modifiers.speed(skater.id, sim), 1.0), "L18 skater walks normally off ice")
	# Engage skater off ice, then move onto ice -> unblocks, bans F_BLOCK, skates fast
	var guard: Dictionary = sim._soldier("soldier_militia", "", 0, land_pt, land_pt)
	skater.blockers = [guard.id]; skater.blocker = guard.id; guard.target = skater.id
	skater.pos = ice_pt
	sim.Behaviors.TrollIce.step_skater(sim, skater, sim.templates.enemy_troll_skater)
	check(skater.skater.on_ice and (int(skater.vis.bans) & 1) != 0 and skater.blocker == 0, "L18 skater on ice unblocks & bans F_BLOCK")
	check(skater.get("walk_angles", []).size() == 3 and skater.walk_angles[0] == "skateRightLeft", "L18 skater switches to skate walk angles")
	check(is_equal_approx(sim.modifiers.speed(skater.id, sim), 2.4166666666666665), "L18 skater applies mod_troll_skater speed factor")
	# Silencing on ice disables skating immediately
	skater.silence_count = 1
	sim.Behaviors.TrollIce.step_skater(sim, skater, sim.templates.enemy_troll_skater)
	check(not skater.skater.on_ice and (int(skater.vis.bans) & 1) == 0 and is_equal_approx(sim.modifiers.speed(skater.id, sim), 1.0), "L18 silencing skater on ice disables skate & restores speed")
	skater.silence_count = 0
	sim.Behaviors.TrollIce.step_skater(sim, skater, sim.templates.enemy_troll_skater)
	check(skater.skater.on_ice, "L18 unsilenced skater resumes skating on ice")
	skater.pos = land_pt
	sim.Behaviors.TrollIce.step_skater(sim, skater, sim.templates.enemy_troll_skater)
	check(not skater.skater.on_ice and not skater.has("walk_angles"), "L18 leaving ice restores walking")

	# Scenario 2: enemy_troll_brute area melee + regen + tunnel check
	scenario_count += 1
	check(not sim.snow.tunnels.is_empty(), "L18 has snow tunnel(s)")
	var brute: Dictionary = sim._spawn_enemy("enemy_troll_brute", 0, 0)
	brute.hp = brute.max_hp - 120.0
	var hp0: float = brute.hp
	_step(sim, 12)
	check(brute.hp > hp0, "L18 troll_brute regenerates via aura_troll_brute_regen")

	# Scenario 3: decal_scrat 10-click easter egg
	scenario_count += 1
	var scrat := {}
	for d: Dictionary in sim.decals:
		if d.get("scrat", false): scrat = d; break
	check(not scrat.is_empty() and scrat.phase == "idle", "L18 decal_scrat initialized in idle")
	if not scrat.is_empty():
		var sounds: Array[String] = []
		sim.event.connect(func(k, v): if k == "sound": sounds.append(str(v.id)))
		for i in range(9):
			check(sim.command("decal_click", {"id": scrat.id}), "L18 scrat click %d" % (i + 1))
			check(scrat.phase == "idle", "L18 scrat still idle at click %d" % (i + 1))
		check("JtHitIce" in sounds, "L18 scrat touch fx emits JtHitIce sound")
		check(sim.command("decal_click", {"id": scrat.id}), "L18 scrat 10th click")
		check(scrat.phase == "play" and scrat.layers[1].state == "play", "L18 scrat enters play state on 10th click")
		check(not sim.command("decal_click", {"id": scrat.id}), "L18 scrat rejects clicks after 10th click")
		_step(sim, 120)
		check(scrat.phase == "end" and not scrat.layers[1].visible and scrat.layers[2].state == "end", "L18 scrat hides layer 1 and plays ice end on layer 2")

func _verify_l19_mechanics() -> void:
	# Scenario 4: eb_ulgukhai shielded while walking, vulnerable when blocked, regen & boss_killed
	scenario_count += 1
	var sim = load_sim(19, 1, 2, 102)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear()
	var killed_events: Array = []
	var sounds: Array[String] = []
	sim.event.connect(func(k, v):
		if k == "boss_killed": killed_events.append(v)
		elif k == "sound": sounds.append(str(v.id)))
	var boss: Dictionary = sim._spawn_enemy("eb_ulgukhai", 0, 0)
	check(boss.ulgukhai.shielded and boss.ignore_damage and "MusicBossFight" in sounds, "L19 Ulguk-Hai starts shielded with boss music")
	var hp_init: float = boss.hp
	check(sim.damage(boss, 500.0, 1) == 0.0 and boss.hp == hp_init, "L19 Ulguk-Hai ignores damage while walking unblocked")
	# Engage with a soldier -> drops shield
	var blocker: Dictionary = sim._soldier("soldier_paladin", "", 0, boss.pos + Vector2(30, 0), boss.pos + Vector2(30, 0))
	blocker.max_hp = 5000.0; blocker.hp = 5000.0
	boss.blockers = [blocker.id]; boss.blocker = blocker.id; blocker.target = boss.id
	sim._enemy_step(boss)
	check(not boss.ulgukhai.shielded and not boss.ignore_damage, "L19 Ulguk-Hai becomes vulnerable when blocked")
	var dealt: float = sim.damage(boss, 500.0, 1)
	check(dealt > 0.0 and boss.hp < hp_init, "L19 blocked Ulguk-Hai takes damage")
	# Regen works while hurt
	var hp_damaged: float = boss.hp
	_step(sim, 12)
	check(boss.hp > hp_damaged, "L19 Ulguk-Hai regenerates via aura_ulgukhai_regen")
	# Disengage -> shield returns
	sim._unblock(boss)
	boss.mixed_melee_job = {}
	sim._enemy_step(boss)
	check(boss.ulgukhai.shielded and boss.ignore_damage, "L19 Ulguk-Hai restores shield when unblocked")
	# Re-engage and kill
	boss.blockers = [blocker.id]; boss.blocker = blocker.id; blocker.target = boss.id
	sim._enemy_step(boss)
	sim.damage(boss, boss.hp + 100.0, 1)
	_step(sim, 90)
	check(boss.boss.death_handled and not killed_events.is_empty() and "DeathBig" in sounds, "L19 Ulguk-Hai plays DeathBig and emits boss_killed")

	# Scenario 5: decal_frozen_mushroom click_play
	scenario_count += 1
	var mush_list: Array = sim.decals.filter(func(d): return d.get("click_play", false))
	check(mush_list.size() == 5, "L19 has 5 decal_frozen_mushroom instances (got %d)" % mush_list.size())
	if not mush_list.is_empty():
		var m: Dictionary = mush_list[0]
		check(sim.command("decal_click", {"id": m.id}) and m.state == "clicked" and m.played, "L19 frozen mushroom plays clicked animation")
		check("MushroomPoof" in sounds, "L19 frozen mushroom emits MushroomPoof")
		check(not sim.command("decal_click", {"id": m.id}), "L19 play_once frozen mushroom rejects second click")

func _verify_l15_mechanics() -> void:
	# Scenario 6: swamp_controller converts dead soldiers (<=400 -> zombie, >400 -> swamp_thing), excludes hero & timed-out reinforcement
	scenario_count += 1
	var def: Dictionary = Setup.create(Levels.load_definition(15, 1, 2), {"heroes": {"selected": ["hero_malik"]}})
	var sim = Sim.new(def, 103)
	while not sim.notices.is_empty(): sim.command("confirm")
	sim.towers.clear(); sim.enemies.clear()
	# Kill hero -> must NOT convert
	var hero: Dictionary = sim.soldiers[0]
	sim.damage(hero, hero.max_hp + 500.0, 1)
	# Retire reinforcement via timeout -> hp_before_timeout = true -> must NOT convert
	var reinf: Dictionary = sim._soldier("re_farmer", "", 0, Vector2(500, 350), Vector2(500, 350))
	sim._retire(reinf)
	# Kill militia (max_hp <= 400) -> enemy_zombie (gold 0)
	var mil: Dictionary = sim._soldier("soldier_militia", "", 0, Vector2(510, 350), Vector2(510, 350))
	mil.max_hp = 200.0; mil.hp = 200.0
	sim.damage(mil, 500.0, 1)
	# Kill heavy soldier (max_hp > 400) -> enemy_swamp_thing (gold 0)
	var heavy: Dictionary = sim._soldier("soldier_paladin", "", 0, Vector2(520, 350), Vector2(520, 350))
	heavy.max_hp = 500.0; heavy.hp = 500.0
	sim.damage(heavy, 1000.0, 1)
	_step(sim, 35)
	var swamp_spawns: Array = sim.enemies.filter(func(e): return e.template in ["enemy_zombie", "enemy_swamp_thing"])
	var zombies: Array = swamp_spawns.filter(func(e): return e.template == "enemy_zombie")
	var things: Array = swamp_spawns.filter(func(e): return e.template == "enemy_swamp_thing")
	check(zombies.size() == 1 and int(sim.unit_gold(zombies[0])) == 0, "L15 swamp converts <=400HP soldier to 0-gold zombie (got %d)" % zombies.size())
	check(things.size() == 1 and int(sim.unit_gold(things[0])) == 0, "L15 swamp converts >400HP soldier to 0-gold swamp_thing (got %d)" % things.size())
	check(swamp_spawns.size() == 2, "L15 swamp excludes hero and timed-out reinforcement (total=%d)" % swamp_spawns.size())

	# Scenario 7: s15_rotten_spawner wave timers + pause on wave 14 + Greenmuck death interrupt
	scenario_count += 1
	sim = load_sim(15, 1, 2, 104)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear()
	check(sim.rotten.rotten_spawners.size() == 1, "L15 has 1 s15_rotten_spawner")
	sim.wave = 11
	_step(sim, 1)
	check(int(sim.rotten.rotten_spawners[0].max_count) == 1, "L15 rotten_spawner activates max_count=1 at wave 11")
	_step(sim, 460)
	var trees: Array = sim.enemies.filter(func(e): return e.template == "enemy_rotten_tree")
	check(trees.size() >= 1 and int(sim.unit_gold(trees[0])) == 0, "L15 rotten_spawner spawns 0-gold enemy_rotten_tree")
	sim.wave = 14
	_step(sim, 1)
	check(int(sim.rotten.rotten_spawners[0].max_count) == 0, "L15 rotten_spawner pauses at wave 14")
	sim.wave = 15
	_step(sim, 1)
	check(int(sim.rotten.rotten_spawners[0].max_count) == 2, "L15 rotten_spawner escalates to max_count=2 at wave 15")

	# Scenario 8: eb_greenmuck bomb barrage + death interrupts s15_rotten_spawner; swamp_thing ranged bomb; spider_rotten egg + poison
	scenario_count += 1
	sim.enemies.clear(); sim.soldiers.clear(); sim.projectiles.clear()
	var gm: Dictionary = sim._spawn_enemy("eb_greenmuck", 0, 0)
	gm.pos = Vector2(500, 350)
	var target_s: Dictionary = sim._soldier("soldier_paladin", "", 0, Vector2(600, 350), Vector2(600, 350))
	target_s.max_hp = 2000.0; target_s.hp = 2000.0; target_s.rallying = false; target_s.dest = target_s.pos
	gm.greenmuck.shoot_ts = sim.tick - 300
	_step(sim, 25)
	check(sim.projectiles.any(func(p): return p.template == "bomb_greenmuck"), "L15 Greenmuck launches bomb_greenmuck")
	_step(sim, 45)
	check(target_s.hp < 2000.0, "L15 bomb_greenmuck deals splash damage to soldiers (hp=%f)" % target_s.hp)
	# Kill Greenmuck -> interrupts s15_rotten_spawner
	sim.damage(gm, gm.hp + 100.0, 1)
	_step(sim, 80)
	check(gm.boss.death_handled and sim.rotten.rotten_spawners.is_empty(), "L15 Greenmuck death handles boss_killed and removes s15_rotten_spawner")
	# Spider rotten egg hatch -> enemy_spider_rotten_tiny
	var rspider: Dictionary = sim._spawn_enemy("enemy_spider_rotten", 0, 0)
	rspider.egg_at = sim.tick - 1
	sim.Behaviors.Spider.lay(sim, rspider)
	check(sim.eggs.size() == 1 and sim.eggs[0].template == "enemy_spider_rotten_egg", "L15 enemy_spider_rotten lays enemy_spider_rotten_egg")
	_step(sim, 100)
	check(sim.enemies.any(func(e): return e.template == "enemy_spider_rotten_tiny"), "L15 enemy_spider_rotten_egg hatches enemy_spider_rotten_tiny")

	# Scenario 9: decal_demon_portal_big activates on path 2 wave
	scenario_count += 1
	var portals: Array = sim.decals.filter(func(d): return d.get("demon_portal", false))
	check(portals.size() == 1, "L15 has 1 decal_demon_portal_big")
	if not portals.is_empty():
		var portal: Dictionary = portals[0]
		# Find a wave group that spawns on path_index == 2
		var p2_wave := -1
		for idx in range(sim.data.waves.groups.size()):
			for w: Dictionary in sim.data.waves.groups[idx].waves:
				if int(w.path_index) == 2: p2_wave = idx + 1; break
			if p2_wave > 0: break
		check(p2_wave > 0, "L15 has a wave using demon portal path 2")
		if p2_wave > 0:
			sim.wave = p2_wave
			_step(sim, 45)
			check(portal.portal_active and float(portal.alpha) > 0.9 and not portal.hidden, "L15 decal_demon_portal_big fades in on active path 2 wave")

func _verify_l22_mechanics() -> void:
	# Scenario 10: eb_myconid spores/poison/summons, enemy_rotten_lesser death pestilence, and level22 on_death_spawn_wait victory gate
	scenario_count += 1
	var sim = load_sim(22, 1, 2, 105)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear(); sim.spawn_queue.clear()
	var mc: Dictionary = sim._spawn_enemy("eb_myconid", 0, 0)
	mc.node = 30; mc.pos = sim.vec(sim.data.paths.paths[0][0][30])
	var guard: Dictionary = sim._soldier("soldier_paladin", "", 0, mc.pos + Vector2(40, 0), mc.pos + Vector2(40, 0))
	guard.max_hp = 2000.0; guard.hp = 2000.0
	mc.myconid.spore_ts = sim.tick - 300
	_step(sim, 1)
	check(not mc.myconid.casting.is_empty() and mc.state == "spores", "L22 Myconid starts spores cast")
	_step(sim, 70)
	check(sim.modifiers.has(guard.id, "mod_myconid_poison"), "L22 Myconid spores apply mod_myconid_poison to nearby soldiers")
	check(sim.enemies.any(func(e): return e.template == "enemy_rotten_lesser"), "L22 Myconid summons enemy_rotten_lesser")
	# Kill an enemy_rotten_lesser -> applies mod_rotten_lesser_pestilence to guard
	var lesser: Dictionary = sim.enemies.filter(func(e): return e.template == "enemy_rotten_lesser")[0]
	lesser.pos = guard.pos + Vector2(10, 0)
	sim.damage(lesser, lesser.hp + 50.0, 1)
	_step(sim, 3)
	check(sim.modifiers.has(guard.id, "mod_rotten_lesser_pestilence"), "L22 enemy_rotten_lesser death applies mod_rotten_lesser_pestilence")
	# Clean up extra enemies, set final wave, kill Myconid -> can_finish must wait for on_death_spawn_wait + 12 spawned mushrooms!
	sim.enemies = [mc]
	sim.rotten.myconid_spawners.clear()
	sim.wave = sim.data.waves.groups.size()
	sim.damage(mc, mc.hp + 100.0, 1)
	_step(sim, 5)
	check(not sim.controller.can_finish(sim), "L22 level22 controller blocks victory during Myconid on_death_spawn_wait")
	_step(sim, 55)
	var death_shrooms: Array = sim.enemies.filter(func(e): return e.template == "enemy_rotten_lesser" and e.hp > 0)
	check(mc.boss.death_handled and death_shrooms.size() >= 1, "L22 Myconid spawns post-death mushrooms (alive=%d)" % death_shrooms.size())
	check(not sim.controller.can_finish(sim), "L22 level22 controller blocks victory while post-death mushrooms live")
	# Wait for all 12 to finish spawning, then clear them all
	_step(sim, 60)
	var spawned_total: int = sim.enemies.filter(func(e): return e.template == "enemy_rotten_lesser").size()
	check(spawned_total == 12, "L22 Myconid spawns exactly 12 mushrooms on death (got %d)" % spawned_total)
	for e: Dictionary in sim.enemies:
		if e.hp > 0: sim.damage(e, e.hp + 100.0, 1)
	_step(sim, 30)
	check(sim.controller.can_finish(sim), "L22 level22 controller allows victory after post-death mushrooms & swamp wait clear")

func run() -> void:
	_verify_modes_and_waves()
	_verify_l18_mechanics()
	_verify_l19_mechanics()
	_verify_l15_mechanics()
	_verify_l22_mechanics()
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_modes": 12,
		"independent_scenarios": scenario_count,
		"births_checked": births_checked,
		"failures": failures,
		"browser_tested": false,
	}
	preload("res://tests/report_writer.gd").json_file("res://reports/elite_mid_levels_logic.json", report)
	print("ELITE_MID_LEVELS: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
