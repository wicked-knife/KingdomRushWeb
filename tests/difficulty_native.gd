extends SceneTree

const App = preload("res://scenes/app_root.tscn")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const Report = preload("res://tests/report_writer.gd")
const Fixture = preload("res://tests/slot_fixture.gd")

var app: Control
var map: Control
var failures: Array[String] = []
var checks := 0
var text_checks := 0
var suffix := ""
var temporary := ""

func _init() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func run() -> void:
	create_timer(120).timeout.connect(func(): push_error("difficulty native timeout"); quit(1))
	temporary = ProjectSettings.globalize_path("user://difficulty_native_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(temporary)
	app = App.instantiate()
	app.settings_path = temporary + "/settings.json"
	app.slots_path = temporary + "/saves"
	root.add_child(app)
	await app.menu_ready
	suffix = "%dx%d" % [root.size.x, root.size.y]
	app.menu.start_button.pressed.emit()
	app.menu._select_slot(1)
	await app.map_ready
	map = app.campaign_map
	await process_frame

	# 1. Open level 1 selection modal and cycle all 4 difficulties via real mouse clicks.
	map._action("level", {"id": 1})
	await redraw_map()
	check(map.overlay == "level" and app.campaign.difficulty() == 2, "level select opens at default normal (2)")
	await capture("level_diff2_normal", map)

	var expected_cycle := [3, 4, 1, 2]
	var audio_played := false
	for expected_diff: int in expected_cycle:
		var hit := find_hit("cycle_difficulty")
		check(not hit.is_empty(), "cycle_difficulty hit exists before %d" % expected_diff)
		if hit.is_empty(): break
		await hover_map(hit.rect.get_center())
		await click_map(hit.rect.get_center())
		await create_timer(0.05).timeout
		if map.fx.any(func(p): return p.playing): audio_played = true
		check(app.campaign.difficulty() == expected_diff, "click cycles difficulty to %d (got %d)" % [expected_diff, app.campaign.difficulty()])
		var reloaded := Progress.new()
		reloaded.initialize(app.campaign.path)
		check(reloaded.difficulty() == expected_diff, "difficulty %d persisted immediately" % expected_diff)
		if expected_diff == 3:
			await capture("level_diff3_veteran", map)
		elif expected_diff == 4:
			await capture("level_diff4_impossible", map)
	check(audio_played, "cycling difficulty plays native button SFX")

	# 2. Check map options panel reflects active difficulty text dynamically.
	var hit_vet := find_hit("cycle_difficulty")
	await click_map(hit_vet.rect.get_center())
	check(app.campaign.difficulty() == 3, "set to veteran (3) for options & battle check")
	map.close_overlay()
	map._action("options")
	await redraw_map()
	check(map.paint.audit.any(func(row): return str(row.get("text", "")) == "老兵难度"), "options modal shows 老兵难度")
	await capture("options_veteran", map)
	map.close_overlay()

	# 3. Enter real battle at Veteran (3) via the Battle button and inspect tower price + enemy armor/HP.
	map._action("level", {"id": 1})
	await redraw_map()
	var battle_hit := find_hit("battle")
	check(not battle_hit.is_empty() and battle_hit.enabled, "veteran battle button enabled")
	await click_map(battle_hit.rect.get_center())
	for _i in range(40):
		await process_frame
		if app.battle != null and not app.transitioning: break
	check(app.battle != null, "battle launched from map")
	if app.battle != null:
		var battle: Control = app.battle
		battle.set_process(false)
		battle.set_process_input(false)
		while not battle.sim.notices.is_empty():
			battle.sim.command("confirm")
		check(int(battle.sim.data.level.difficulty) == 3, "battle sim runs at veteran difficulty 3")
		check(int(battle.sim.templates.tower_archer_1.tower.price) == 73, "veteran archer tower price is 73")
		# Open tower build ring on first holder to verify 73 price displays in UI.
		var holder: Dictionary = battle.sim.towers[0]
		battle.selected = str(holder.id)
		battle.interface.selection_id = str(holder.id)
		battle.interface.selection_at = battle.interface.clock() - 1.0
		var gob: Dictionary = battle.sim._spawn_enemy("enemy_goblin", 0, 0, "native_check")
		gob.pos = Vector2(520, 380)
		battle.selected_unit = int(gob.id)
		battle.queue_redraw()
		await process_frame
		await RenderingServer.frame_post_draw
		check(int(gob.max_hp) == 33, "veteran goblin max_hp is 33")
		check(battle.interface.paint.audit.any(func(row): return str(row.get("text", "")) == "73"), "build menu renders veteran price 73")
		check(battle.interface.paint.audit.any(func(row): return str(row.get("text", "")) == "9"), "unit info renders veteran armor 9%")
		if suffix == "1280x720":
			root.get_texture().get_image().save_png("res://reports/difficulty_battle_veteran_" + suffix + ".png")

		# 4. Simulate Impossible (4) victory settlement and verify highest stamp on map.
		app._return_to_map()
		await app.map_ready
		map = app.campaign_map
		Fixture.complete(app.campaign, {"generation": 1, "level_id": 1, "mode": 1, "difficulty": 4, "result": "victory", "lives": 20})
		Fixture.complete(app.campaign, {"generation": 1, "level_id": 1, "mode": 1, "difficulty": 1, "result": "victory", "lives": 20})
		check(int(app.campaign.record(1)[1]) == 4, "impossible stamp 4 retained after casual replay")
		map._action("level", {"id": 1})
		await redraw_map()
		await capture("level_stamp_impossible", map)

	app.queue_free()
	await process_frame
	await process_frame
	_remove_tree(temporary)

	var source_hashes := {}
	for path: String in [
		"data/difficulty/definition.json",
		"scripts/battle/dove_difficulty.gd",
		"scripts/map/map_interface.gd",
		"scripts/map/map_screen.gd",
		"scripts/services/campaign_progress.gd",
		"tests/difficulty_native.gd",
	]:
		source_hashes[path] = FileAccess.get_sha256("res://" + path)
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"text_boxes_checked": text_checks,
		"resolution": suffix,
		"native_input": true,
		"native_audio": audio_played,
		"failures": failures,
		"source_hashes": source_hashes,
		"browser_tested": false,
	}
	Report.json_file(ProjectSettings.globalize_path("res://reports/difficulty_native_" + suffix + ".json"), report)
	print("DIFFICULTY_NATIVE: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func redraw_map() -> void:
	map.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw

func find_hit(action: String) -> Dictionary:
	for row: Dictionary in map.hits:
		if row.action == action:
			return row
	return {}

func hover_map(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point * map.zoom
	map._gui_input(motion)
	await redraw_map()

func click_map(point: Vector2) -> void:
	var down := InputEventMouseButton.new()
	down.position = point * map.zoom
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	map._gui_input(down)
	var up := InputEventMouseButton.new()
	up.position = down.position
	up.button_index = MOUSE_BUTTON_LEFT
	map._gui_input(up)
	await redraw_map()

func capture(tag: String, target: Control) -> void:
	await redraw_map()
	for row: Dictionary in target.paint.audit:
		text_checks += 1
		if row.has("overflow") and row.overflow:
			check(false, "%s text overflow in %s: %s" % [tag, str(row.get("id", "")), str(row.get("text", ""))])
	if suffix == "1280x720" or tag in ["level_diff3_veteran", "options_veteran", "level_stamp_impossible"]:
		root.get_texture().get_image().save_png("res://reports/difficulty_" + tag + "_" + suffix + ".png")

func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path): return
	for f: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path + "/" + f)
	for d: String in DirAccess.get_directories_at(path):
		_remove_tree(path + "/" + d)
	DirAccess.remove_absolute(path)
