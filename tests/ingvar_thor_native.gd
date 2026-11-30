extends SceneTree
## Native rendering, dual-hero HUD, and source animation lifecycle verification
## for Ingvar Bearclaw (hero_ingvar) + Thor (hero_thor) + Tesla x Thor at 1280x720 and 1024x768.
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
		push_error("INGVAR_THOR_NATIVE FAIL: " + label)

func redraw(b: Control) -> void:
	b.queue_redraw()
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw

func _run() -> void:
	create_timer(90).timeout.connect(func(): push_error("INGVAR_THOR_NATIVE timeout"); quit(1))
	var res := "%dx%d" % [int(root.size.x), int(root.size.y)]
	var tmp := "user://it_native_%d" % Time.get_ticks_usec()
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
		"heroes": {"selected": ["hero_ingvar", "hero_thor"]},
		"seen": {},
		"locked_towers": [],
	}
	var def := BattleSetup.create(Levels.load_definition(10, 1, 2), slot)
	check(not def.is_empty(), "BattleSetup creates dual Ingvar+Thor battle on L10")

	var battle: Control = Battle.new()
	app.add_child(battle)
	battle.initialize(app.loader, app.audio, def)
	battle.set_process(false); battle.set_process_input(false); battle.pointer = Vector2(-1000, -1000)
	var sim = battle.sim
	sim.notices.clear(); sim.alerts.clear()

	# Scenario 1: Dual hero intro + non-overlapping HUD portraits
	scenarios += 1
	var ingvar: Dictionary = sim.soldiers.filter(func(s): return s.template == "hero_ingvar")[0]
	var thor: Dictionary = sim.soldiers.filter(func(s): return s.template == "hero_thor")[0]
	await redraw(battle)
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_viking_")), "Ingvar draws intro frame")
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("thor_")), "Thor draws levelUp intro frame")
	var portrait_hits: Array = battle.hits.filter(func(h): return str(h.action) == "hero_select")
	check(portrait_hits.size() == 2, "Dual hero HUD renders 2 portrait hitboxes at %s (got %d)" % [res, portrait_hits.size()])
	if portrait_hits.size() == 2:
		check(not Rect2(portrait_hits[0].rect).intersects(Rect2(portrait_hits[1].rect)), "Dual hero portrait hitboxes do not overlap at %s" % res)
	for _i in range(30): sim.step()
	check(ingvar.hero_phase == "active" and thor.hero_phase == "active", "Both Ingvar and Thor reach active")

	# Scenario 2: Ingvar Bear transform + decal_ingvar_attack + soldier_ingvar_ancestor
	scenarios += 1
	ingvar.hero.level = 10; sim.Heroes.level_up(sim, ingvar)
	ingvar.ancestors_ts_sec = 999.0; ingvar.bear_ts_sec = -100.0; ingvar.hp = 200.0
	for _i in range(25): sim.step()
	sim.add_effect("decal_ingvar_attack", ingvar.pos)
	await redraw(battle)
	check(ingvar.is_bear and ingvar.prefix == "hero_ingvar_bear", "Ingvar transforms to Bear in native view")
	check(battle.draw_list.any(func(d): return str(d.frame) == "hero_viking_axeDecal"), "Native draw_list renders decal_ingvar_attack")
	ingvar.ancestors_ts_sec = -100.0
	for _i in range(35): sim.step()
	await redraw(battle)
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_viking_ancestor_")), "Native draw_list renders soldier_ingvar_ancestor")

	# Scenario 3: Thor hammer_hero_thor + mod_hero_thor_thunderclap (2 layers) + fx_hero_thor_thunderclap_disipate + ray_hero_thor
	scenarios += 1
	thor.hero.level = 10; sim.Heroes.level_up(sim, thor)
	thor.ranged_ts[0] = -1000
	var skel: Dictionary = sim._spawn_enemy("enemy_skeleton", 0, 0)
	skel.pos = thor.pos + Vector2(120, 0); skel.max_hp = 5000.0; skel.hp = 5000.0; skel.node = 15
	for _i in range(14): sim.step()
	await redraw(battle)
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("thor_hammer_")), "Native draw_list renders hammer_hero_thor")
	var clap_layers_ok := false
	var disipate_ok := false
	for _i in range(25):
		sim.step()
		if not sim.heroes.thor_thunderclaps.is_empty():
			await redraw(battle)
			if battle.draw_list.any(func(d): return str(d.frame).begins_with("thor_lightening_layer2_")) and battle.draw_list.any(func(d): return str(d.frame).begins_with("thor_lightening_layer1_")):
				clap_layers_ok = true
			if battle.draw_list.any(func(d): return str(d.frame).begins_with("thor_lightening_layer0_")):
				disipate_ok = true
			if clap_layers_ok and disipate_ok: break
	check(clap_layers_ok, "Native draw_list renders 2-layer mod_hero_thor_thunderclap")
	check(disipate_ok, "Native draw_list renders fx_hero_thor_thunderclap_disipate")
	# Chain lightning ray_hero_thor
	var ring_e: Dictionary = sim._spawn_enemy("enemy_skeleton", 0, 0)
	ring_e.pos = thor.pos + Vector2(75, 0); ring_e.max_hp = 5000.0; ring_e.hp = 5000.0
	sim.modifiers.apply(sim, "mod_hero_thor_chainlightning", skel, 3, str(thor.id))
	for _i in range(4): sim.step()
	await redraw(battle)
	var ray_items: Array = battle.draw_list.filter(func(d): return str(d.frame).begins_with("HalloweenTesla_ray_"))
	check(not ray_items.is_empty() and float(ray_items[0].scale.x) > 0.2, "Native draw_list renders stretched ray_hero_thor")

	# Scenario 4: Tesla x Thor ray_tesla native visual chain
	scenarios += 1
	var tid: String = sim.towers[0].id
	sim.gold = 9999
	sim.command("build", {"id": tid, "type": "engineer"}); sim.tower_by_id(tid).ready = 0
	for _u in range(3):
		var opts: Array[String] = sim.upgrade_options(sim.tower_by_id(tid))
		sim.command("upgrade", {"id": tid, "upgrade_to": "tower_tesla" if "tower_tesla" in opts else opts[0]}); sim.tower_by_id(tid).ready = 0
	var tw: Dictionary = sim.tower_by_id(tid)
	skel.pos = tw.pos + Vector2(55, 0); skel.hp = 5000.0
	thor.pos = skel.pos + Vector2(45, 0); thor.dest = thor.pos; thor.rally_center = thor.pos; thor.hp = 400.0
	sim.Behaviors.Tesla.launch(sim, tw, skel, tw.pos, 0)
	for _i in range(5): sim.step()
	await redraw(battle)
	check(battle.draw_list.any(func(d): return str(d.frame).begins_with("ray_tesla_")), "Native draw_list renders Tesla x Thor ray_tesla chain")

	battle.queue_free(); await process_frame
	app.queue_free(); await process_frame
	if DirAccess.dir_exists_absolute(tmp + "/saves"):
		for f in DirAccess.get_files_at(tmp + "/saves"): DirAccess.remove_absolute(tmp + "/saves/" + f)
		DirAccess.remove_absolute(tmp + "/saves")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

	var report := {"passed": failures.is_empty(), "checks": checks, "independent_scenarios": scenarios, "native": true, "resolution": res, "failures": failures, "browser_tested": false}
	preload("res://tests/report_writer.gd").json_file("res://reports/ingvar_thor_native_%s.json" % res, report)
	print("INGVAR_THOR_NATIVE_%s: " % res, JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
