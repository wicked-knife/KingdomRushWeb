extends SceneTree
## Focused regression verification for barrack & soldier parity with KingdomRushDove:
## P0: universal stun, rally move immunity/F_ALL ban, rally cleanup/taunt, upgrade_garrison,
##     Elf targeting/hire non-disruption, Elemental dead-upgrade safety;
## P1: Paladin/AdvancedBarrack damage bonuses/source_id/blocker/shield stacking,
##     UnitInfo shared_cooldown/ranged damage_inc/damage_factor, blocked barrack door close;
## P2 (Optional A+B): dead_lifetime corpse + final 0.4s fade, non-sim.rng idle_flip.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Battle = preload("res://scripts/battle/battle_view.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const UnitInfo = preload("res://scripts/battle/dove_unit_info.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const App = preload("res://scenes/app_root.tscn")

var checks := 0
var failures: Array[String] = []
var scenarios := 0

func _init() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("BARRACK_PARITY FAIL: " + label)

func _sim(level_id: int, seed_value: int = 42, heroes: Array = []) -> Sim:
	var def := Levels.load_definition(level_id)
	if not heroes.is_empty():
		var slot := {
			"schema_version": 3,
			"last_generation": "kr1",
			"levels": {"kr1": {1: {"stars": 3, 1: 2}}},
			"upgrades": {"kr1": {"list_id": "1", "levels": {"archers": 0, "barracks": 0, "mages": 0, "engineers": 0, "rain": 0, "reinforcements": 0}}},
			"heroes": {"selected": heroes},
			"seen": {},
			"locked_towers": [],
		}
		def = BattleSetup.create(def, slot)
	var sim := Sim.new(def, seed_value)
	sim.notices.clear()
	sim.alerts.clear()
	return sim

func _steps(sim: Sim, count: int) -> void:
	for _i in range(count):
		sim.step()

func _build_barrack(sim: Sim, site: String, target_template: String) -> Dictionary:
	sim.gold = 10000
	var tower: Dictionary = sim.tower_by_id(site)
	if tower.type == "":
		sim.command("build", {"id": site, "type": "barrack"})
		tower = sim.tower_by_id(site)
		_steps(sim, maxi(0, int(tower.ready) - sim.tick) + 1)
	var chain: Array[String] = []
	match target_template:
		"tower_barrack_1": chain = []
		"tower_barrack_2": chain = ["tower_barrack_2"]
		"tower_barrack_3": chain = ["tower_barrack_2", "tower_barrack_3"]
		"tower_paladin": chain = ["tower_barrack_2", "tower_barrack_3", "tower_paladin"]
		"tower_barbarian": chain = ["tower_barrack_2", "tower_barrack_3", "tower_barbarian"]
	for nxt: String in chain:
		sim.command("upgrade", {"id": site, "upgrade_to": nxt})
	return sim.tower_by_id(site)

func _run() -> void:
	create_timer(90).timeout.connect(func(): push_error("BARRACK_PARITY TIMEOUT"); quit(1))
	var native := DisplayServer.get_name() != "headless"

	# 1. P0 #1: Base barrack soldiers, Elves, and Reinforcements obey stun_count > 0
	scenarios += 1
	var sim1 := _sim(5, 11)
	sim1.towers.clear(); sim1.enemies.clear(); sim1.soldiers.clear()
	for soldier_type: String in ["soldier_militia", "soldier_footmen", "soldier_knight", "soldier_elf", "re_farmer"]:
		var s: Dictionary = sim1._soldier(soldier_type, "", 0, Vector2(300, 300), Vector2(420, 300))
		if soldier_type == "soldier_elf":
			s.powers = {"bleed": 0, "cripple": 0}; s.ranged_at = 0; s.ranged_until = 0
		s.rallying = true; s.rally_protected = true
		s.stun_count = 1
		var start_pos: Vector2 = s.pos
		sim1._soldier_step(s)
		check(s.pos == start_pos and s.state == "idle" and not s.rallying and not s.get("rally_protected", false),
			"%s freezes on stun and exits rally" % soldier_type)
		# Also verify stunned soldier at melee slot cannot attack an enemy
		var e: Dictionary = sim1._spawn_enemy("enemy_goblin", 0, 0)
		e.pos = Vector2(300, 300); e.hp = 500.0; e.max_hp = 500.0
		s.pos = sim1.melee_slot(s, e); s.target = e.id; e.blockers = [s.id]; e.blocker = s.id; s.attack_at = sim1.tick
		sim1._soldier_step(s)
		check(s.pending.is_empty() and is_equal_approx(e.hp, 500.0), "%s cannot attack while stunned" % soldier_type)
		# Unstun restores movement
		s.stun_count = 0; s.target = 0; e.blockers.clear(); e.blocker = 0; s.dest = Vector2(420, 300); s.rallying = true
		sim1._soldier_step(s)
		check(s.pos.x > start_pos.x, "%s resumes movement after stun clears" % soldier_type)
		sim1.soldiers.clear(); sim1.enemies.clear()

	# 2. P0 #2: Rally movement immunity (DAMAGE_ALL_TYPES & ~DAMAGE_POISON) + F_ALL vis.bans
	scenarios += 1
	var sim2 := _sim(6, 22)
	sim2.towers.clear(); sim2.enemies.clear(); sim2.soldiers.clear()
	for stype: String in ["soldier_militia", "soldier_barbarian"]:
		var s2: Dictionary = sim2._soldier(stype, "", 0, Vector2(200, 350), Vector2(460, 350))
		s2.dest = Vector2(460, 350); s2.rallying = true
		sim2.step()
		check(bool(s2.get("rally_protected", false)), "%s activates rally_protected while walking" % stype)
		var hp0: float = s2.hp
		check(sim2.damage(s2, 40.0, 2) == 0.0, "%s immune to physical damage while rallying" % stype)
		check(sim2.damage(s2, 40.0, 4) == 0.0, "%s immune to magical damage while rallying" % stype)
		check(sim2.damage(s2, 100.0, 4096) == 0.0, "%s immune to instakill while rallying" % stype)
		check(sim2.damage(s2, 100.0, 16384) == 0.0, "%s immune to eat while rallying" % stype)
		check(is_equal_approx(s2.hp, hp0), "%s HP untouched by blocked damage types during rally" % stype)
		check(sim2.damage(s2, 10.0, 65536) > 0.0 and s2.hp < hp0, "%s still takes poison damage during rally" % stype)
		check(Targets.soldiers(sim2, s2.pos, {"max_range": 200, "vis_flags": 2}).is_empty(),
			"%s untargetable by enemy ranged attacks during rally" % stype)
		# Stun during rally clears rally_protected and rallying (including Barbarian!)
		s2.stun_count = 1
		sim2.step()
		check(not s2.rallying and not bool(s2.get("rally_protected", false)),
			"%s exits rally and loses protection on stun" % stype)
		check(not Targets.soldiers(sim2, s2.pos, {"max_range": 200, "vis_flags": 2}).is_empty(),
			"%s targetable again after stun exits rally" % stype)
		check(sim2.damage(s2, 10.0, 2) > 0.0, "%s takes physical damage after rally exits" % stype)
		sim2.soldiers.clear()

	# 3. P0 #3: command("rally") cleans dirty states & suppresses taunt when all soldiers dead
	scenarios += 1
	var sim3 := _sim(6, 33)
	var sounds3: Array[String] = []
	sim3.event.connect(func(kind: String, payload: Dictionary):
		if kind == "sound": sounds3.append(str(payload.get("id", ""))))
	var pal_tower := _build_barrack(sim3, "1", "tower_paladin")
	_steps(sim3, 30)
	var pals: Array = sim3.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)
	check(pals.size() == 3, "paladin barrack spawns 3 soldiers")
	pals[0].healing_cast = {"started": sim3.tick, "at": sim3.tick + 10, "end": sim3.tick + 20, "hit": false}
	pals[0].melee_end = sim3.tick + 25
	sounds3.clear()
	check(sim3.command("rally", {"id": "1", "pos": pal_tower.rally}), "rally with alive paladins succeeds")
	check(pals[0].healing_cast.is_empty() and int(pals[0].melee_end) == 0,
		"rally clears Paladin healing_cast and melee_end")
	check(sounds3.has("BarrackPaladinTaunt") or sounds3.has("BarrackTaunt"), "rally with alive paladins emits taunt (got %s)" % str(sounds3))
	# Kill all paladins (after clearing rally immunity) -> rally must NOT emit taunt
	for p: Dictionary in pals:
		p.rallying = false; p.rally_protected = false
		sim3.damage(p, 99999.0, 1)
		check(p.hp <= 0, "paladin killed before dead-barrack rally test")
	sounds3.clear()
	check(sim3.command("rally", {"id": "1", "pos": pal_tower.rally}), "rally with all soldiers dead still updates rally")
	check(sounds3.is_empty(), "rally with all soldiers dead emits no taunt sound (got %s)" % str(sounds3))

	# 4. P0 #4: Upgrade barrack_3 -> barbarian (immediate insert, same-tick power, inherited melee_ts, mod release) & -> paladin (43-tick period)
	scenarios += 1
	var sim4 := _sim(6, 44, ["hero_gerald"])
	_build_barrack(sim4, "1", "tower_barrack_3")
	_steps(sim4, 30)
	var k0: Dictionary = sim4.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)[0]
	k0.rallying = false; k0.rally_protected = false
	k0.attack_started_at = sim4.tick - 5
	k0.state = "attack"
	check(sim4.modifiers.apply(sim4, "mod_gerald_courage", k0, 1, "test"), "apply courage modifier to knight")
	var old_k0_id: int = int(k0.id)
	check(sim4.modifiers.active.any(func(m): return int(m.target) == old_k0_id), "modifier active on knight before upgrade")
	sim4.gold = 5000
	check(sim4.command("upgrade", {"id": "1", "upgrade_to": "tower_barbarian"}), "upgrade barrack_3 to barbarian")
	check(not sim4.modifiers.active.any(func(m): return int(m.target) == old_k0_id), "upgrade releases old knight modifiers synchronously")
	var barbs: Array = sim4.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)
	check(barbs.size() == 3 and barbs[0].has("combat_template") and barbs[0].has("power_changes"),
		"barbarian replacement initialized immediately on upgrade")
	check(int(barbs[0].melee_ts[0]) == sim4.tick - 5 and barbs[0].state != "attack",
		"barbarian inherits attack_started_at into melee_ts and clears stale attack state")
	check(sim4.command("upgrade_power", {"id": "1", "power": "dual"}),
		"same-tick upgrade_power after barbarian upgrade succeeds without crash")
	# Now test barrack_3 -> paladin period = 43 ticks (melee.cooldown = 1.4333s)
	var sim4p := _sim(6, 45)
	_build_barrack(sim4p, "1", "tower_barrack_3")
	_steps(sim4p, 30)
	var kp: Dictionary = sim4p.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)[0]
	var started_p: int = sim4p.tick - 4
	kp.attack_started_at = started_p
	sim4p.gold = 5000
	check(sim4p.command("upgrade", {"id": "1", "upgrade_to": "tower_paladin"}), "upgrade barrack_3 to paladin")
	var rp: Dictionary = sim4p.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)[0]
	check(int(rp.attack_at) == started_p + 43, "paladin upgrade uses shared melee.cooldown 43 ticks (got %d)" % (int(rp.attack_at) - started_p))

	# 5. P0 #5: Elf ranged targeting skips invalid foremost enemy & hiring does not disrupt blocking elves
	scenarios += 1
	var sim5 := _sim(5, 55)
	sim5.gold = 2000
	check(sim5.command("upgrade", {"id": "5", "upgrade_to": "tower_elf"}), "repair elf camp")
	check(sim5.command("buy_soldier", {"id": "5", "type": "soldier_elf"}), "hire first elf")
	_steps(sim5, 80)
	var elf1: Dictionary = sim5.soldiers.filter(func(s): return s.template == "soldier_elf")[0]
	elf1.rallying = false; elf1.rally_protected = false; elf1.ranged_at = sim5.tick; elf1.ranged_until = 0
	var invalid_e: Dictionary = sim5._spawn_enemy("enemy_goblin", 0, 0)
	var valid_e: Dictionary = sim5._spawn_enemy("enemy_goblin", 0, 0)
	invalid_e.pos = elf1.pos + Vector2(60, 0); invalid_e.progress = 100.0
	invalid_e.vis = {"flags": 0, "bans": 2} # F_RANGED banned
	valid_e.pos = elf1.pos + Vector2(90, 0); valid_e.progress = 5.0
	sim5._soldier_step(elf1)
	check(elf1.pending.get("ranged", false) and int(elf1.pending.target) == int(valid_e.id),
		"elf skips invalid foremost enemy and targets valid enemy in range")
	# Engage valid_e in melee, hire 2nd elf -> elf1 must NOT get rally_pending or lose blocker
	elf1.pending = {}; elf1.ranged_at = sim5.tick + 500; elf1.ranged_until = 0
	elf1.pos = sim5.melee_slot(elf1, valid_e); elf1.target = valid_e.id; valid_e.blockers = [elf1.id]; valid_e.blocker = elf1.id
	check(sim5.command("buy_soldier", {"id": "5", "type": "soldier_elf"}), "hire second elf while first fights")
	check(not elf1.get("rally_pending", false) and int(elf1.target) == int(valid_e.id) and valid_e.blockers.has(elf1.id),
		"hiring new elf does not interrupt existing elf melee block")

	# 6. P0 #6: Sorcerer elemental upgraded while dead does not resurrect corpse
	scenarios += 1
	var sim6 := _sim(9, 66)
	sim6.gold = 5000
	var site6 := "1"
	sim6.command("build", {"id": site6, "type": "mage"})
	_steps(sim6, 40)
	for nxt: String in ["tower_mage_2", "tower_mage_3", "tower_sorcerer"]:
		sim6.command("upgrade", {"id": site6, "upgrade_to": nxt})
	check(sim6.command("upgrade_power", {"id": site6, "power": "elemental"}), "summon rank 1 elemental")
	_steps(sim6, 5)
	var elem: Dictionary = sim6.soldiers.filter(func(s): return s.template == "soldier_elemental")[0]
	sim6.damage(elem, 99999.0, 1)
	check(elem.hp <= 0 and elem.state == "death", "elemental is dead")
	check(sim6.command("upgrade_power", {"id": site6, "power": "elemental"}), "upgrade elemental while dead")
	check(elem.hp <= 0 and elem.state == "death", "upgrading elemental while dead does NOT resurrect corpse")
	_steps(sim6, 305)
	var elem2_list: Array = sim6.soldiers.filter(func(s): return s.template == "soldier_elemental" and s.hp > 0)
	check(elem2_list.size() == 1 and elem2_list[0].id != elem.id and is_equal_approx(elem2_list[0].max_hp, 700.0),
		"new elemental respawns cleanly at rank 2 after dead_lifetime")

	# 7. P1 #7: Paladin & AdvancedBarrack courage damage bonus, shield stacking, source_id reflection, blocker check
	scenarios += 1
	var sim7 := _sim(6, 77, ["hero_gerald"])
	_build_barrack(sim7, "1", "tower_paladin")
	_steps(sim7, 30)
	var pal7: Dictionary = sim7.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)[0]
	pal7.rallying = false; pal7.rally_protected = false
	var base_armor: float = float(pal7.armor)
	sim7.modifiers.apply(sim7, "mod_gerald_courage", pal7, 3, "gerald")
	check(is_equal_approx(float(pal7.armor), base_armor + 0.15), "courage adds +0.15 armor to paladin")
	check(sim7.command("upgrade_power", {"id": "1", "power": "shield"}), "upgrade paladin shield while courage active")
	check(is_equal_approx(float(pal7.armor), base_armor + 0.15 + 0.15),
		"paladin shield stacks incrementally without overwriting courage armor (got %.3f)" % float(pal7.armor))
	# Verify paladin melee applies courage +16 bonus AND reflects spiked_armor via source_id
	var dummy: Dictionary = sim7._spawn_enemy("enemy_goblin", 0, 0)
	dummy.hp = 1000.0; dummy.max_hp = 1000.0; dummy.pos = pal7.pos + Vector2(20, 0)
	sim7.templates[dummy.template].health.spiked_armor = 0.25
	pal7.target = dummy.id; dummy.blockers = [pal7.id]; dummy.blocker = pal7.id
	pal7.pending = {"at": sim7.tick, "attack": 0}; pal7.melee_end = sim7.tick + 10; pal7.attack_at = sim7.tick + 40
	sim7.upgrades.reflected.clear()
	sim7.Behaviors.Paladin.melee(sim7, pal7, dummy, sim7.templates.soldier_paladin)
	var dealt_pal: float = 1000.0 - dummy.hp
	check(dealt_pal >= 28.0 and dealt_pal <= 34.0, "paladin melee includes courage +16 bonus (dealt %.1f)" % dealt_pal)
	check(sim7.upgrades.reflected.size() == 1 and int(sim7.upgrades.reflected[0].target) == int(pal7.id),
		"paladin melee passes source_id for spiked_armor reflection")
	# Blocker check: if paladin is no longer in target.blockers, single melee does not deal damage
	var hp_before_unblocked: float = dummy.hp
	dummy.blockers.clear(); dummy.blocker = 0
	pal7.pending = {"at": sim7.tick, "attack": 0}
	sim7.Behaviors.Paladin.melee(sim7, pal7, dummy, sim7.templates.soldier_paladin)
	check(is_equal_approx(dummy.hp, hp_before_unblocked), "paladin single melee respects target.blockers check")
	# Barbarian melee & twister apply courage +16 bonus
	_build_barrack(sim7, "2", "tower_barbarian")
	_steps(sim7, 30)
	var barb7: Dictionary = sim7.soldiers.filter(func(s): return s.home == "2" and s.hp > 0)[0]
	barb7.rallying = false; barb7.rally_protected = false
	barb7.melee_damage_min_bonus = 16.0; barb7.melee_damage_max_bonus = 16.0
	var bdummy: Dictionary = sim7._spawn_enemy("enemy_goblin", 0, 0)
	bdummy.hp = 1000.0; bdummy.max_hp = 1000.0; bdummy.pos = barb7.pos + Vector2(18, 0)
	sim7.templates[bdummy.template].health.spiked_armor = 0.0
	barb7.target = bdummy.id; bdummy.blockers = [barb7.id]; bdummy.blocker = barb7.id
	barb7.advanced_job = {"kind": "melee", "target": bdummy.id, "entity": bdummy, "index": 0, "started": sim7.tick, "hit_at": sim7.tick, "end_at": sim7.tick + 10, "hit": false}
	sim7.Behaviors.AdvancedBarrack._job(sim7, barb7, barb7.combat_template)
	var dealt_barb: float = 1000.0 - bdummy.hp
	check(dealt_barb >= 32.0 and dealt_barb <= 40.0, "barbarian melee includes courage +16 bonus (dealt %.1f)" % dealt_barb)
	barb7.advanced_job = {}; sim7.enemies.clear(); barb7.target = 0

	# 8. P1 #8: UnitInfo shared_cooldown, barbarian throwing damage_inc, and damage_factor
	scenarios += 1
	var snap_pal: Dictionary = UnitInfo.snapshot(pal7, sim7.templates, {})
	check(is_equal_approx(float(snap_pal.cooldown), 1.4333333333333),
		"UnitInfo shows paladin shared melee.cooldown (got %.4f)" % float(snap_pal.cooldown))
	var snap_barb0: Dictionary = UnitInfo.snapshot(barb7, sim7.templates, {})
	check(is_equal_approx(float(snap_barb0.cooldown), 1.3666666666667),
		"UnitInfo shows barbarian shared melee.cooldown (got %.4f)" % float(snap_barb0.cooldown))
	for lvl in range(1, 4):
		sim7.command("upgrade_power", {"id": "2", "power": "throwing"})
		sim7.step()
		var snap_b: Dictionary = UnitInfo.snapshot(barb7, sim7.templates, {})
		check(is_equal_approx(float(snap_b.ranged_damage_min), 24.0 + 10.0 * lvl) and is_equal_approx(float(snap_b.ranged_damage_max), 32.0 + 10.0 * lvl),
			"UnitInfo shows barbarian throwing rank %d damage %d-%d (got %.0f-%.0f)" % [lvl, 24 + 10 * lvl, 32 + 10 * lvl, float(snap_b.ranged_damage_min), float(snap_b.ranged_damage_max)])
	sim7.DamageFactors.change(barb7, sim7.templates.soldier_barbarian, 1.5, false)
	var snap_scaled: Dictionary = UnitInfo.snapshot(barb7, sim7.templates, {})
	check(is_equal_approx(float(snap_scaled.ranged_damage_min), roundf(54.0 * 1.5)),
		"UnitInfo scales ranged damage by damage_factor (got %.1f)" % float(snap_scaled.ranged_damage_min))

	# 9. P1 #9: Blocked barrack tower still closes an open door without spawning new soldiers
	scenarios += 1
	var sim9 := _sim(6, 99)
	var t9 := _build_barrack(sim9, "1", "tower_barrack_1")
	_steps(sim9, 30)
	var first_s: Dictionary = sim9.soldiers.filter(func(s): return s.home == "1" and s.hp > 0)[0]
	sim9.damage(first_s, 9999.0, 1)
	# Force door open right before blocking the tower, with slot ready to respawn
	t9.slots[first_s.slot] = 0
	t9.door_state = "open"; t9.door_at = sim9.tick
	t9.blocked = true
	var alive_before: int = sim9.soldiers.filter(func(s): return s.home == "1" and s.hp > 0).size()
	_steps(sim9, 35)
	var alive_after: int = sim9.soldiers.filter(func(s): return s.home == "1" and s.hp > 0).size()
	check(alive_after == alive_before and t9.door_state == "closed",
		"blocked barrack spawns 0 soldiers and finishes closing door (state=%s)" % str(t9.door_state))

	# 10. P2 Optional A + B: Corpse retention (dead_lifetime) + final 0.4s fade & non-sim.rng idle_flip
	scenarios += 1
	var app: Control
	var battle: Control
	var temp_dir := "user://barrack_parity_%d" % Time.get_ticks_usec()
	if native:
		app = App.instantiate(); app.settings_path = temp_dir + "/settings.json"; app.slots_path = temp_dir + "/saves"
		root.add_child(app); await app.menu_ready; app.menu.hide(); app.menu.set_process_input(false)
		battle = Battle.new(); app.add_child(battle); battle.initialize(app.loader, app.audio, Levels.load_definition(6))
		battle.set_process(false); battle.set_process_input(false); battle.pointer = Vector2(-1000, -1000)
	else:
		battle = Battle.new(); battle.sim = _sim(6, 101); battle.animations = battle.sim.animations
	var sim10: Sim = battle.sim
	sim10.notices.clear(); sim10.alerts.clear()
	sim10.towers.clear(); sim10.enemies.clear(); sim10.soldiers.clear()
	var mil10: Dictionary = sim10._soldier("soldier_militia", "", 0, Vector2(450, 350), Vector2(450, 350))
	mil10.rallying = false; mil10.rally_protected = false
	# Verify idle_flip triggers over idle window WITHOUT mutating sim10.rng
	var rng_state_before: int = sim10.rng.state
	var flipped_count := 0
	var prev_flip: bool = bool(mil10.flip)
	for _t in range(1800):
		sim10.step()
		if bool(mil10.flip) != prev_flip:
			flipped_count += 1
			prev_flip = bool(mil10.flip)
	check(flipped_count >= 1, "idle barrack soldier performs idle_flip (flips=%d)" % flipped_count)
	check(sim10.rng.state == rng_state_before, "soldier idle_flip never consumes sim.rng")
	# Verify corpse stays through dead_lifetime (300 ticks) and fades over final 12 ticks (0.4s)
	sim10.damage(mil10, 99999.0, 1)
	var dead_tick: int = int(mil10.dead_at)
	sim10.tick = dead_tick + 200
	battle.draw_list.clear()
	battle._queue_template(mil10.template, mil10.pos, mil10.state, mil10.state_at, mil10.flip, false, 1, true, "", mil10)
	check(not battle.draw_list.is_empty() and is_equal_approx(battle.draw_list[0].tint.a, 1.0),
		"militia corpse stays opaque at 200/300 ticks (alpha=%.3f)" % (battle.draw_list[0].tint.a if not battle.draw_list.is_empty() else -1.0))
	sim10.tick = dead_tick + 294 # halfway through final 12-tick 0.4s fade
	battle.draw_list.clear()
	battle._queue_template(mil10.template, mil10.pos, mil10.state, mil10.state_at, mil10.flip, false, 1, true, "", mil10)
	check(not battle.draw_list.is_empty() and is_equal_approx(battle.draw_list[0].tint.a, 0.5),
		"militia corpse fades halfway at dead_lifetime - 0.2s (alpha=%.3f)" % (battle.draw_list[0].tint.a if not battle.draw_list.is_empty() else -1.0))
	sim10.tick = dead_tick + 298; sim10.step()
	check(sim10.soldiers.has(mil10), "militia corpse retained through dead_lifetime - 1 tick")
	sim10.step()
	check(not sim10.soldiers.has(mil10), "militia corpse removed at exact dead_lifetime (300 ticks)")
	if native:
		# Render a live barrack + paladin + fading corpse frame in native window to confirm zero draw errors
		sim10.reset(102); sim10.notices.clear(); sim10.alerts.clear()
		_build_barrack(sim10, "1", "tower_paladin")
		_steps(sim10, 35)
		battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
		app.queue_free(); await process_frame
		if FileAccess.file_exists(temp_dir + "/settings.json"): DirAccess.remove_absolute(temp_dir + "/settings.json")
		if DirAccess.dir_exists_absolute(temp_dir + "/saves"): DirAccess.remove_absolute(temp_dir + "/saves")
		DirAccess.remove_absolute(temp_dir)
	else:
		battle.free()

	print("BARRACK_PARITY: passed=%s checks=%d scenarios=%d failures=%d native=%s" % [str(failures.is_empty()), checks, scenarios, failures.size(), str(native)])
	quit(0 if failures.is_empty() else 1)
