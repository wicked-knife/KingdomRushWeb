extends SceneTree

const Levels = preload("res://scripts/services/campaign_levels.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Difficulty = preload("res://scripts/battle/dove_difficulty.gd")
const Report = preload("res://tests/report_writer.gd")
const Fixture = preload("res://tests/slot_fixture.gd")

var checks := 0
var failures: Array[String] = []
var first_diff := {}

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)

func approx_equal(actual: Variant, expected: Variant, tol: float = 1e-6) -> bool:
	if actual == null and expected == null: return true
	if (actual is int or actual is float) and (expected is int or expected is float):
		return absf(float(actual) - float(expected)) <= tol
	return actual == expected

func compare_field(label: String, actual: Variant, expected: Variant) -> void:
	var ok := approx_equal(actual, expected)
	if not ok and first_diff.is_empty():
		first_diff = {"field": label, "expected": expected, "actual": actual}
	check(ok, "%s expected=%s actual=%s" % [label, str(expected), str(actual)])

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var reference: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/dove_difficulty_source.json"))
	check(not reference.is_empty() and reference.get("source") == Levels.catalog().source, "difficulty fixture matches current Dove catalog")

	# 1. Catalog availability: all 12 levels x 3 modes x 4 difficulties; reject 0 and 5.
	var supported_combos := 0
	for id: int in Levels.ids():
		for mode in [1, 2, 3]:
			for diff in [1, 2, 3, 4]:
				var ok := Levels.supports(id, mode, diff)
				if ok: supported_combos += 1
				check(ok, "supports level %d mode %d diff %d" % [id, mode, diff])
			check(not Levels.supports(id, mode, 0) and not Levels.supports(id, mode, 5), "rejects out-of-range difficulties for level %d mode %d" % [id, mode])
	check(supported_combos == Levels.ids().size() * 12 and supported_combos >= 192, "all registered levels x 3 modes x 4 difficulties supported (%d)" % supported_combos)
	check(not Levels.supports(15, 1, 2), "level 15 remains preview")

	# Verify loader itself honors all 4 difficulties on level 1 and rejects invalid ones.
	for diff in [1, 2, 3, 4]:
		var loaded := Levels.load_definition(1, 1, diff)
		check(not loaded.is_empty() and int(loaded.level.difficulty) == diff, "loader sets difficulty %d on level 1" % diff)
	check(Levels.load_definition(1, 1, 0).is_empty() and Levels.load_definition(1, 1, 5).is_empty(), "loader rejects out-of-range difficulties")

	# Cache one raw definition per reference level so assets are loaded once.
	var ref_levels: Array = reference.levels
	var cached_defs := {}
	for id_variant in ref_levels:
		var id := int(id_variant)
		cached_defs[id] = Levels.load_definition(id, 1, 2)
		check(not cached_defs[id].is_empty(), "cached load level %d" % id)

	# 2. Full template comparison against Dove all/difficulty.lua across 4 difficulties.
	var template_rows := 0
	for diff in [1, 2, 3, 4]:
		var expected_all: Dictionary = reference.difficulties[str(diff)]
		var compared := {}
		for id_variant in ref_levels:
			var id := int(id_variant)
			var def: Dictionary = cached_defs[id].duplicate(true)
			def.level.difficulty = diff
			var sim := Sim.new(def, 7)
			check(is_equal_approx(float(sim.data.rules.enemy_hp_factor), 1.0) and is_equal_approx(float(sim.data.rules.enemy_speed_factor), 1.0) and is_equal_approx(float(sim.data.rules.enemy_gold_factor), 1.0), "rules factors normalized after template patch")
			for name: String in sim.templates:
				if compared.has(name) or not expected_all.has(name): continue
				compared[name] = true
				template_rows += 1
				var t: Dictionary = sim.templates[name]
				var exp: Dictionary = expected_all[name]
				var prefix := "d%d/%s" % [diff, name]
				if exp.has("enemy"):
					compare_field(prefix + ".enemy.gold", t.enemy.gold, exp.enemy.gold)
					compare_field(prefix + ".enemy.lives_cost", t.enemy.lives_cost, exp.enemy.lives_cost)
				if exp.has("health"):
					compare_field(prefix + ".health.hp_max", t.health.hp_max, exp.health.hp_max)
					compare_field(prefix + ".health.armor", t.health.armor, exp.health.armor)
					compare_field(prefix + ".health.magic_armor", t.health.magic_armor, exp.health.magic_armor)
					compare_field(prefix + ".health.instakill_resistance", t.health.get("instakill_resistance", 0.0), exp.health.instakill_resistance)
				if exp.has("motion"):
					compare_field(prefix + ".motion.max_speed", t.motion.max_speed, exp.motion.max_speed)
					if exp.motion.has("speed_limit"):
						compare_field(prefix + ".motion.speed_limit", t.motion.get("speed_limit"), exp.motion.speed_limit)
				if exp.has("death_spawns"):
					compare_field(prefix + ".death_spawns.quantity", t.death_spawns.quantity, exp.death_spawns.quantity)
				if exp.has("melee"):
					for i in range(exp.melee.size()):
						for k: String in ["damage_min", "damage_max", "cooldown"]:
							if exp.melee[i].has(k):
								compare_field("%s.melee[%d].%s" % [prefix, i, k], t.melee.attacks[i].get(k), exp.melee[i][k])
				if exp.has("ranged"):
					if exp.ranged.has("cooldown"):
						compare_field(prefix + ".ranged.cooldown", t.ranged.get("cooldown"), exp.ranged.cooldown)
					for i in range(exp.ranged.attacks.size()):
						if exp.ranged.attacks[i].has("cooldown"):
							compare_field("%s.ranged.attacks[%d].cooldown" % [prefix, i], t.ranged.attacks[i].get("cooldown"), exp.ranged.attacks[i].cooldown)
				if exp.has("timed_attacks"):
					for i in range(exp.timed_attacks.size()):
						for k: String in ["cooldown", "min_cooldown", "max_cooldown", "max_count", "damage_min", "damage_max", "max_clones", "max_per_cast"]:
							if exp.timed_attacks[i].has(k):
								compare_field("%s.timed_attacks[%d].%s" % [prefix, i, k], t.timed_attacks.list[i].get(k), exp.timed_attacks[i][k])
				if exp.has("power_block_duration"):
					compare_field(prefix + ".power_block_duration", t.get("power_block_duration"), exp.power_block_duration)
				if exp.has("tower"):
					compare_field(prefix + ".tower.price", t.tower.price, exp.tower.price)
				if exp.has("arcane_upper_damage"):
					for i in range(3):
						compare_field("%s.arcane_upper_damage[%d]" % [prefix, i], t.powers.disintegrate.upper_damage[i], exp.arcane_upper_damage[i])
				if exp.has("aura"):
					for k: String in ["damage_min", "damage_max"]:
						if exp.aura.has(k): compare_field(prefix + ".aura." + k, t.aura.get(k), exp.aura[k])
				if exp.has("modifier"):
					compare_field(prefix + ".modifier.duration", t.modifier.get("duration"), exp.modifier.duration)
				if exp.has("bullet"):
					for k: String in ["damage_min", "damage_max"]:
						if exp.bullet.has(k): compare_field(prefix + ".bullet." + k, t.bullet.get(k), exp.bullet[k])
		check(compared.size() == expected_all.size(), "diff %d compared all %d reference templates (got %d)" % [diff, expected_all.size(), compared.size()])

	# 3. Verify stacking order: DI:patch_templates() then UP:patch_templates(6) on Veteran (3) and Impossible (4).
	var max_slot := {"upgrade_list_id": "1", "upgrades": {"archers": 6, "barracks": 6, "mages": 6, "engineers": 6, "rain": 6, "reinforcements": 6}, "seen": {}, "locked_towers": [], "heroes": {"selected": []}}
	for diff in [3, 4]:
		var expected_prices: Dictionary = reference.veteran_with_max_upgrades[str(diff)]
		var checked_towers := {}
		for id_variant in ref_levels:
			var id := int(id_variant)
			var def: Dictionary = cached_defs[id].duplicate(true)
			def.level.difficulty = diff
			var setup := BattleSetup.create(def, max_slot)
			var sim := Sim.new(setup, 7)
			for name: String in sim.templates:
				if checked_towers.has(name) or not expected_prices.has(name): continue
				checked_towers[name] = true
				compare_field("stack_d%d/%s.price" % [diff, name], sim.templates[name].tower.price, expected_prices[name])
		check(checked_towers.size() == expected_prices.size(), "diff %d max upgrades compared all %d towers" % [diff, expected_prices.size()])

	# 4. Runtime mechanics across difficulties:
	#    (a) Impossible instakill_resistance on high-HP enemies (enemy_lava_elemental base HP=2500 -> 5000 HP).
	var def11_n: Dictionary = cached_defs[11].duplicate(true); def11_n.level.difficulty = 2
	var sim_normal11 := Sim.new(def11_n, 1)
	var lava_n := sim_normal11._spawn_enemy("enemy_lava_elemental", 0, 0, "test")
	check(int(lava_n.max_hp) == 4125, "normal lava elemental hp is 4125")
	sim_normal11.damage(lava_n, lava_n.max_hp, 4096)
	check(lava_n.hp <= 0, "normal lava elemental has no instakill resistance")

	var def11_i: Dictionary = cached_defs[11].duplicate(true); def11_i.level.difficulty = 4
	var sim_imp11 := Sim.new(def11_i, 1)
	var lava_i := sim_imp11._spawn_enemy("enemy_lava_elemental", 0, 0, "test")
	var expected_resist := 1.0 - (2000.0 + 500.0 * exp(-500.0 / 2000.0)) / 2500.0
	check(int(lava_i.max_hp) == 5000, "impossible lava elemental hp is 5000")
	check(is_equal_approx(float(sim_imp11.templates.enemy_lava_elemental.health.instakill_resistance), expected_resist), "impossible lava elemental instakill resistance matches formula")
	var dealt := sim_imp11.damage(lava_i, lava_i.max_hp, 4096)
	check(lava_i.hp > 0 and is_equal_approx(dealt, 5000.0 * (1.0 - expected_resist)), "impossible instakill damage reduced by instakill_resistance")

	#    (b) Veznan array hp_max PT() behavior across all 4 difficulties (Veteran 3 picks index 3 = 11666).
	var veznan_expected := {1: 6666, 2: 7999, 3: 11666, 4: 11666}
	for diff in [1, 2, 3, 4]:
		var def12: Dictionary = cached_defs[12].duplicate(true); def12.level.difficulty = diff
		var sim12 := Sim.new(def12, 1)
		var v := sim12._spawn_enemy("eb_veznan", 0, 0, "test")
		check(int(v.max_hp) == veznan_expected[diff], "veznan hp at diff %d is %d (got %d)" % [diff, veznan_expected[diff], int(v.max_hp)])

	#    (c) Runtime scalar max_count consumption for spider, chieftain, demon mage (no array-index crash).
	for diff in [1, 2, 3, 4]:
		var def5: Dictionary = cached_defs[5].duplicate(true); def5.level.difficulty = diff
		var sim5 := Sim.new(def5, 1)
		var sp := sim5._spawn_enemy("enemy_spider_big", 0, 0, "test")
		sim5.tick = int(sp.egg_at) + 1
		sim5.Spider.lay(sim5, sp)
		check(sp.eggs_laid == 1 and int(sim5.templates.enemy_spider_big.timed_attacks.list[0].max_count) == (4 if diff >= 3 else 3), "spider max_count scalar works at diff %d" % diff)

		var def8: Dictionary = cached_defs[8].duplicate(true); def8.level.difficulty = diff
		var sim8 := Sim.new(def8, 1)
		var ch := sim8._spawn_enemy("enemy_troll_chieftain", 0, 0, "test")
		var tr := sim8._spawn_enemy("enemy_troll", 0, 0, "test")
		tr.pos = ch.pos
		sim8.tick = 1000
		check(sim8.Behaviors.Chieftain.step(sim8, ch, sim8.templates.enemy_troll_chieftain), "chieftain starts rage at diff %d" % diff)
		sim8.tick = int(ch.rage_job.at)
		sim8.Behaviors.Chieftain.step(sim8, ch, sim8.templates.enemy_troll_chieftain)
		check(ch.rage_job.hit and int(sim8.templates.enemy_troll_chieftain.timed_attacks.list[0].max_count) == (4 if diff >= 3 else 3), "chieftain applies rage with scalar max_count at diff %d" % diff)

		var def10: Dictionary = cached_defs[10].duplicate(true); def10.level.difficulty = diff
		var sim10 := Sim.new(def10, 1)
		var dm := sim10._spawn_enemy("enemy_demon_mage", 0, 0, "test")
		var dn := sim10._spawn_enemy("enemy_demon", 0, 0, "test")
		dn.pos = dm.pos
		sim10.tick = 1000
		check(sim10.Behaviors.Wasteland.enemy_step(sim10, dm, sim10.templates.enemy_demon_mage), "demon mage starts shield at diff %d" % diff)
		sim10.tick = int(dm.shield_job.fire)
		sim10.Behaviors.Wasteland.enemy_step(sim10, dm, sim10.templates.enemy_demon_mage)
		check(dm.shield_job.fired and int(sim10.templates.enemy_demon_mage.timed_attacks.list[0].max_count) == (5 if diff >= 3 else 4), "demon mage applies shield with scalar max_count at diff %d" % diff)

	#    (d) Malik XP multiplier across all 4 difficulties.
	var malik_slot := {"upgrade_list_id": "1", "upgrades": {}, "seen": {}, "locked_towers": [], "heroes": {"selected": ["hero_malik"]}}
	var def4_base := Levels.load_definition(4, 1, 2)
	for diff in [1, 2, 3, 4]:
		var def4: Dictionary = def4_base.duplicate(true); def4.level.difficulty = diff
		var setup_m := BattleSetup.create(def4, malik_slot)
		var sim_m := Sim.new(setup_m, 1)
		var hero_units := sim_m.soldiers.filter(func(s): return s.has("hero"))
		check(hero_units.size() == 1, "malik spawns at diff %d" % diff)
		var h: Dictionary = hero_units[0]
		var before_xp := float(h.hero.xp)
		h.hero.xp_queued = 100.0
		sim_m.heroes.update_xp(sim_m, h)
		var expected_gain := floorf(100.0 * float(reference.hero_xp_gain_per_difficulty_mode[diff - 1]) * 0.1 * 4.0 + 0.5)
		check(is_equal_approx(float(h.hero.xp) - before_xp, expected_gain), "malik xp gain at diff %d expected=%s actual=%s" % [diff, str(expected_gain), str(float(h.hero.xp) - before_xp)])

	#    (e) Repeated reset isolation (Veteran gold_factor_tower=1.05 must not compound on reset).
	var def1_v: Dictionary = cached_defs[1].duplicate(true); def1_v.level.difficulty = 3
	var sim_vet := Sim.new(def1_v, 1)
	var price_first := int(sim_vet.templates.tower_archer_1.tower.price)
	sim_vet.reset(2)
	var price_second := int(sim_vet.templates.tower_archer_1.tower.price)
	check(price_first == 73 and price_second == 73, "veteran archer price 73 does not compound on reset (got %d / %d)" % [price_first, price_second])

	#    (f) Veteran armor and gold in actual combat simulation.
	var gob_v := sim_vet._spawn_enemy("enemy_goblin", 0, 0, "test")
	check(is_equal_approx(float(sim_vet.templates.enemy_goblin.health.armor), 0.1 / 1.1), "veteran goblin armor is 0.1/1.1")
	var gold_before := sim_vet.gold
	sim_vet.damage(gob_v, gob_v.max_hp, 1)
	check(sim_vet.gold - gold_before == 2, "veteran goblin kill rewards floor(3*0.9)=2 gold (got %d)" % (sim_vet.gold - gold_before))

	# 5. Save slot difficulty persistence, backward compatibility, validation, and highest stamp retention.
	var save_dir := ProjectSettings.globalize_path("user://test_difficulty_verify")
	DirAccess.make_dir_recursive_absolute(save_dir)
	var save_path := save_dir + "/slot_1.json"
	for suffix in ["", ".bak", ".tmp"]:
		if FileAccess.file_exists(save_path + suffix): DirAccess.remove_absolute(save_path + suffix)
	var p := Progress.new()
	p.initialize(save_path)
	check(not p.data.has("difficulty") and p.difficulty() == 2, "legacy/new slot without difficulty defaults to normal (2)")
	check(p.cycle_difficulty() == 3 and p.difficulty() == 3, "cycle 2 -> 3")
	check(p.cycle_difficulty() == 4 and p.difficulty() == 4, "cycle 3 -> 4")
	check(p.cycle_difficulty() == 1 and p.difficulty() == 1, "cycle 4 -> 1")
	check(p.cycle_difficulty() == 2 and p.difficulty() == 2, "cycle 1 -> 2")
	check(p.set_difficulty(4), "set difficulty to 4")
	check(not p.set_difficulty(0) and not p.set_difficulty(5), "reject out-of-range set_difficulty")
	var reloaded := Progress.new()
	reloaded.initialize(save_path)
	check(reloaded.difficulty() == 4, "difficulty persists across reload")

	# Highest difficulty stamp retention
	Fixture.complete(reloaded, {"generation": 1, "level_id": 1, "mode": 1, "difficulty": 4, "result": "victory", "lives": 20})
	check(int(reloaded.record(1)[1]) == 4, "impossible victory records stamp 4")
	Fixture.complete(reloaded, {"generation": 1, "level_id": 1, "mode": 1, "difficulty": 1, "result": "victory", "lives": 20})
	check(int(reloaded.record(1)[1]) == 4, "lower difficulty replay preserves highest stamp 4")

	# Validation rejects malformed difficulty values
	var raw_valid := reloaded.data.duplicate(true)
	for bad_value in [0, 5, 2.5, "3", null]:
		var bad := raw_valid.duplicate(true)
		bad["difficulty"] = bad_value
		check(not Progress.valid(bad), "Progress.valid rejects malformed difficulty: " + str(bad_value))
	for suffix in ["", ".bak", ".tmp"]:
		if FileAccess.file_exists(save_path + suffix): DirAccess.remove_absolute(save_path + suffix)
	DirAccess.remove_absolute(save_dir)

	var source_hashes := {}
	for path: String in [
		"data/campaign_content.json",
		"data/difficulty/definition.json",
		"scripts/battle/dove_difficulty.gd",
		"scripts/services/campaign_levels.gd",
		"scripts/services/campaign_progress.gd",
		"scripts/battle/level01_sim.gd",
		"tests/fixtures/dove_difficulty_source.json",
		"tests/verify_difficulty.gd",
	]:
		source_hashes[path] = FileAccess.get_sha256("res://" + path)

	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"supported_combinations": supported_combos,
		"template_rows_compared": template_rows,
		"first_difference": first_diff,
		"failures": failures,
		"source_hashes": source_hashes,
	}
	Report.json_file(ProjectSettings.globalize_path("res://reports/difficulty_logic.json"), report)
	print(JSON.stringify({"passed": report.passed, "checks": checks, "template_rows_compared": template_rows, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
