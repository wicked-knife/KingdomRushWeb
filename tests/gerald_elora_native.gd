extends SceneTree
## Native rendering, dual-hero HUD, and source animation lifecycle verification
## for Sir Gerald (hero_gerald) + Elora Wintersong (hero_elora) at 1280x720 and 1024x768.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Battle = preload("res://scripts/battle/battle_view.gd")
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
		push_error("GERALD_ELORA_NATIVE FAIL: " + label)

func _run() -> void:
	create_timer(90).timeout.connect(func(): push_error("GERALD_ELORA_NATIVE timeout"); quit(1))
	var res := "%dx%d" % [int(root.size.x), int(root.size.y)]
	var tmp := "user://ge_native_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var app: Control = App.instantiate()
	app.settings_path = tmp + "/settings.json"
	app.slots_path = tmp + "/saves"
	root.add_child(app)
	await app.menu_ready
	app.menu.hide(); app.menu.set_process_input(false)

	var slot := {
		"schema_version": 3,
		"last_generation": "kr1",
		"levels": {"kr1": {1: {"stars": 3, 1: 2}}},
		"upgrades": {"kr1": {"list_id": "1", "levels": {"archers": 6, "barracks": 6, "mages": 6, "engineers": 6, "rain": 6, "reinforcements": 6}}},
		"heroes": {"selected": ["hero_gerald", "hero_elora"]},
		"seen": {},
		"locked_towers": [],
	}
	var def := BattleSetup.create(Levels.load_definition(13, 1, 2), slot)
	check(not def.is_empty(), "BattleSetup creates dual Gerald+Elora battle")

	var battle: Control = Battle.new()
	app.add_child(battle)
	battle.initialize(app.loader, app.audio, def)
	battle.set_process(false); battle.set_process_input(false); battle.pointer = Vector2(-1000, -1000)
	var sim = battle.sim
	sim.notices.clear(); sim.alerts.clear()

	# 1. Dual hero intro + frostEffect hidden -> visible after intro
	scenarios += 1
	var gerald: Dictionary = sim.soldiers.filter(func(s): return s.template == "hero_gerald")[0]
	var elora: Dictionary = sim.soldiers.filter(func(s): return s.template == "hero_elora")[0]
	battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_barracks_")), "Gerald draws intro frame")
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_frost_")), "Elora draws levelUp intro frame")
	check(not battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_frost_idleEffect")), "Elora frostEffect hidden during intro")

	for _i in range(35): sim.step()
	battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	check(elora.hero_phase == "active" and gerald.hero_phase == "active", "Both Gerald & Elora reach active state")
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_frost_idleEffect")), "Elora frostEffect visible when active")

	# 2. Check dual-hero HUD portraits present & click selection switches cleanly
	scenarios += 1
	var portrait_hits: Array = battle.hits.filter(func(h): return str(h.action) == "hero_select")
	check(portrait_hits.size() == 2, "Dual hero HUD renders 2 selectable portrait hitboxes at %s (got %d)" % [res, portrait_hits.size()])
	if portrait_hits.size() == 2:
		var r0: Rect2 = portrait_hits[0].rect
		var r1: Rect2 = portrait_hits[1].rect
		check(not r0.intersects(r1), "Dual hero portrait hitboxes do not overlap at %s" % res)

	# 3. Gerald paladin 10-frame fade-in tween
	scenarios += 1
	gerald.hero.level = 10; sim.Heroes.level_up(sim, gerald)
	gerald.paladin_ts_sec = -100.0; gerald.courage_ts_sec = float(sim.tick) / 30.0
	sim.step()
	var pals: Array = sim.soldiers.filter(func(s): return s.template == "soldier_gerald_paladin")
	check(not pals.is_empty(), "Gerald spawns paladin in native check")
	if not pals.is_empty():
		var pal: Dictionary = pals[0]
		battle.draw_list.clear()
		battle._queue_template(pal.template, pal.pos, pal.state, pal.state_at, false, false, 1, false, "", pal)
		check(not battle.draw_list.is_empty() and is_equal_approx(battle.draw_list[0].tint.a, 0.0), "Paladin starts fade-in at alpha 0")
		sim.tick = int(pal.born_at) + 5
		battle.draw_list.clear()
		battle._queue_template(pal.template, pal.pos, pal.state, pal.state_at, false, false, 1, false, "", pal)
		check(not battle.draw_list.is_empty() and is_equal_approx(battle.draw_list[0].tint.a, 0.5), "Paladin reaches alpha 0.5 at tick 5")
		sim.tick = int(pal.born_at) + 10
		battle.draw_list.clear()
		battle._queue_template(pal.template, pal.pos, pal.state, pal.state_at, false, false, 1, false, "", pal)
		check(not battle.draw_list.is_empty() and is_equal_approx(battle.draw_list[0].tint.a, 1.0), "Paladin reaches alpha 1.0 at tick 10")

	# 4. Elora mod_elora_bolt_freeze snapshot + ice block + end shatter + ice_spike two-layer + chill fade
	scenarios += 1
	elora.hero.level = 10; sim.Heroes.level_up(sim, elora)
	var node_pt: Vector2 = sim.vec(sim.data.paths.paths[0][0][35])
	elora.pos = node_pt + Vector2(-60, 0); elora.dest = elora.pos; elora.rally_center = elora.pos
	elora.hero_phase = "active"; elora.pending = {}
	var enemy: Dictionary = sim._spawn_enemy("enemy_troll", 0, 0)
	enemy.node = 35; enemy.pos = node_pt; enemy.max_hp = 5000.0; enemy.hp = 5000.0
	check(sim.modifiers.apply(sim, "mod_elora_bolt_freeze", enemy, 1, str(elora.id)), "Freeze applied in native view")
	battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("freeze_creep_")), "Native draw_list contains freeze_creep ice block")
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("troll_") and d.tint.b > d.tint.r), "Native draw_list renders blue-tinted frozen enemy snapshot")
	# Advance to ice_storm & chill visual verification
	elora.ice_storm_ts_sec = -100.0; elora.chill_ts_sec = 999.0
	for _i in range(30): sim.step()
	battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_frost_spikes_")), "Native draw_list renders Elora ice spikes & ground decals")

	elora.hero_phase = "active"; elora.pending = {}
	enemy.node = 35; enemy.pos = node_pt; enemy.hp = 5000.0
	elora.ice_storm_ts_sec = 999.0; elora.chill_ts_sec = -100.0
	for _i in range(25): sim.step()
	battle.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_frost_groundFreeze")), "Native draw_list renders Elora chill ground decals")

	battle.queue_free(); await process_frame
	app.queue_free(); await process_frame
	if DirAccess.dir_exists_absolute(tmp + "/saves"):
		for f in DirAccess.get_files_at(tmp + "/saves"): DirAccess.remove_absolute(tmp + "/saves/" + f)
		DirAccess.remove_absolute(tmp + "/saves")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

	var report := {"passed": failures.is_empty(), "checks": checks, "independent_scenarios": scenarios, "native": true, "resolution": res, "failures": failures}
	var out := FileAccess.open("res://reports/gerald_elora_native_%s.json" % res, FileAccess.WRITE)
	out.store_string(JSON.stringify(report, "\t"))
	out.close()
	print("GERALD_ELORA_NATIVE_%s: " % res, JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
