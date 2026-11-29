extends SceneTree
## Native window verification for Dual Heroes (Malik + Alleria) at 1280x720 and 1024x768.
## Checks Hero Room dynamic notice & dual selection, HUD L/R frames + separator + powers/InfoBar
## non-overlap, click/toggle/A/D hotkeys, independent movement, native voices, Alleria skills,
## wildcat spawn/combat/hide_after_death vs dead_lifetime render queue, and tombstone state.
const App = preload("res://scenes/app_root.tscn")
const Report = preload("res://tests/report_writer.gd")
const Fixture = preload("res://tests/slot_fixture.gd")
const Heroes = preload("res://scripts/battle/dove_heroes.gd")

var app: Control
var map: Control
var battle: Control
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
	create_timer(120).timeout.connect(func(): push_error("dual heroes native timeout"); quit(1))
	temporary = ProjectSettings.globalize_path("user://dual_heroes_native_%d" % Time.get_ticks_usec())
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

	# Unlock levels 1..5 so both Malik (L3) and Alleria (L5) are unlocked in Hero Room.
	for lvl in range(1, 6):
		Fixture.complete(app.campaign, {"generation": 1, "level_id": lvl, "mode": 1, "difficulty": 2, "result": "victory", "lives": 20})
	check(app.campaign.is_hero_unlocked("hero_malik") and app.campaign.is_hero_unlocked("hero_alleria"), "Malik and Alleria unlocked after stage 5")

	# 1. Hero Room loading UI (progress + error card), then dynamic notice + dual selection
	map._action("heroes")
	var room: Control = map.hero_room
	while not room.loader.loaded: await process_frame
	# Verify & capture Hero Room minimalist loading card (loading progress + error retry states).
	var saved_catalog: RefCounted = room.catalog
	room.loader.loaded = false
	room.loader.loading = true
	room.load_fraction = 0.64
	room.display_fraction = 0.64
	room.stats_time = 0.55
	await redraw_control(room)
	check(room.paint.audit.any(func(r): return str(r.get("id", "")) == "hero_loading_title" and str(r.get("text", "")) == "英雄殿堂"), "Hero Room loading card displays title")
	check(room.paint.audit.any(func(r): return str(r.get("id", "")) == "hero_loading_percent" and str(r.get("text", "")) == "64%"), "Hero Room loading card displays percentage")
	check(not find_hit(room.hits, "close").is_empty(), "Hero Room loading card has close button hit rect")
	audit_text("hero_loading", room.paint.audit)
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/hero_room_loading_" + suffix + ".png")
	room.loader.loading = false
	room.loader.error_message = "资源包读取失败，请检查网络后重试"
	await redraw_control(room)
	check(not find_hit(room.hits, "retry").is_empty() and not find_hit(room.hits, "close").is_empty(), "Hero Room loading error card exposes retry and close buttons")
	audit_text("hero_loading_error", room.paint.audit)
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/hero_room_loading_error_" + suffix + ".png")
	room.loader.error_message = ""
	room.loader.loaded = true
	room.catalog = saved_catalog
	room.show_hero("hero_malik")
	room._action("select")
	room.show_hero("hero_alleria")
	room._action("select")
	await redraw_control(room)
	check(app.campaign.selected_hero_ids() == ["hero_malik", "hero_alleria"], "Hero Room selects Malik + Alleria")
	var notice_ok: bool = room.paint.audit.any(func(r): return str(r.get("id", "")) == "hero_preview_notice" and str(r.get("text", "")) == "艾莉瑞雅、马利克可参战，其余英雄可预览")
	check(notice_ok, "Hero Room renders dynamic dual-hero notice")
	audit_text("hero_room", room.paint.audit)
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/dual_heroes_room_" + suffix + ".png")
	map.close_overlay()
	await redraw_control(map)
	var hero_btn_hit := find_hit(map.hits, "heroes")
	check(not hero_btn_hit.is_empty() and hero_btn_hit.rect.size.x >= 160.0 and hero_btn_hit.rect.position.x >= 0.0, "dual-hero map button hit rect fits cleanly on screen")
	audit_text("dual_map", map.paint.audit)
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/dual_heroes_map_" + suffix + ".png")
		var motion := InputEventMouseMotion.new()
		motion.position = hero_btn_hit.rect.get_center() * map.zoom
		map._gui_input(motion)
		await redraw_control(map)
		await redraw_control(map)
		check(map.hovered == "heroes" + str({}), "hovering dual-hero map button activates hover state")
		root.get_texture().get_image().save_png("res://reports/dual_heroes_map_hover_" + suffix + ".png")
		var away := InputEventMouseMotion.new()
		away.position = Vector2(640, 360)
		map._gui_input(away)
		await redraw_control(map)

	# 2. Enter Level 6 battle with Malik + Alleria
	map._action("level", {"id": 6})
	await redraw_control(map)
	var battle_hit := find_hit(map.hits, "battle")
	check(not battle_hit.is_empty() and battle_hit.enabled, "Level 6 battle button enabled")
	await click_control(map, battle_hit.rect.get_center(), map.zoom)
	for _i in range(60):
		await process_frame
		if app.battle != null and not app.transitioning: break
	check(app.battle != null, "Level 6 battle launched")
	if app.battle == null:
		finish_and_quit()
		return
	battle = app.battle
	battle.set_process(false)
	while not battle.sim.notices.is_empty(): battle.sim.command("confirm")
	for _t in range(40): battle.sim.step()
	await redraw_control(battle)

	var heroes_arr: Array = battle.sim.soldiers.filter(func(s): return s.has("hero"))
	check(heroes_arr.size() == 2, "two heroes spawned in Level 6 battle")
	var malik: Dictionary = heroes_arr[0]
	var alleria: Dictionary = heroes_arr[1]

	# 3. Verify dual HUD hit regions & non-overlap (portraits, powers bar, InfoBar)
	var hero_hits: Array = battle.hits.filter(func(h): return h.action == "hero_select")
	var power_hits: Array = battle.hits.filter(func(h): return h.action == "target")
	check(hero_hits.size() == 2, "two hero portrait hit rects present")
	if hero_hits.size() == 2 and power_hits.size() >= 1:
		var h1_rect: Rect2 = hero_hits[0].rect
		var h2_rect: Rect2 = hero_hits[1].rect
		var p1_rect: Rect2 = power_hits[0].rect
		check(h1_rect.end.x <= h2_rect.position.x + 1.0, "Hero 1 and Hero 2 portrait hit rects split cleanly at separator")
		check(p1_rect.position.x >= h2_rect.end.x + 20.0, "shifted powers bar does not overlap Hero 2 portrait (fire.x=%.1f vs h2.end=%.1f)" % [p1_rect.position.x, h2_rect.end.x])

	# Click Hero 1 portrait -> Malik selected
	await click_control(battle, hero_hits[0].rect.get_center(), battle.zoom)
	check(battle.selected_unit == int(malik.id) and battle.targeting == "hero", "clicking Hero 1 portrait selects Malik")
	# Click Hero 2 portrait -> switches to Alleria
	await click_control(battle, hero_hits[1].rect.get_center(), battle.zoom)
	check(battle.selected_unit == int(alleria.id) and battle.targeting == "hero", "clicking Hero 2 portrait switches to Alleria")
	var info_hit := find_hit(battle.hits, "unit_info")
	check(not info_hit.is_empty(), "Alleria unit InfoBar rendered")
	if not info_hit.is_empty() and power_hits.size() >= 2:
		var p2_rect: Rect2 = power_hits[1].rect
		check(info_hit.rect.position.x >= p2_rect.end.x, "InfoBar does not overlap shifted powers bar at %s (info.x=%.1f >= p2.end=%.1f)" % [suffix, info_hit.rect.position.x, p2_rect.end.x])
	check(battle.interface.paint.audit.any(func(r): return str(r.get("id", "")) == "unit:name" and str(r.get("text", "")) == "艾莉瑞雅·迅风"), "InfoBar shows Alleria Chinese name")
	check(battle.interface.paint.audit.any(func(r): return str(r.get("id", "")) == "unit:base_info_icons_arrow" and str(r.get("text", "")) == "4–16 / 0.4秒"), "InfoBar shows Alleria ranged bow damage 4–16 / 0.4秒")
	audit_text("dual_hud", battle.interface.paint.audit)
	root.get_texture().get_image().save_png("res://reports/dual_heroes_hud_" + suffix + ".png")

	# Click Hero 2 portrait AGAIN -> deselects (matches Dove HeroPortrait:on_click)
	await click_control(battle, hero_hits[1].rect.get_center(), battle.zoom)
	check(battle.selected_unit == 0 and battle.targeting == "", "re-clicking selected hero portrait deselects")

	# Keyboard hotkeys A (hero 1) and D (hero 2)
	await press_key(KEY_A)
	check(battle.selected_unit == int(malik.id) and battle.targeting == "hero", "KEY_A selects Hero 1 (Malik)")
	await press_key(KEY_D)
	check(battle.selected_unit == int(alleria.id) and battle.targeting == "hero", "KEY_D switches to Hero 2 (Alleria)")
	await press_key(KEY_D)
	check(battle.selected_unit == 0 and battle.targeting == "", "pressing KEY_D again deselects Hero 2")

	# 4. Independent move commands via keyboard + map click & native voice audio
	var road: Array = battle.sim.data.paths.paths[0][0]
	var pt1: Vector2 = battle.sim.vec(road[mini(65, road.size() - 1)])
	var pt2: Vector2 = battle.sim.vec(road[mini(90, road.size() - 1)])
	await press_key(KEY_A)
	await click_control(battle, battle.world(pt1), battle.zoom)
	battle.sim.step()
	var voice_played: bool = battle.fx_players.any(func(p): return p.playing)
	check(malik.hero_phase == "moving" and malik.dest.is_equal_approx(pt1), "Malik moves to clicked rally point")
	await press_key(KEY_D)
	await click_control(battle, battle.world(pt2), battle.zoom)
	battle.sim.step()
	if battle.fx_players.any(func(p): return p.playing): voice_played = true
	check(alleria.hero_phase == "moving" and alleria.dest.is_equal_approx(pt2), "Alleria moves independently to second rally point")
	check(voice_played, "hero rally commands play native voice audio")

	# 5. Alleria Call of the Wild + Wildcat spawn/combat/hide_after_death vs dead_lifetime render queue
	for l in range(1, 11):
		alleria.hero.level = l
		Heroes.level_up(battle.sim, alleria)
	alleria.hero_phase = "active"; alleria.move_immune = 0; alleria.pos = pt2; alleria.dest = pt2; alleria.rally_center = pt2
	malik.hero_phase = "active"; malik.move_immune = 0; malik.pos = pt1; malik.dest = pt1; malik.rally_center = pt1
	battle.sim.tick = 400
	battle.sim.heroes.step(battle.sim, alleria)
	await redraw_control(battle)
	check(battle.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_archer_", 80, 118)), "render queue shows hero_alleria_callofwild frame (hero_archer_0080..0118) during cast")
	for _k in range(15):
		battle.sim.tick += 1
		battle.sim.heroes.step(battle.sim, alleria)
		if int(alleria.wildcat_id) != 0: break
	var pet: Dictionary = battle.sim.unit_by_id(int(alleria.wildcat_id))
	check(not pet.is_empty(), "wildcat spawned in native battle")
	await redraw_control(battle)
	check(battle.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_archer_wildcat_", 28, 46)), "render queue shows soldier_alleria_spawn frame (hero_archer_wildcat_0028..0046)")
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/dual_heroes_wildcat_spawn_" + suffix + ".png")

	# Finish callofwild & wildcat spawn, then spawn enemies in range for missileshot/multishot trail verification
	for _k in range(35):
		battle.sim.step()
	var e1: Dictionary = battle.sim._spawn_enemy("enemy_goblin", 0)
	e1.pos = alleria.pos + Vector2(120, 0); e1.hp = 600; e1.max_hp = 600; e1.node = 85
	var e2: Dictionary = battle.sim._spawn_enemy("enemy_goblin", 0)
	e2.pos = alleria.pos + Vector2(155, 5); e2.hp = 600; e2.max_hp = 600; e2.node = 80
	var saw_shoot_anim := false
	var saw_arrow_trail := false
	for _k in range(35):
		battle.sim.step()
		await redraw_control(battle)
		if battle.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_archer_", 54, 79) or _frame_in_range(str(d.frame), "hero_archer_", 7, 18)):
			saw_shoot_anim = true
		if battle.draw_list.any(func(d): return str(d.frame) == "hero_archer_arrow_particle"):
			saw_arrow_trail = true
			if suffix == "1280x720":
				root.get_texture().get_image().save_png("res://reports/dual_heroes_combat_" + suffix + ".png")
			break
	check(saw_shoot_anim and saw_arrow_trail, "render queue shows Alleria ranged animation and hero_archer_arrow_particle trail")

	# Wildcat death lifecycle: death anim visible -> hidden after 18 frames while entity stays until 60 frames -> removed after 60 frames
	battle.sim.damage(pet, 9999, 2)
	battle.sim.step()
	await redraw_control(battle)
	check(battle.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_archer_wildcat_", 47, 64)), "wildcat renders non-looping death animation (hero_archer_wildcat_0047..0064) immediately after lethal hit")
	for _k in range(20): battle.sim.step()
	await redraw_control(battle)
	check(not battle.sim.unit_by_id(int(pet.id)).is_empty(), "dead wildcat entity remains until dead_lifetime (60 ticks)")
	check(not battle.draw_list.any(func(d): return str(d.frame).begins_with("hero_archer_wildcat_")), "hide_after_death hides wildcat sprite after 18-frame death animation finishes")
	for _k in range(45): battle.sim.step()
	check(battle.sim.unit_by_id(int(pet.id)).is_empty(), "dead wildcat entity is removed after dead_lifetime expires")

	# 6. One hero dead (tombstone + portrait dark countdown) while second hero remains selectable
	battle.sim.damage(malik, 9999, 65536)
	for _k in range(95): battle.sim.step()
	await redraw_control(battle)
	check(malik.hero_phase == "tombstone" and battle.draw_list.any(func(d): return str(d.frame) == "hero_death_0039"), "dead Malik renders tombstone decal")
	var post_hits: Array = battle.hits.filter(func(h): return h.action == "hero_select")
	check(post_hits.size() == 2 and not post_hits[0].enabled and post_hits[1].enabled, "dead Malik portrait disabled while Alleria portrait stays enabled")
	await press_key(KEY_D)
	check(battle.selected_unit == int(alleria.id), "Alleria remains selectable via hotkey while Malik is respawning")
	if suffix == "1280x720":
		root.get_texture().get_image().save_png("res://reports/dual_heroes_tombstone_" + suffix + ".png")

	finish_and_quit()

func finish_and_quit() -> void:
	if is_instance_valid(app):
		app.queue_free()
		await process_frame
		await process_frame
	_remove_tree(temporary)
	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"text_boxes_checked": text_checks,
		"resolution": suffix,
		"native_input": true,
		"failures": failures,
		"browser_tested": false,
	}
	Report.json_file(ProjectSettings.globalize_path("res://reports/dual_heroes_native_" + suffix + ".json"), report)
	print("DUAL_HEROES_NATIVE: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func redraw_control(ctrl: Control) -> void:
	ctrl.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw

func find_hit(hit_list: Array, action: String) -> Dictionary:
	for row: Dictionary in hit_list:
		if row.action == action: return row
	return {}

func click_control(ctrl: Control, point: Vector2, scale_z: float) -> void:
	var down := InputEventMouseButton.new()
	down.position = point * scale_z
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	ctrl._gui_input(down)
	var up := InputEventMouseButton.new()
	up.position = down.position
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	ctrl._gui_input(up)
	await redraw_control(ctrl)

func press_key(keycode: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	battle._input(ev)
	await redraw_control(battle)

func audit_text(tag: String, audit: Array) -> void:
	for row: Dictionary in audit:
		text_checks += 1
		if row.has("overflow") and row.overflow:
			check(false, "%s text overflow in %s: %s" % [tag, str(row.get("id", "")), str(row.get("text", ""))])

func _frame_in_range(frame_name: String, prefix: String, lo: int, hi: int) -> bool:
	if not frame_name.begins_with(prefix): return false
	var tail := frame_name.trim_prefix(prefix)
	if not tail.is_valid_int(): return false
	var idx := tail.to_int()
	return idx >= lo and idx <= hi

func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path): return
	for f: String in DirAccess.get_files_at(path): DirAccess.remove_absolute(path + "/" + f)
	for d: String in DirAccess.get_directories_at(path): _remove_tree(path + "/" + d)
	DirAccess.remove_absolute(path)
