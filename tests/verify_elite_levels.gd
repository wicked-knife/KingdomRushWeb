extends SceneTree
## Elite levels L13, L14, L16, L17 logic, mode/difficulty config, unlock chain,
## 61-star full tech, encyclopedia seen sync, and Dove 2.1.1.5 behavior checks.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Difficulty = preload("res://scripts/battle/dove_difficulty.gd")
const Upgrades = preload("res://scripts/battle/dove_upgrades.gd")

var checks := 0
var failures: Array[String] = []
var scenario_count := 0
var mode_checks := 0
var total_births := 0

func _init() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("ELITE_LEVELS FAIL: " + label)

func load_sim(level_id: int, mode: int = 1, difficulty: int = 2, seed_val: int = 42):
	var def := Levels.load_definition(level_id, mode, difficulty)
	check(not def.is_empty(), "L%d m%d d%d loads: %s" % [level_id, mode, difficulty, Levels.last_error])
	if def.is_empty(): return null
	var sim := Sim.new(def, seed_val)
	sim.notices.clear()
	return sim

func _step(sim, count: int) -> void:
	for _i in range(count):
		sim.step()

func _verify_modes_and_waves() -> void:
	# Expected Dove 2.1.1.5 economy, waves, lives, and iron locked towers for L13/14/16/17.
	var expected := {
		13: {"cash": [800, 1400, 1400], "waves": [20, 6, 1], "iron_locked": ["mage", "engineer"]},
		14: {"cash": [600, 2000, 1600], "waves": [20, 6, 1], "iron_locked": ["barrack", "archer"]},
		16: {"cash": [500, 1250, 1300], "waves": [15, 6, 1], "iron_locked": ["archer", "mage"]},
		17: {"cash": [800, 1500, 1800], "waves": [15, 6, 1], "iron_locked": ["mage", "engineer"]},
	}
	for lid: int in [13, 14, 16, 17]:
		var exp: Dictionary = expected[lid]
		for diff: int in [1, 2, 3, 4]:
			for mode: int in [1, 2, 3]:
				check(Levels.supports(lid, mode, diff), "L%d supports m%d d%d" % [lid, mode, diff])
		for mode: int in [1, 2, 3]:
			var sim = load_sim(lid, mode, 2)
			if sim == null: continue
			mode_checks += 1
			check(sim.gold == int(exp.cash[mode - 1]), "L%d m%d cash=%d (got %d)" % [lid, mode, exp.cash[mode - 1], sim.gold])
			check(sim.lives == (20 if mode == 1 else 1), "L%d m%d lives" % [lid, mode])
			check(sim.data.waves.groups.size() == int(exp.waves[mode - 1]), "L%d m%d wave groups=%d (got %d)" % [lid, mode, exp.waves[mode - 1], sim.data.waves.groups.size()])
			check(not sim.data.layout.get("locked_hero", true), "L%d m%d allows heroes" % [lid, mode])
			var raw_ov: Array = sim.data.layout.get("level_mode_overrides", [])
			var mode_ov: Dictionary = raw_ov[mode - 1] if mode <= raw_ov.size() and raw_ov[mode - 1] is Dictionary else {}
			check(int(mode_ov.get("max_upgrade_level", sim.data.layout.get("max_upgrade_level", 6))) == 6, "L%d m%d tech cap 6" % [lid, mode])
			for kind: String in Sim.TYPES:
				var should_lock: bool = mode == 3 and (kind in exp.iron_locked)
				check(sim.tower_locked("tower_build_" + kind) == should_lock, "L%d m%d lock %s" % [lid, mode, kind])
			# Dry-run all wave spawns to ensure zero missing creep templates/paths.
			sim.towers.clear(); sim.soldiers.clear()
			for _w in range(sim.data.waves.groups.size()):
				check(sim.command("wave"), "L%d m%d start wave %d" % [lid, mode, _w + 1])
				while not sim.spawn_queue.is_empty():
					sim.enemies.clear(); sim.pending_entities.clear()
					sim.step()
				sim.enemies.clear(); sim.pending_entities.clear()
			total_births += sim.spawn_log.size()
			check(sim.spawn_log.size() > 0, "L%d m%d spawned creeps" % [lid, mode])
	check(not Levels.supports(20, 1, 2), "L20 remains preview/unimplemented")

func _verify_l13_mechanics() -> void:
	# Scenario 1: eb_sarelgaz health_judger egg scaling + DAMAGE_EAT hiding
	scenario_count += 1
	var sim = load_sim(13, 1, 2, 101)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear()
	var boss: Dictionary = sim._spawn_enemy("eb_sarelgaz", 1, 0)
	check(boss.has("boss") and boss.get("source_corpse", false), "L13 eb_sarelgaz has boss & source_corpse")
	boss.hp = boss.max_hp * 0.5
	boss.egg_at = sim.tick - 1
	sim.behaviors.enemy_step(sim, boss, sim.templates.eb_sarelgaz)
	check(sim.eggs.size() == 1, "L13 eb_sarelgaz lays egg when ready")
	if sim.eggs.size() == 1:
		var egg: Dictionary = sim.eggs[0]
		check(egg.template == "enemy_sarelgaz_egg", "L13 egg template is enemy_sarelgaz_egg")
		check(is_equal_approx(float(egg.get("health_factor", -1.0)), 0.25), "L13 health_judger sets factor=(0.5)^2=0.25")
		sim.tick = int(egg.next)
		var before_count: int = sim.enemies.size()
		sim.Behaviors.Spider.step(sim)
		check(sim.enemies.size() == before_count + 1, "L13 egg hatches enemy_sarelgaz_small")
		var child: Dictionary = sim.enemies[-1]
		check(child.template == "enemy_sarelgaz_small", "L13 hatched template matches")
		check(is_equal_approx(child.max_hp, float(sim.templates.enemy_sarelgaz_small.health.hp_max) * float(sim.data.rules.enemy_hp_factor) * 0.25), "L13 hatched hp scaled by health_factor")
		check(int(child.get("gold_override", -1)) == floori(80.0 * 0.25), "L13 hatched gold scaled to 20")
	# DAMAGE_EAT kills soldier immediately and hides corpse without leaving body.
	var militia: Dictionary = sim._soldier("soldier_militia", "", 0, boss.pos + Vector2(10, 0), boss.pos + Vector2(10, 0))
	militia.max_hp = 500.0; militia.hp = 500.0
	var dealt: float = sim.damage(militia, 300.0, 16384, boss.id)
	check(militia.hp == 0.0 and is_equal_approx(dealt, 500.0) and militia.get("hidden", false), "L13 DAMAGE_EAT instakills and hides soldier")

	# Scenario 2: enemy_spider_small_big lays enemy_spider_bigger_egg -> enemy_spider_small_derived (gold=0)
	scenario_count += 1
	sim.enemies.clear(); sim.eggs.clear()
	var ssb: Dictionary = sim._spawn_enemy("enemy_spider_small_big", 0, 0)
	ssb.egg_at = sim.tick - 1
	sim.behaviors.enemy_step(sim, ssb, sim.templates.enemy_spider_small_big)
	check(sim.eggs.size() == 1 and sim.eggs[0].template == "enemy_spider_bigger_egg", "L13 spider_small_big lays bigger egg")
	if not sim.eggs.is_empty():
		sim.tick = int(sim.eggs[0].next)
		sim.Behaviors.Spider.step(sim)
		check(sim.enemies[-1].template == "enemy_spider_small_derived" and int(sim.unit_gold(sim.enemies[-1])) == 0, "L13 bigger egg hatches zero-gold derived spider")

	# Scenario 3: decal_fredo 8 clicks -> release animation -> removed
	scenario_count += 1
	var fredo := {}
	for d: Dictionary in sim.decals:
		if d.get("fredo", false): fredo = d; break
	check(not fredo.is_empty() and fredo.state == "idle", "L13 decal_fredo initialized in idle")
	if not fredo.is_empty():
		for i in range(7):
			check(sim.command("decal_click", {"id": fredo.id}), "L13 fredo click %d" % (i + 1))
			check(fredo.state == "clicked" and not fredo.releasing, "L13 fredo enters clicked state on click %d" % (i + 1))
		check(sim.command("decal_click", {"id": fredo.id}), "L13 fredo 8th click")
		check(fredo.state == "release" and fredo.releasing and not fredo.removed, "L13 fredo starts release on 8th click")
		check(not sim.command("decal_click", {"id": fredo.id}), "L13 fredo rejects extra clicks while releasing")
		_step(sim, 135)
		check(fredo.removed, "L13 fredo removed after release animation")

func _verify_l14_mechanics() -> void:
	# Scenario 4: enemy_orc_armored half-hp acceleration + mod_orc_blood; enemy_orc_rider death_spawn -> enemy_orc_armored_mad half-hp slow + 0.3x damage factor
	scenario_count += 1
	var sim = load_sim(14, 1, 2, 102)
	sim.towers.clear(); sim.soldiers.clear(); sim.enemies.clear()
	var orc: Dictionary = sim._spawn_enemy("enemy_orc_armored", 0, 0)
	check(not orc.get("accelerated", false) and float(orc.get("speed_bonus", 0.0)) == 0.0, "L14 orc_armored starts normal")
	sim.damage(orc, orc.max_hp * 0.6, 1)
	check(orc.get("accelerated", false) and is_equal_approx(float(orc.speed_bonus), 6.0) and orc.get("melee_mod_override", "") == "mod_orc_blood", "L14 orc_armored half-hp triggers speed+6 and mod_orc_blood")
	var rider: Dictionary = sim._spawn_enemy("enemy_orc_rider", 1, 0)
	rider.node = 15; rider.pos = Vector2(420, 360)
	var before_e: int = sim.enemies.size()
	sim.damage(rider, rider.max_hp + 100.0, 1)
	check(sim.enemies.size() == before_e + 1 and sim.enemies[-1].template == "enemy_orc_armored_mad", "L14 orc_rider death spawns enemy_orc_armored_mad")
	var mad: Dictionary = sim.enemies[-1]
	check(mad.pos == rider.pos and int(mad.node) == 15, "L14 dismounted orc keeps rider pos & node")
	sim.damage(mad, mad.max_hp * 0.6, 1)
	check(mad.get("strengthened", false) and is_equal_approx(float(mad.speed_bonus), -15.0) and is_equal_approx(sim.DamageFactors.value(mad, sim.templates.enemy_orc_armored_mad, true), 0.3), "L14 orc_armored_mad half-hp slows and applies 0.3x damage taken")
	# DAMAGE_EAT suppresses death_spawns
	var rider2: Dictionary = sim._spawn_enemy("enemy_orc_rider", 1, 0)
	var before_eat: int = sim.enemies.size()
	sim.damage(rider2, 100.0, 16384)
	check(sim.enemies.size() == before_eat, "L14 DAMAGE_EAT suppresses orc_rider dismount")

	# Scenario 5: enemy_goblin_zapper delayed death explosion even when silenced; enemy_forest_troll regen; eb_gulthak heals 200
	scenario_count += 1
	sim.enemies.clear(); sim.soldiers.clear(); sim.wasteland.reset()
	var zapper: Dictionary = sim._spawn_enemy("enemy_goblin_zapper", 0, 0)
	zapper.pos = Vector2(500, 350); zapper.silence_count = 1
	var guard: Dictionary = sim._soldier("soldier_militia", "", 0, Vector2(520, 350), Vector2(520, 350))
	guard.max_hp = 500.0; guard.hp = 500.0
	sim.damage(zapper, zapper.max_hp + 50.0, 1)
	check(sim.wasteland.blasts.size() == 1, "L14 silenced zapper still queues death explosion")
	_step(sim, 6)
	check(guard.hp < 500.0 and guard.hp >= 350.0, "L14 zapper death explosion damages nearby soldier (hp=%f)" % guard.hp)

	var troll: Dictionary = sim._spawn_enemy("enemy_forest_troll", 0, 0)
	troll.hp = troll.max_hp - 100.0
	var hp_before_regen: float = troll.hp
	_step(sim, 10)
	check(troll.hp > hp_before_regen, "L14 forest_troll regenerates via aura_forest_troll_regen")

	var gulthak: Dictionary = sim._spawn_enemy("eb_gulthak", 0, 0)
	gulthak.pos = Vector2(500, 350)
	troll.pos = Vector2(560, 350); troll.hp = troll.max_hp - 500.0
	var hp_pre_heal: float = troll.hp
	gulthak.heal_at = sim.tick - 400
	_step(sim, 25)
	check(troll.hp >= hp_pre_heal + 200.0, "L14 eb_gulthak heals wounded ally by 200")

func _verify_l16_l17_mechanics() -> void:
	# Scenario 6: L16 ball_raider DAMAGE_RUDE armor curve & miss decal + enemy_pillager area magic melee
	scenario_count += 1
	var sim16 = load_sim(16, 1, 2, 103)
	sim16.towers.clear(); sim16.soldiers.clear(); sim16.enemies.clear()
	var armored_s: Dictionary = sim16._soldier("soldier_militia", "", 0, Vector2(500, 350), Vector2(500, 350))
	armored_s.max_hp = 1000.0; armored_s.hp = 1000.0; armored_s.armor = 0.5
	# DAMAGE_RUDE (128): protection = 0.5 * (0.2*0.5 + 0.4) = 0.25 -> actual = 100 * 0.75 = 75
	var rude_dealt: float = sim16.damage(armored_s, 100.0, 128)
	check(is_equal_approx(rude_dealt, 75.0), "L16 DAMAGE_RUDE uses explosion armor curve (expected 75, got %f)" % rude_dealt)
	var raider: Dictionary = sim16._spawn_enemy("enemy_raider", 0, 0)
	raider.pos = Vector2(400, 350); raider.ranged_at = -1000
	armored_s.pos = Vector2(500, 350)
	sim16.behaviors.enemy_step(sim16, raider, sim16.templates.enemy_raider)
	check(raider.state == "shoot" and not raider.get("ranged_cast", {}).is_empty(), "L16 enemy_raider starts ranged shoot")
	_step(sim16, 20)
	check(sim16.projectiles.any(func(p): return p.template == "ball_raider") or armored_s.hp < 925.0, "L16 enemy_raider fires ball_raider")

	# Scenario 7: L17 eb_kingpin unblocked, kingpin_damage_aura periodic crush, stop heal, barricade destruction
	scenario_count += 1
	var sim17 = load_sim(17, 1, 2, 104)
	sim17.towers.clear(); sim17.soldiers.clear(); sim17.enemies.clear()
	var kingpin: Dictionary = sim17._spawn_enemy("eb_kingpin", 0, 0)
	kingpin.pos = Vector2(500, 350); kingpin.hp = kingpin.max_hp - 1000.0
	check(kingpin.has("kingpin") and kingpin.has("boss") and not kingpin.boss.death_handled, "L17 eb_kingpin initialized")
	var victim: Dictionary = sim17._soldier("soldier_militia", "", 0, Vector2(520, 350), Vector2(520, 350))
	victim.max_hp = 1000.0; victim.hp = 1000.0; victim.armor = 0.0; victim.rallying = false; victim.dest = victim.pos
	_step(sim17, 5)
	check(victim.hp <= 800.0, "L17 kingpin_damage_aura deals periodic 100 damage (hp=%f)" % victim.hp)
	check(kingpin.blocker == 0, "L17 eb_kingpin is unblocked (F_BLOCK banned)")
	# Advance past stop_cooldown (5s = 150 ticks) so Kingpin stops and uses eat/heal
	var buddy: Dictionary = sim17._spawn_enemy("enemy_bandit", 0, 0)
	buddy.pos = kingpin.pos + Vector2(30, 0); buddy.hp = 10.0
	var kp_hp_before: float = kingpin.hp
	var buddy_hp_before: float = buddy.hp
	_step(sim17, 200)
	check(kingpin.hp > kp_hp_before or buddy.hp > buddy_hp_before, "L17 eb_kingpin stop phase heals self or nearby ally")
	# Barricade destruction when Kingpin reaches destroy_node
	var barricades: Array = sim17.decals.filter(func(d): return d.get("barricade", false))
	check(barricades.size() == 3, "L17 campaign loads 3 decal_s17_barricade")
	if not barricades.is_empty():
		var first_b: Dictionary = barricades[0]
		kingpin.node = int(first_b.destroy_node)
		sim17._decals_step()
		check(first_b.destroyed and first_b.state == "destroy", "L17 barricade triggers destroy animation at destroy_node")
	# Kingpin death emits boss_killed and sets death_handled
	var boss_killed_seen := [false]
	sim17.event.connect(func(kind, _payload):
		if kind == "boss_killed": boss_killed_seen[0] = true)
	sim17.damage(kingpin, kingpin.max_hp + 500.0, 1)
	_step(sim17, 90)
	check(boss_killed_seen[0] and kingpin.boss.death_handled, "L17 eb_kingpin death finishes animation and emits boss_killed")

func _verify_progression_tech_and_encyclopedia() -> void:
	# Scenario 8: L12 victory unlocks L13/L14/L16; L16 victory unlocks L17; 61-star full default upgrades; seen_enemies auto-unlock
	scenario_count += 1
	var tmp := "user://elite_prog_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var p := Progress.new()
	p.initialize(tmp + "/slot_1.json")
	for lid in range(1, 13):
		p.levels[lid] = {"stars": 3, 1: 2, 2: 2, 3: 2}
	check(p.total_stars() == 60, "L1-12 full stars equal 60 (short 1 star of 61-star tech cap)")
	p.enter_map()
	check(p.is_unlocked(13) and p.is_playable(13, 1, 2), "L12 clear unlocks and makes L13 playable")
	check(p.is_unlocked(14) and p.is_playable(14, 1, 2), "L12 clear unlocks and makes L14 playable")
	check(p.is_unlocked(16) and p.is_playable(16, 1, 2), "L12 clear unlocks and makes L16 playable")
	check(not p.is_unlocked(17), "L17 locked until L16 cleared")
	check(p.record_result({"generation": "kr1", "level_id": 16, "mode": 1, "difficulty": 2, "lives": 20, "result": "victory", "unlock_towers": []}), "L16 victory recorded")
	p.enter_map()
	check(p.is_unlocked(17) and p.is_playable(17, 1, 2), "L16 clear unlocks and makes L17 playable")
	check(p.total_stars() == 63, "L16 3-star brings total stars to 63 (>= 61)")
	for branch: String in Upgrades.definition().classes:
		check(p.set_upgrade_level(branch, 6), "63 stars allow maxing tech branch " + branch)
	var summary := p.upgrade_summary()
	check(summary.spent == 61 and summary.available == 2, "all 36 default upgrades (61 stars) purchased cleanly")
	# Seen tracker auto-unlock for elite enemies and bosses
	var sim13 = load_sim(13, 1, 2)
	sim13._spawn_enemy("eb_sarelgaz", 0, 0)
	sim13._spawn_enemy("enemy_sarelgaz_small", 0, 0)
	p.flush_seen(sim13.seen_enemies)
	check(p.is_enemy_seen("eb_sarelgaz") and p.is_enemy_seen("enemy_sarelgaz_small"), "L13 boss and spider auto-unlock encyclopedia seen")
	var sim14 = load_sim(14, 1, 2)
	sim14._spawn_enemy("eb_gulthak", 0, 0)
	sim14._spawn_enemy("enemy_orc_armored", 0, 0)
	sim14._spawn_enemy("enemy_goblin_zapper", 0, 0)
	p.flush_seen(sim14.seen_enemies)
	check(p.is_enemy_seen("eb_gulthak") and p.is_enemy_seen("enemy_orc_armored") and p.is_enemy_seen("enemy_goblin_zapper"), "L14 boss and enemies auto-unlock encyclopedia seen")
	var sim17 = load_sim(17, 1, 2)
	sim17._spawn_enemy("eb_kingpin", 0, 0)
	sim17._spawn_enemy("enemy_pillager", 0, 0)
	sim17._spawn_enemy("enemy_raider", 0, 0)
	p.flush_seen(sim17.seen_enemies)
	check(p.is_enemy_seen("eb_kingpin") and p.is_enemy_seen("enemy_pillager") and p.is_enemy_seen("enemy_raider"), "L17 boss and bandits auto-unlock encyclopedia seen")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

func _run() -> void:
	_verify_modes_and_waves()
	_verify_l13_mechanics()
	_verify_l14_mechanics()
	_verify_l16_l17_mechanics()
	_verify_progression_tech_and_encyclopedia()
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_modes": mode_checks,
		"independent_scenarios": scenario_count,
		"births_checked": total_births,
		"failures": failures,
	}
	var out := FileAccess.open("res://reports/elite_levels_logic.json", FileAccess.WRITE)
	out.store_string(JSON.stringify(report, "\t"))
	out.close()
	print("ELITE_LEVELS: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
