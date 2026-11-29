extends SceneTree
## Native window visual & interaction verification for Dove Encyclopedia across 16:9 and 4:3.
const Fixture = preload("res://tests/slot_fixture.gd")
const App = preload("res://scenes/app_root.tscn")

var app: Control
var room: Control
var failures: Array[String] = []
var text_checks := 0
var suffix := ""
var out_dir := ""


func _init() -> void:
	call_deferred("_run")


func check(value: bool, description: String) -> void:
	if not value:
		failures.append(description)
		push_error(description)


func _run() -> void:
	create_timer(120).timeout.connect(func():
		push_error("Encyclopedia visual timeout")
		quit(1)
	)
	var temporary := "user://enc_visual_" + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(temporary)
	out_dir = ProjectSettings.globalize_path("res://output/encyclopedia_native")
	DirAccess.make_dir_recursive_absolute(out_dir)

	app = App.instantiate()
	app.settings_path = temporary + "/settings.json"
	app.slots_path = temporary + "/slots"
	root.add_child(app)
	await app.menu_ready
	app.menu.start_button.pressed.emit()
	app.menu._select_slot(1)
	await app.map_ready
	suffix = "%dx%d" % [root.size.x, root.size.y]

	# 1. Map screen showing unlocked "图鉴" button.
	app.campaign_map.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out_dir.path_join("01_map_button_" + suffix + ".png"))

	# 2. Open encyclopedia on fresh save -> all towers locked (no-spoiler placeholder).
	app.campaign_map._action("encyclopedia")
	room = app.campaign_map.encyclopedia_room
	while not room.loader.loaded:
		await process_frame
	await capture("02_towers_all_locked")

	# 3. Unlock all 10 KR1 towers & purchase upgrades to inspect overview + skills + diff colors.
	for lv in range(1, 11):
		var ut: Array = []
		if lv == 5:
			ut = ["tower_ranger", "tower_elf"]
		elif lv == 6:
			ut = ["tower_arcane_wizard", "tower_paladin"]
		elif lv == 7:
			ut = ["tower_musketeer"]
		elif lv == 8:
			ut = ["tower_bfg", "tower_barbarian"]
		elif lv == 9:
			ut = ["tower_sorcerer", "tower_sunray"]
		elif lv == 10:
			ut = ["tower_tesla"]
		Fixture.complete(app.campaign, {"generation": 1, "level_id": lv, "mode": 1, "difficulty": 2, "lives": 20, "result": "victory", "unlock_towers": ut})
	app.campaign.set_upgrade_level("barracks", 6)
	app.campaign.set_upgrade_level("engineers", 6)
	room.open()
	await process_frame

	# Audit all 10 towers overview + all skill tabs.
	for idx in range(room.definition.towers.size()):
		room._action("select_tower", {"index": idx})
		room._action("tower_overview")
		var tname: String = str(room.definition.towers[idx].name)
		var save_ov := tname in ["tower_paladin", "tower_tesla"]
		await capture("03_tower_" + tname + "_overview", save_ov)
		room._action("tower_skills")
		var sk_count: int = room._active_tower_variant(room.definition.towers[idx]).skills.size()
		for sk_idx in range(sk_count):
			room._action("select_skill", {"index": sk_idx})
			var save_sk := (tname == "tower_ranger" and sk_idx == 0) or (tname == "tower_sunray" and sk_idx == 2)
			await capture("04_tower_" + tname + "_skill_%d" % sk_idx, save_sk)
		room._action("tower_overview")

	# 4. Native click test on Enemies bookmark + paper sound check.
	await click_action("tab", {"tab": "creeps"})
	check(room.active_tab == "creeps", "native bookmark click switches to enemies tab")
	await capture("05_creeps_page1_goblin")

	# Unlock representative enemies across page 1 & page 2 (including bosses & specials).
	var seen_map := {}
	for i in range(room.definition.creeps.size()):
		if i < 34 or i >= 64:
			seen_map[str(room.definition.creeps[i].template_name)] = true
	app.campaign.flush_seen(seen_map)

	# Click eb_veznan (index 33) via native input and verify paper sound plays.
	room.queue_redraw()
	await process_frame
	await click_action("select_creep", {"index": 33})
	await create_timer(0.08).timeout
	check(room.selected_creep_index == 33, "native creep thumbnail click selects Veznan")
	check(room.sfx_player.playing, "selecting encyclopedia entry plays paper sound in native audio")
	await capture("06_creeps_page1_veznan")

	# Audit several other unlocked page-1 enemies with specials (troll, juggernaut, demon_mage).
	for idx in [16, 23, 31]:
		room._action("select_creep", {"index": idx})
		await capture("audit_creep_%d" % idx, false)

	# Click page 2 button in dynamic page bar.
	await click_action("page", {"tab": "creeps", "page": 2})
	check(room.creep_page == 2 and room.selected_creep_index == 64, "native page 2 button switches to page 2 and selects first seen entry")
	await capture("07_creeps_page2")

	# Native Escape closes encyclopedia cleanly.
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	Input.parse_input_event(esc)
	await process_frame
	check(not room.visible and app.campaign_map.overlay == "", "native Escape closes encyclopedia")

	# Native right-click closes encyclopedia cleanly.
	app.campaign_map._action("encyclopedia")
	await process_frame
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	right.position = root.get_final_transform() * (Vector2(room.size.x * 0.5, room.size.y * 0.5))
	Input.parse_input_event(right)
	await process_frame
	check(not room.visible and app.campaign_map.overlay == "", "native right-click closes encyclopedia")

	var report := {
		"passed": failures.is_empty(),
		"resolution": suffix,
		"text_boxes_checked": text_checks,
		"failures": failures,
	}
	var report_file := FileAccess.open("res://reports/encyclopedia_visual_" + suffix + ".json", FileAccess.WRITE)
	report_file.store_string(JSON.stringify(report, "  ") + "\n")
	report_file.close()
	print("ENCYCLOPEDIA_VISUAL: ", JSON.stringify(report))
	app.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)


func click_action(action: String, args: Dictionary = {}) -> void:
	room.queue_redraw()
	await process_frame
	var matches: Array = room.hits.filter(func(hit): return hit.action == action and (args.is_empty() or hit.args == args))
	check(not matches.is_empty(), "hit target exists: %s %s" % [action, str(args)])
	if matches.is_empty():
		return
	var pos: Vector2 = root.get_final_transform() * (matches[0].rect.get_center() * room.zoom)
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	Input.parse_input_event(down)
	await process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	Input.parse_input_event(up)
	await process_frame


func capture(label: String, save_image: bool = true) -> void:
	room.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	for audit: Dictionary in room.paint.audit:
		text_checks += 1
		check(audit.fits, "text fits [%s/%s]: %s (lines=%s, size=%s, box=%s, extent=%s)" % [label, str(audit.id), str(audit.text), str(audit.lines), str(audit.font_size), str(audit.box), str(audit.extent)])
		check(Rect2(Vector2.ZERO, room.view_size).grow(1.0).encloses(audit.box), "text on screen [%s/%s]: box=%s view=%s" % [label, str(audit.id), str(audit.box), str(room.view_size)])
	if save_image:
		root.get_texture().get_image().save_png(out_dir.path_join(label + "_" + suffix + ".png"))
