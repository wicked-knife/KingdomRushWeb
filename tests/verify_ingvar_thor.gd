extends SceneTree
## Ingvar Bearclaw (hero_ingvar) + Thor (hero_thor) + Tesla x Thor Synergy
## headless logic verification across 9 independent scenarios.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const UnitInfo = preload("res://scripts/battle/dove_unit_info.gd")
const Upgrades = preload("res://scripts/battle/dove_upgrades.gd")

var checks := 0
var failures: Array[String] = []
var scenarios := 0

func _init() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("INGVAR_THOR FAIL: " + label)

func _slot(selected: Array, tech_level: int = 0) -> Dictionary:
	var lvls := {}
	for b: String in Upgrades.definition().classes:
		lvls[b] = tech_level
	return {
		"schema_version": 3,
		"last_generation": "kr1",
		"levels": {"kr1": {1: {"stars": 3, 1: 2}}},
		"upgrades": {"kr1": {"list_id": "1", "levels": lvls}},
		"heroes": {"selected": selected},
		"seen": {},
		"locked_towers": [],
	}

func _sim_with(level_id: int, selected: Array, tech_level: int = 0, seed_val: int = 42):
	var def := Levels.load_definition(level_id, 1, 2)
	check(not def.is_empty(), "load level %d" % level_id)
	var setup := BattleSetup.create(def, _slot(selected, tech_level))
	check(not setup.is_empty(), "BattleSetup attach %s: %s" % [str(selected), BattleSetup.last_error])
	if setup.is_empty(): return null
	var sim := Sim.new(setup, seed_val)
	sim.notices.clear()
	return sim

func _hero(sim, template: String) -> Dictionary:
	for s: Dictionary in sim.soldiers:
		if s.template == template: return s
	return {}

func _step(sim, n: int) -> void:
	for _i in range(n): sim.step()

func _verify_unlocks() -> void:
	scenarios += 1
	var tmp := "user://it_unlock_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var p := Progress.new(); p.initialize(tmp + "/slot_1.json")
	for i in range(1, 8): p.levels[i] = {"stars": 3, 1: 2}
	check(not p.is_hero_unlocked("hero_ingvar") and not p.is_hero_unlocked("hero_thor"), "Ingvar/Thor locked before L8/L10")
	p.levels[8] = {"stars": 3, 1: 2}
	check(p.is_hero_unlocked("hero_ingvar") and not p.is_hero_unlocked("hero_thor"), "Ingvar unlocked after L8, Thor still locked")
	p.levels[10] = {"stars": 3, 1: 2}
	check(p.is_hero_unlocked("hero_thor"), "Thor unlocked after L10")
	check(p.select_hero("hero_ingvar") and p.select_hero("hero_thor"), "Ingvar and Thor selectable into dual hero slots")
	check(p.selected_hero_ids() == ["hero_ingvar", "hero_thor"], "selected hero order preserved")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

func _verify_ingvar() -> void:
	# Scenario 2: Level 1..10 stats & skill progression
	scenarios += 1
	var sim = _sim_with(18, ["hero_ingvar"], 0, 101)
	sim.towers.clear(); sim.enemies.clear()
	var ing := _hero(sim, "hero_ingvar")
	check(not ing.is_empty(), "Ingvar spawns in battle")
	var exp_hp := [430, 460, 490, 520, 550, 580, 610, 640, 670, 670]
	var exp_armor := [0.13, 0.16, 0.19, 0.22, 0.25, 0.28, 0.31, 0.34, 0.37, 0.40]
	var exp_min := [27, 30, 32, 34, 38, 40, 43, 45, 49, 51]
	var exp_max := [45, 49, 54, 58, 63, 67, 72, 76, 81, 85]
	for lvl in range(1, 11):
		ing.hero.level = lvl
		sim.Heroes.level_up(sim, ing)
		check(is_equal_approx(ing.max_hp, exp_hp[lvl - 1]), "Ingvar L%d hp=%d" % [lvl, exp_hp[lvl - 1]])
		check(is_equal_approx(ing.armor, exp_armor[lvl - 1]), "Ingvar L%d armor=%.2f" % [lvl, exp_armor[lvl - 1]])
		check(is_equal_approx(float(sim.templates.hero_ingvar.melee.attacks[0].damage_min), exp_min[lvl - 1]), "Ingvar L%d dmg_min=%d" % [lvl, exp_min[lvl - 1]])
		check(is_equal_approx(float(sim.templates.hero_ingvar.melee.attacks[0].damage_max), exp_max[lvl - 1]), "Ingvar L%d dmg_max=%d" % [lvl, exp_max[lvl - 1]])
	check(int(ing.hero.skills.ancestors_call.level) == 4 and int(sim.templates.hero_ingvar.timed_attacks.list[0].count) == 4, "Ingvar L10 ancestors_call rank 4 spawns 4 ancestors")
	check(int(sim.templates.soldier_ingvar_ancestor.health.hp_max) == 300 and int(sim.templates.soldier_ingvar_ancestor.motion.max_speed) == 78, "Ingvar L10 ancestor stats 300 hp / 78 speed")
	check(int(ing.hero.skills.bear.level) == 3 and is_equal_approx(float(sim.templates.hero_ingvar.timed_attacks.list[1].duration), 14.0), "Ingvar L10 bear rank 3 duration 14s")
	check(int(sim.templates.hero_ingvar.melee.attacks[2].damage_min) == 60 and int(sim.templates.hero_ingvar.melee.attacks[2].damage_max) == 86, "Ingvar L10 bear damage 60-86")

	# Scenario 3: Bear Form trigger, immunity, 3-hit combo, regen +5 HP/s, UnitInfo bear dmg, revert
	scenarios += 1
	ing.ancestors_ts_sec = 999.0; ing.bear_ts_sec = 999.0
	_step(sim, 30)
	check(ing.hero_phase == "active", "Ingvar enters active after intro")
	# Viking info readout
	var v_info := UnitInfo.snapshot(ing, sim.templates, sim.data.ui.strings)
	check(is_equal_approx(float(v_info.damage_min), 51.0) and is_equal_approx(float(v_info.damage_max), 85.0), "UnitInfo shows Viking melee 51-85 before transform")
	# Drop HP below 50% and enable bear cooldown
	ing.hp = 200.0
	ing.bear_ts_sec = -100.0
	_step(sim, 3)
	check(ing.hero_phase == "to_bear", "Ingvar enters to_bear below 50% HP")
	_step(sim, 25)
	check(ing.is_bear and ing.prefix == "hero_ingvar_bear", "Ingvar completes toBear with prefix=hero_ingvar_bear")
	check(int(ing.immune_to) > 0, "Ingvar Bear sets DAMAGE_BASE_TYPES immunity")
	var b_info := UnitInfo.snapshot(ing, sim.templates, sim.data.ui.strings)
	check(is_equal_approx(float(b_info.damage_min), 60.0) and is_equal_approx(float(b_info.damage_max), 86.0), "UnitInfo shows Bear attacks[3] 60-86 while is_bear")
	# Verify physical/magical/poison damage blocked in Bear form, while HP regens +5 HP/s
	var hp_bear0: float = ing.hp
	check(is_equal_approx(sim.damage(ing, 150.0, 2), 0.0), "Bear form immune to physical damage")
	check(is_equal_approx(sim.damage(ing, 150.0, 4), 0.0), "Bear form immune to magical damage")
	check(is_equal_approx(sim.damage(ing, 150.0, 65536), 0.0), "Bear form immune to poison damage")
	_step(sim, 35)
	check(ing.hp >= hp_bear0 + 5.0, "aura_ingvar_bear_regenerate heals +5 HP/s in Bear form (%.1f -> %.1f)" % [hp_bear0, ing.hp])
	# Verify 3-hit Bear melee combo (hit_times = {10, 25, 41})
	var brute: Dictionary = sim._spawn_enemy("enemy_troll_brute", 0, 0)
	brute.pos = ing.pos + Vector2(12, 0); brute.max_hp = 5000.0; brute.hp = 5000.0; brute.armor = 0.0
	var hp_hits: Array[float] = []
	var prev_hp: float = brute.hp
	for _t in range(70):
		sim.step()
		if brute.hp < prev_hp - 0.1:
			hp_hits.append(prev_hp - brute.hp)
			prev_hp = brute.hp
	check(hp_hits.size() >= 3, "Bear melee delivers 3 distinct hits in one combo (got %d hits)" % hp_hits.size())
	sim.enemies.clear(); ing.target = 0; ing.hero_phase = "active"; ing.pending = {}
	# Verify duration revert to Viking
	ing.bear_ts_sec = float(sim.tick) / 30.0 - 15.0
	_step(sim, 20)
	check(not ing.is_bear and ing.prefix == "hero_ingvar" and int(ing.immune_to) == 0, "Ingvar reverts to Viking after bear duration")

	# Scenario 4: Ancestors' Call spawns 4 ancestors with raise anim & 14s lifetime + Bear cooldown compensation
	scenarios += 1
	var sim2 = _sim_with(18, ["hero_ingvar"], 0, 102)
	sim2.towers.clear(); sim2.enemies.clear()
	var ing2 := _hero(sim2, "hero_ingvar")
	ing2.hero.level = 10; sim2.Heroes.level_up(sim2, ing2)
	ing2.ancestors_ts_sec = 999.0; ing2.bear_ts_sec = 999.0
	_step(sim2, 30)
	# Enter Bear form first
	ing2.hp = 200.0; ing2.bear_ts_sec = -100.0
	_step(sim2, 25)
	check(ing2.is_bear, "Ingvar2 enters bear before ancestors_call compensation test")
	# Advance 2 seconds (60 ticks) into 14s bear -> ~12s remaining! Trigger ancestors_call!
	_step(sim2, 60)
	ing2.ancestors_ts_sec = -100.0
	_step(sim2, 40)
	var ancestors: Array = sim2.soldiers.filter(func(s): return s.template == "soldier_ingvar_ancestor")
	check(not ing2.is_bear and ing2.prefix == "hero_ingvar", "Casting ancestors_call during Bear reverts to Viking")
	check(ancestors.size() == 4, "Ancestors' Call L10 spawns 4 soldier_ingvar_ancestor (got %d)" % ancestors.size())
	# Bear cooldown (10s) minus ~12s compensation -> bear_ts_sec is shifted back so bear is already off cooldown!
	var now_sec: float = float(sim2.tick) / 30.0
	check(now_sec - float(ing2.bear_ts_sec) > 10.0, "Bear cooldown compensated by remaining bear duration (elapsed=%.2fs)" % (now_sec - float(ing2.bear_ts_sec)))
	if not ancestors.is_empty():
		var anc: Dictionary = ancestors[0]
		check(anc.state == "raise" or int(anc.get("raise_until", 0)) > int(anc.born_at), "Ancestor spawns with raise animation")
		check(anc.expires == anc.born_at + 420, "Ancestor has 14s (420 tick) lifetime")
		ing2.ancestors_ts_sec = 999.0; ing2.bear_ts_sec = 999.0
		_step(sim2, 430)
		check(sim2.soldiers.filter(func(s): return s.template == "soldier_ingvar_ancestor" and s.hp > 0).is_empty(), "Ancestors retire cleanly after 14s")

func _verify_thor() -> void:
	# Scenario 5: Level 1..10 stats, melee_cooldown, lightning_heal, levelUp camelCase, tombstone 5s
	scenarios += 1
	var sim = _sim_with(10, ["hero_thor"], 0, 201)
	sim.towers.clear(); sim.enemies.clear()
	var th := _hero(sim, "hero_thor")
	check(not th.is_empty(), "Thor spawns in battle")
	check(th.state == "levelUp", "Thor intro uses camelCase levelUp")
	check(is_equal_approx(float(th.hero.tombstone_show_time), 5.0), "Thor tombstone_show_time = fts(150) = 5.0s")
	var exp_hp := [380, 410, 440, 470, 500, 530, 560, 590, 620, 650]
	var exp_cd := [1.0, 0.98, 0.96, 0.94, 0.92, 0.90, 0.88, 0.86, 0.84, 0.82]
	var exp_heal := [22, 24, 26, 28, 30, 32, 34, 36, 38, 40]
	for lvl in range(1, 11):
		th.hero.level = lvl
		sim.Heroes.level_up(sim, th)
		check(is_equal_approx(th.max_hp, exp_hp[lvl - 1]), "Thor L%d hp=%d" % [lvl, exp_hp[lvl - 1]])
		check(is_equal_approx(float(sim.templates.hero_thor.melee.cooldown), exp_cd[lvl - 1]), "Thor L%d melee_cooldown=%.2f" % [lvl, exp_cd[lvl - 1]])
		check(is_equal_approx(float(th.lightning_heal), exp_heal[lvl - 1]), "Thor L%d lightning_heal=%d" % [lvl, exp_heal[lvl - 1]])
	check(int(th.hero.skills.chainlightning.level) == 3 and int(sim.templates.mod_hero_thor_chainlightning.chainlightning.count) == 9 and is_equal_approx(float(sim.templates.mod_hero_thor_chainlightning.chainlightning.damage), 60.0), "Thor L10 chainlightning rank 3: 9 rays / 60 dmg")
	check(int(th.hero.skills.thunderclap.level) == 3 and is_equal_approx(float(sim.templates.mod_hero_thor_thunderclap.thunderclap.damage), 120.0) and is_equal_approx(float(sim.templates.mod_hero_thor_thunderclap.thunderclap.secondary_damage), 90.0) and is_equal_approx(float(sim.templates.mod_hero_thor_thunderclap.thunderclap.stun_duration_max), 6.0) and is_equal_approx(float(sim.templates.mod_hero_thor_thunderclap.thunderclap.max_range), 84.0), "Thor L10 thunderclap rank 3: 120/90 dmg, 6s stun, 84 range")

	# Scenario 6: Chain Lightning melee -> side_effect (-1s thunderclap CD), primary electrical dmg + overcharge + 9 ray_hero_thor -> mod_ray_hero_thor DPS
	scenarios += 1
	_step(sim, 25)
	check(th.hero_phase == "active", "Thor active after levelUp intro")
	# Put thunderclap on cooldown so we can test -1s side_effect and prevent thunderclap from firing first
	th.ranged_ts[0] = sim.tick
	var rts_before: int = int(th.ranged_ts[0])
	# Force chainlightning 100% chance for deterministic verification
	sim.templates.hero_thor.melee.attacks[1].chance = 1.0
	var primary: Dictionary = sim._spawn_enemy("enemy_goblin", 0, 0)
	primary.pos = th.pos + Vector2(10, 0); primary.max_hp = 2000.0; primary.hp = 2000.0
	var ring_enemies: Array = []
	for dx in [65.0, -70.0, 80.0]:
		var re: Dictionary = sim._spawn_enemy("enemy_goblin", 0, 0)
		re.pos = th.pos + Vector2(dx, 0); re.max_hp = 2000.0; re.hp = 2000.0; re.node = 10
		ring_enemies.append(re)
	var rays_seen := 0
	for _t in range(40):
		sim.step()
		var cnt: int = sim.projectiles.filter(func(p): return p.template == "ray_hero_thor").size()
		rays_seen = maxi(rays_seen, cnt)
	check(int(th.ranged_ts[0]) == rts_before - 30, "Chain Lightning side_effect reduces thunderclap cooldown by 1s (-30 ticks: %d -> %d)" % [rts_before, int(th.ranged_ts[0])])
	check(primary.hp < 2000.0, "Chain Lightning deals primary electrical damage (hp=%.1f)" % primary.hp)
	check(rays_seen == 9, "Chain Lightning L10 spawns 9 ray_hero_thor rays (saw %d)" % rays_seen)
	_step(sim, 20)
	var ring_damaged: bool = ring_enemies.any(func(e): return e.hp < 2000.0)
	check(ring_damaged, "ray_hero_thor applies mod_ray_hero_thor electrical DPS to enemies in [40, 110]")

	# Scenario 7: Thunderclap ranged -> hammer_hero_thor bolt -> primary dmg+stun -> delayed AoE dmg + [2,6]s stun + overcharge + fx_hero_thor_thunderclap_disipate
	scenarios += 1
	var sim2 = _sim_with(10, ["hero_thor"], 0, 202)
	sim2.towers.clear(); sim2.enemies.clear()
	var th2 := _hero(sim2, "hero_thor")
	th2.hero.level = 10; sim2.Heroes.level_up(sim2, th2)
	_step(sim2, 25)
	th2.ranged_ts[0] = -1000
	var target1: Dictionary = sim2._spawn_enemy("enemy_skeleton", 0, 0)
	target1.pos = th2.pos + Vector2(140, 0); target1.max_hp = 2000.0; target1.hp = 2000.0; target1.node = 20
	var nearby: Dictionary = sim2._spawn_enemy("enemy_skeleton", 0, 0)
	nearby.pos = target1.pos + Vector2(40, 0); nearby.max_hp = 2000.0; nearby.hp = 2000.0; nearby.node = 15
	var hammer_seen := false
	var disipate_seen := false
	var clap_seen := false
	var overcharge_seen := false
	for _t in range(45):
		sim2.step()
		if sim2.projectiles.any(func(p): return p.template == "hammer_hero_thor"): hammer_seen = true
		if sim2.effects.any(func(f): return f.template == "fx_hero_thor_thunderclap_disipate"): disipate_seen = true
		if not sim2.heroes.thor_thunderclaps.is_empty(): clap_seen = true
		if sim2.modifiers.has(nearby.id, "mod_tesla_overcharge"): overcharge_seen = true
	check(hammer_seen, "Thunderclap throws hammer_hero_thor bolt")
	check(clap_seen, "hammer_hero_thor triggers mod_hero_thor_thunderclap")
	check(disipate_seen, "Thunderclap spawns fx_hero_thor_thunderclap_disipate")
	check(is_equal_approx(2000.0 - target1.hp, 120.0), "Thunderclap L10 deals 120 primary electrical damage (dealt=%.1f)" % (2000.0 - target1.hp))
	check(is_equal_approx(2000.0 - nearby.hp, 90.0), "Thunderclap L10 deals 90 secondary AoE electrical damage (dealt=%.1f)" % (2000.0 - nearby.hp))
	check(int(target1.get("stun_count", 0)) >= 1 and int(nearby.get("stun_count", 0)) >= 1, "Thunderclap stuns primary and secondary targets")
	check(overcharge_seen, "Thunderclap applies mod_tesla_overcharge to secondary targets")
	_step(sim2, 30)
	check(sim2.heroes.thor_thunderclaps.is_empty(), "Thunderclap visual cleans up after fts(24)")

func _verify_tesla_thor_synergy() -> void:
	# Scenario 8: Dove kr1/game_scripts.lua:1989-2058 Tesla x Thor Synergy vs Tesla without Thor
	scenarios += 1
	# 8a: WITH Thor on L10
	var sim = _sim_with(10, ["hero_thor"], 0, 301)
	sim.enemies.clear()
	var th := _hero(sim, "hero_thor")
	th.hero.level = 10; sim.Heroes.level_up(sim, th) # lightning_heal = 40
	_step(sim, 25)
	th.ranged_ts[0] = 99999 # keep Thor passive during test
	var tower: Dictionary = sim.towers[0]
	var tid: String = tower.id
	sim.gold = 9999
	check(sim.command("build", {"id": tid, "type": "engineer"}), "build engineer tower on L10")
	tower = sim.tower_by_id(tid); tower.ready = 0
	for _u in range(3):
		tower = sim.tower_by_id(tid)
		var opts: Array[String] = sim.upgrade_options(tower)
		var next_t: String = "tower_tesla" if "tower_tesla" in opts else opts[0]
		check(sim.command("upgrade", {"id": tid, "upgrade_to": next_t}), "upgrade toward %s" % next_t)
		tower = sim.tower_by_id(tid); tower.ready = 0
	tower = sim.tower_by_id(tid)
	check(tower.template == "tower_tesla", "tower upgraded to tower_tesla (level 0 bolt -> max_bounces=2)")
	# Place enemy 0 within Tesla range, Thor within 95 of enemy 0 (injured, non-blocking!), and 8 enemies chained within 180 of each other
	var base_pos: Vector2 = tower.pos + Vector2(60, 0)
	th.pos = base_pos + Vector2(0, -65); th.dest = th.pos; th.rally_center = th.pos; th.hp = 300.0; th.last_hit = sim.tick
	var chain_enemies: Array = []
	for i in range(9):
		var e: Dictionary = sim._spawn_enemy("enemy_goblin", 0, 0)
		e.pos = base_pos + Vector2(i * 40.0, 0 if i == 0 else 45.0)
		e.max_hp = 5000.0; e.hp = 5000.0; e.node = 20 - i
		chain_enemies.append(e)
	var hp_thor_before: float = th.hp
	var thor_healed := 0.0
	sim.Behaviors.Tesla.launch(sim, tower, chain_enemies[0], tower.pos, 0)
	for _t in range(45):
		sim.step()
		if thor_healed == 0.0 and th.hp > hp_thor_before:
			thor_healed = th.hp - hp_thor_before
	var hit_count: int = chain_enemies.filter(func(e): return e.hp < 5000.0).size()
	check(is_equal_approx(thor_healed, 40.0), "Tesla ray heals Thor by lightning_heal=40 (healed=%.1f)" % thor_healed)
	check(hit_count >= 6, "Tesla x Thor boosts max_bounces x5 and range x2 -> hits >= 6 enemies (hit %d/9)" % hit_count)

	# 8b: WITHOUT Thor (same exact setup) -> strictly caps at bounces_lvl[0] = 2 (3 enemies total)
	var sim_no = _sim_with(10, [], 0, 301)
	sim_no.enemies.clear()
	var tid2: String = sim_no.towers[0].id
	sim_no.gold = 9999
	sim_no.command("build", {"id": tid2, "type": "engineer"}); sim_no.tower_by_id(tid2).ready = 0
	for _u in range(3):
		var opts2: Array[String] = sim_no.upgrade_options(sim_no.tower_by_id(tid2))
		sim_no.command("upgrade", {"id": tid2, "upgrade_to": "tower_tesla" if "tower_tesla" in opts2 else opts2[0]}); sim_no.tower_by_id(tid2).ready = 0
	var t2: Dictionary = sim_no.tower_by_id(tid2)
	var no_enemies: Array = []
	for i in range(9):
		var e: Dictionary = sim_no._spawn_enemy("enemy_goblin", 0, 0)
		e.pos = (t2.pos + Vector2(60, 0)) + Vector2(i * 40.0, 0 if i == 0 else 45.0)
		e.max_hp = 5000.0; e.hp = 5000.0; e.node = 20 - i
		no_enemies.append(e)
	sim_no.Behaviors.Tesla.launch(sim_no, t2, no_enemies[0], t2.pos, 0)
	_step(sim_no, 45)
	var no_hit_count: int = no_enemies.filter(func(e): return e.hp < 5000.0).size()
	check(no_hit_count == 3, "Tesla without Thor caps strictly at 3 hits (bounces_lvl[0]=2, got %d)" % no_hit_count)

func _verify_dual_pairings() -> void:
	# Scenario 9: 6-choose-2 pairings & reset isolation
	scenarios += 1
	var pairs := [
		["hero_ingvar", "hero_thor"],
		["hero_ingvar", "hero_malik"],
		["hero_thor", "hero_elora"],
		["hero_ingvar", "hero_gerald"],
		["hero_thor", "hero_alleria"],
	]
	for pair in pairs:
		var sim = _sim_with(18, pair, 6, 404)
		check(sim != null, "dual pairing %s initializes" % str(pair))
		if sim == null: continue
		var h0 := _hero(sim, pair[0])
		var h1 := _hero(sim, pair[1])
		check(not h0.is_empty() and not h1.is_empty(), "both %s spawn" % str(pair))
		_step(sim, 35)
		check(h0.hero_phase == "active" and h1.hero_phase == "active", "both %s reach active" % str(pair))
		sim.reset(404)
		check(sim.heroes.thor_chains.is_empty() and sim.heroes.thor_thunderclaps.is_empty(), "reset clears Thor runtime queues for %s" % str(pair))

func _run() -> void:
	_verify_unlocks()
	_verify_ingvar()
	_verify_thor()
	_verify_tesla_thor_synergy()
	_verify_dual_pairings()
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_scenarios": scenarios,
		"failures": failures,
		"browser_tested": false,
	}
	preload("res://tests/report_writer.gd").json_file("res://reports/ingvar_thor_logic.json", report)
	print("INGVAR_THOR_LOGIC: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
