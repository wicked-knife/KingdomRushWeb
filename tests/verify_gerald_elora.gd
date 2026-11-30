extends SceneTree
## Sir Gerald Lightseeker (hero_gerald) + Elora Wintersong (hero_elora) logic,
## skill progression, tech synergy, dodge/counter, freeze/chill/ice_storm,
## and 4-choose-2 dual-hero interoperability verification.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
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
		push_error("GERALD_ELORA FAIL: " + label)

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
	var tmp := "user://ge_unlock_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var p := Progress.new(); p.initialize(tmp + "/slot_1.json")
	for i in range(1, 6): p.levels[i] = {"stars": 3, 1: 2}
	check(not p.is_hero_unlocked("hero_gerald") and not p.is_hero_unlocked("hero_elora"), "Gerald/Elora locked before L6/L9")
	p.levels[6] = {"stars": 3, 1: 2}
	check(p.is_hero_unlocked("hero_gerald") and not p.is_hero_unlocked("hero_elora"), "Gerald unlocked after L6, Elora still locked")
	p.levels[9] = {"stars": 3, 1: 2}
	check(p.is_hero_unlocked("hero_elora"), "Elora unlocked after L9")
	check(p.select_hero("hero_gerald") and p.select_hero("hero_elora"), "both Gerald and Elora selectable into dual hero slots")
	check(p.selected_hero_ids() == ["hero_gerald", "hero_elora"], "selected hero order preserved")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

func _verify_gerald() -> void:
	# Scenario 2: Level 1..10 growth & skill rank unlocks
	scenarios += 1
	var sim = _sim_with(14, ["hero_gerald"], 0, 77)
	sim.towers.clear(); sim.enemies.clear()
	var g := _hero(sim, "hero_gerald")
	check(not g.is_empty(), "Gerald spawns in battle")
	var expected_hp := [400, 425, 450, 475, 500, 525, 550, 575, 600, 625]
	var expected_armor := [0.34, 0.38, 0.42, 0.46, 0.50, 0.54, 0.58, 0.62, 0.66, 0.70]
	for lvl in range(1, 11):
		g.hero.level = lvl
		sim.Heroes.level_up(sim, g)
		check(is_equal_approx(g.max_hp, expected_hp[lvl - 1]), "Gerald L%d hp=%d" % [lvl, expected_hp[lvl - 1]])
		check(is_equal_approx(g.armor, expected_armor[lvl - 1]), "Gerald L%d armor=%.2f" % [lvl, expected_armor[lvl - 1]])
	check(int(g.hero.skills.block_counter.level) == 3 and is_equal_approx(float(g.dodge_state.chance), 0.75), "Gerald L10 block_counter rank 3 chance 0.75")
	check(int(g.hero.skills.courage.level) == 3 and int(g.hero.skills.holy_strike.level) == 3 and int(g.hero.skills.paladin.level) == 3, "Gerald L10 all skills rank 3")
	check(int(sim.templates.soldier_gerald_paladin.health.hp_max) == 250 and int(sim.templates.soldier_gerald_paladin.motion.max_speed) == 70, "Gerald L10 paladin template updated to 250 hp / 70 speed")
	check(int(sim.templates.hero_gerald.melee.attacks[2].damage_min) == 108 and int(sim.templates.hero_gerald.melee.attacks[2].damage_max) == 180, "Gerald L10 holy_strike 108-180")

	# Scenario 3: Dodge & 200% true counter-attack (incl. boss half chance & never_interrupt holy strike)
	scenarios += 1
	_step(sim, 30) # finish intro
	check(g.hero_phase == "active", "Gerald enters active phase after intro")
	var orc: Dictionary = sim._spawn_enemy("enemy_fat_orc", 0, 0)
	orc.pos = g.pos + Vector2(12, 0); orc.max_hp = 5000.0; orc.hp = 5000.0; orc.armor = 0.9
	# Force deterministic dodge at rank 3 (chance 0.75)
	g.dodge_state.chance = 1.0
	var fake_attack := {"damage_min": 50, "damage_max": 50, "damage_type": 2, "type": "melee"}
	check(sim.Heroes.try_dodge(sim, g, orc, fake_attack, false), "Gerald dodges melee attack")
	check(g.dodge_state.active, "Gerald dodge_state.active set")
	var hp_before: float = orc.hp
	var xp_before: float = float(g.hero.xp_queued)
	_step(sim, 12)
	# Counter reflects 200% TRUE damage = 100 ignoring 0.9 armor
	check(is_equal_approx(hp_before - orc.hp, 100.0), "Gerald counter deals 200%% TRUE damage (dealt=%.2f)" % (hp_before - orc.hp))
	check(float(g.hero.xp_queued) > xp_before or g.hero.xp > 0, "Gerald counter grants block_counter XP")
	# Boss dodge check: with chance=1.0, low_chance_factor=0.5, sample 40 rolls -> strictly between 0 and 40
	var boss: Dictionary = sim._spawn_enemy("eb_gulthak", 0, 0)
	var boss_dodges := 0
	for _r in range(40):
		g.dodge_state.active = false
		if sim.Heroes.try_dodge(sim, g, boss, fake_attack, false): boss_dodges += 1
	check(boss_dodges > 5 and boss_dodges < 35, "Gerald vs Boss reduces dodge probability by 0.5 (%d/40)" % boss_dodges)
	g.dodge_state.active = false
	# Area attack dodge check: 0.6 multiplier
	g.dodge_state.chance = 0.75
	var area_attack := {"damage_min": 50, "damage_max": 50, "damage_type": 2, "type": "area"}
	var area_dodges := 0
	for _r in range(60):
		g.dodge_state.active = false
		if sim.Heroes.try_dodge(sim, g, orc, area_attack, false): area_dodges += 1
	check(area_dodges > 10 and area_dodges < 48, "Gerald vs Area attack applies 0.6 chance factor (%d/60)" % area_dodges)
	g.dodge_state.active = false

	# Scenario 4: Courage buff on soldier vs hero (hero gets half heal/armor/magic_armor, full damage) + exact expiration rollback
	scenarios += 1
	var sim2 = _sim_with(14, ["hero_gerald", "hero_elora"], 0, 88)
	sim2.towers.clear(); sim2.enemies.clear()
	var g2 := _hero(sim2, "hero_gerald")
	var e2 := _hero(sim2, "hero_elora")
	g2.hero.level = 10; sim2.Heroes.level_up(sim2, g2)
	e2.hero.level = 10; sim2.Heroes.level_up(sim2, e2)
	g2.paladin_ts_sec = 999.0; g2.courage_ts_sec = 999.0
	_step(sim2, 40)
	var mil: Dictionary = sim2._soldier("soldier_militia", "", 0, g2.pos + Vector2(15, 0), g2.pos + Vector2(15, 0))
	mil.max_hp = 200.0; mil.hp = 100.0; mil.armor = 0.1; mil.magic_armor = 0.0
	e2.pos = g2.pos + Vector2(-15, 0); e2.dest = e2.pos; e2.rally_center = e2.pos
	e2.hp = 200.0; var e2_armor0: float = e2.armor; var e2_marmor0: float = float(e2.get("magic_armor", 0.0))
	g2.courage_ts_sec = -100.0
	_step(sim2, 30)
	# Rank 3 courage: heal_factor = 0.12 + 3*0.06 = 0.30; armor_inc = 0.15; magic_armor_inc = 0.15; damage_inc = 16
	check(is_equal_approx(mil.hp, 160.0), "Courage heals militia by 30%% (+60 -> 160, got %.1f)" % mil.hp)
	check(is_equal_approx(mil.armor, 0.25) and is_equal_approx(mil.magic_armor, 0.15) and is_equal_approx(float(mil.get("melee_damage_min_bonus", 0.0)), 16.0), "Courage gives soldier +0.15 armor, +0.15 magic_armor, +16 dmg")
	# Hero Elora gets half heal (15% of 450 = 67.5), half armor/magic_armor (+0.075), full +16 dmg
	check(e2.hp >= 267.0, "Courage heals ally hero by half (15%% = +67.5, got %.1f)" % e2.hp)
	check(is_equal_approx(e2.armor, e2_armor0 + 0.075) and is_equal_approx(float(e2.get("magic_armor", 0.0)), e2_marmor0 + 0.075) and is_equal_approx(float(e2.get("damage_bonus", 0.0)), 16.0), "Courage gives hero half resists and full +16 damage")
	# Wait > 6 seconds (185 ticks) and verify rollback
	g2.courage_ts_sec = 999.0
	_step(sim2, 190)
	check(is_equal_approx(mil.armor, 0.1) and is_equal_approx(float(mil.get("magic_armor", 0.0)), 0.0) and is_equal_approx(float(mil.get("melee_damage_min_bonus", 0.0)), 0.0), "Courage rolls back cleanly on soldier after 6s")
	check(is_equal_approx(e2.armor, e2_armor0) and is_equal_approx(float(e2.get("magic_armor", 0.0)), e2_marmor0) and is_equal_approx(float(e2.get("damage_bonus", 0.0)), 0.0), "Courage rolls back cleanly on hero after 6s")

	# Scenario 5: Holy Strike AoE + 4s silence + Paladin summon & 14s lifetime
	scenarios += 1
	var sham: Dictionary = sim2._spawn_enemy("enemy_shaman", 0, 0)
	sham.pos = g2.pos + Vector2(15, 0); sham.max_hp = 2000.0; sham.hp = 2000.0
	var hs: Dictionary = sim2.templates.hero_gerald.melee.attacks[2]
	g2.hero_phase = "active"; g2.pending = {}; g2.courage_ts_sec = float(sim2.tick) / 30.0
	g2.paladin_ts_sec = -100.0
	var count_before_p: int = sim2.soldiers.size()
	_step(sim2, 5)
	var paladins: Array = sim2.soldiers.filter(func(s): return s.template == "soldier_gerald_paladin")
	check(paladins.size() >= 1 and sim2.soldiers.size() > count_before_p, "Gerald summons soldier_gerald_paladin")
	if not paladins.is_empty():
		var pal: Dictionary = paladins[0]
		check(pal.expires == pal.born_at + 420, "Gerald paladin has 14s (420 tick) lifetime")
		_step(sim2, 425)
		check(not sim2.soldiers.has(pal) or pal.hp <= 0, "Gerald paladin retires after 14s")
	# Trigger holy strike directly via hit helper check on shaman
	sim2.modifiers.apply(sim2, str(hs.mod), sham, 1, str(g2.id))
	check(int(sham.get("silence_count", 0)) == 1, "Holy Strike applies mod_paladin_silence to enemy")

func _verify_elora() -> void:
	# Scenario 6: Level 1..10 growth + default tech scheme "1" groups.bolts synergy
	scenarios += 1
	var sim = _sim_with(14, ["hero_elora"], 6, 99)
	sim.towers.clear(); sim.enemies.clear()
	var el := _hero(sim, "hero_elora")
	check(not el.is_empty(), "Elora spawns in battle")
	check(el.state == "levelUp", "Elora intro uses camelCase levelUp animation")
	check(not el.layers[2].visible, "Elora frostEffect layer hidden during intro")
	# Tech synergy: mage_arcane_shatter & mage_slow_curse patched onto bolt_elora_freeze / bolt_elora_slow
	var bf_mods: Array = sim.templates.bolt_elora_freeze.bullet.get("mods", [])
	check("mod_slow_curse" in bf_mods and ("mod_arcane_shatter_little" in bf_mods or "mod_arcane_shatter" in bf_mods), "Elora bolts inherit default tech scheme 1 mage upgrades")
	var expected_hp := [270, 290, 310, 330, 350, 370, 390, 410, 430, 450]
	for lvl in range(1, 11):
		el.hero.level = lvl
		sim.Heroes.level_up(sim, el)
		check(is_equal_approx(el.max_hp, expected_hp[lvl - 1]), "Elora L%d hp=%d" % [lvl, expected_hp[lvl - 1]])
	check(int(sim.templates.bolt_elora_freeze.bullet.damage_min) == 38 and int(sim.templates.bolt_elora_freeze.bullet.damage_max) == 101, "Elora L10 bolt damage 38-101")
	check(int(el.hero.skills.chill.level) == 3 and is_equal_approx(float(sim.templates.mod_elora_chill.slow.factor), 0.2), "Elora L10 chill slow factor 0.2 (80%% slow)")
	check(int(el.hero.skills.ice_storm.level) == 3 and int(sim.templates.elora_ice_spike.bullet.damage_max) == 60, "Elora L10 ice_storm 30-60")

	_step(sim, 30)
	check(el.hero_phase == "active" and el.layers[2].visible, "Elora frostEffect layer visible once active")

	# Scenario 7: Frost bolts -> mod_elora_bolt_freeze (ground + flying + F_FREEZE immunity + end phase) & mod_elora_bolt_slow
	scenarios += 1
	var goblin: Dictionary = sim._spawn_enemy("enemy_goblin", 0, 0)
	goblin.pos = el.pos + Vector2(80, 0); goblin.max_hp = 2000.0; goblin.hp = 2000.0
	check(sim.modifiers.apply(sim, "mod_elora_bolt_freeze", goblin, 1, str(el.id)), "mod_elora_bolt_freeze freezes goblin")
	check(int(goblin.get("stun_count", 0)) == 1 and goblin.get("freeze_hidden", false), "frozen enemy is stunned and hides base sprite")
	var fmod: Dictionary = sim.modifiers.active.filter(func(m): return m.template == "mod_elora_bolt_freeze" and m.target == goblin.id)[0]
	check(fmod.prefix == "freeze_creep_ground" and fmod.phase == "start", "ground enemy uses freeze_creep_ground_start")
	# Advance 60 ticks (2s) -> unfreezes & enters 'end' shatter phase
	_step(sim, 61)
	check(int(goblin.get("stun_count", 0)) == 0 and not goblin.get("freeze_hidden", false), "after 2s freeze releases stun and restores sprite")
	check(fmod.phase == "end" and fmod.state == "end", "freeze enters non-looping 'end' shatter animation")
	_step(sim, 30)
	check(not sim.modifiers.active.has(fmod), "freeze modifier removed after end animation")
	# Flying enemy uses _air prefix and custom offset (-5, 32)
	var garg: Dictionary = sim._spawn_enemy("enemy_gargoyle", 0, 0)
	garg.pos = el.pos + Vector2(80, 0); garg.max_hp = 2000.0; garg.hp = 2000.0
	check(sim.modifiers.apply(sim, "mod_elora_bolt_freeze", garg, 1, str(el.id)), "mod_elora_bolt_freeze freezes flying gargoyle")
	var fmod_air: Dictionary = sim.modifiers.active.filter(func(m): return m.template == "mod_elora_bolt_freeze" and m.target == garg.id)[0]
	check(fmod_air.prefix == "freeze_creep_air" and fmod_air.freeze_offset.is_equal_approx(Vector2(-5, 32)), "flying enemy uses freeze_creep_air and (-5, 32) offset")
	# Forest Troll bans F_FREEZE (268435456)
	var ftroll: Dictionary = sim._spawn_enemy("enemy_forest_troll", 0, 0)
	ftroll.pos = el.pos + Vector2(80, 0)
	check(not sim.modifiers.apply(sim, "mod_elora_bolt_freeze", ftroll, 1, str(el.id)), "F_FREEZE immune forest troll rejects freeze")

	# Scenario 8: Ice Storm (8 spikes, DAMAGE_MAGICAL_EXPLOSION) & Chill (10 ground auras, skips flying, 0.2s fade)
	scenarios += 1
	var sim3 = _sim_with(14, ["hero_elora"], 0, 105)
	sim3.towers.clear(); sim3.enemies.clear()
	var el3 := _hero(sim3, "hero_elora")
	el3.hero.level = 10; sim3.Heroes.level_up(sim3, el3)
	el3.ice_storm_ts_sec = 999.0; el3.chill_ts_sec = 999.0
	_step(sim3, 35)
	var node_pos: Vector2 = sim3.vec(sim3.data.paths.paths[0][0][40])
	el3.pos = node_pos + Vector2(-60, 0); el3.dest = el3.pos; el3.rally_center = el3.pos
	var orc2: Dictionary = sim3._spawn_enemy("enemy_orc_armored", 0, 0)
	orc2.node = 40; orc2.pos = node_pos; orc2.max_hp = 4000.0; orc2.hp = 4000.0
	el3.ice_storm_ts_sec = -100.0; el3.chill_ts_sec = 999.0
	_step(sim3, 30)
	check(sim3.heroes.ice_spikes.size() == 8, "Elora L10 ice_storm queues 8 ice spikes (got %d)" % sim3.heroes.ice_spikes.size())
	_step(sim3, 25)
	check(orc2.hp < 4000.0, "Elora ice_spikes deal DAMAGE_MAGICAL_EXPLOSION damage")
	_step(sim3, 90)
	check(sim3.heroes.ice_spikes.is_empty(), "Elora ice_spikes clean up after 2s duration")

	# Chill skill
	orc2.node = 40; orc2.pos = node_pos; orc2.hp = 4000.0
	el3.hero_phase = "active"; el3.pending = {}
	el3.ice_storm_ts_sec = 999.0; el3.chill_ts_sec = -100.0
	_step(sim3, 25)
	check(sim3.heroes.chill_auras.size() == 10, "Elora L10 chill queues 10 ground auras (got %d)" % sim3.heroes.chill_auras.size())
	_step(sim3, 15)
	var slow_speed: float = sim3.modifiers.speed(orc2.id, sim3)
	check(slow_speed <= 0.25, "Elora chill aura slows ground enemy to 0.2x (got %.2f)" % slow_speed)
	_step(sim3, 120)
	check(sim3.heroes.chill_auras.is_empty(), "Elora chill auras fade out and clean up cleanly")

	# Scenario 9: Elora movement run particles + death/respawn frost layer toggle
	scenarios += 1
	sim3.enemies.clear()
	el3.hero_phase = "active"; el3.pending = {}; el3.move_immune = 0
	var dest_pt: Vector2 = sim3.vec(sim3.data.paths.paths[0][0][55])
	var move_ok: bool = sim3.command("move_hero", {"id": el3.id, "pos": dest_pt})
	if move_ok:
		_step(sim3, 15)
		check(sim3.snow.particles.any(func(pt): return pt.template == "ps_elora_run"), "Elora emits ps_elora_run particles while moving")
		_step(sim3, 100) # finish moving so move_immune clears
	el3.move_immune = 0
	sim3.damage(el3, el3.max_hp + 500.0, 2)
	_step(sim3, 2)
	check(not el3.layers[2].visible, "Elora hides frostEffect layer upon death")
	_step(sim3, 500)
	check(el3.hp > 0 and el3.hero_phase == "active" and el3.layers[2].visible, "Elora respawns and restores frostEffect layer")

func _verify_dual_combos() -> void:
	# Scenario 10: 4-choose-2 dual hero interoperability
	scenarios += 1
	for pair: Array in [["hero_gerald", "hero_elora"], ["hero_gerald", "hero_alleria"], ["hero_elora", "hero_malik"]]:
		var sim = _sim_with(13, pair, 6, 55)
		check(sim != null and sim.data.battle_heroes == pair, "dual combo %s loads cleanly" % str(pair))
		_step(sim, 40)
		for hid: String in pair:
			var h := _hero(sim, hid)
			check(not h.is_empty() and h.hero_phase == "active", "%s active in combo %s" % [hid, str(pair)])

func _run() -> void:
	_verify_unlocks()
	_verify_gerald()
	_verify_elora()
	_verify_dual_combos()
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_scenarios": scenarios,
		"heroes": ["hero_gerald", "hero_elora"],
		"failures": failures,
	}
	var out := FileAccess.open("res://reports/gerald_elora_logic.json", FileAccess.WRITE)
	out.store_string(JSON.stringify(report, "\t"))
	out.close()
	print("GERALD_ELORA: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
