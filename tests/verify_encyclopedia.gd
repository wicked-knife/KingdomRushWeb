extends SceneTree
## Headless logic & integration verification for Dove Encyclopedia, battle seen decoupling,
## no-spoiler locked state, difficulty/upgrade dynamic stats, pagination, and map lifecycle.
const Fixture = preload("res://tests/slot_fixture.gd")
const Progress = preload("res://scripts/services/campaign_progress.gd")
const Slots = preload("res://scripts/services/save_slots.gd")
const Loader = preload("res://scripts/services/encyclopedia_loader.gd")
const Room = preload("res://scripts/map/encyclopedia_room.gd")
const CampaignLevels = preload("res://scripts/services/campaign_levels.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const App = preload("res://scenes/app_root.tscn")

var checks := 0
var failures: Array[String] = []
var temporary := "user://encyclopedia_test_" + str(Time.get_ticks_usec())


func _init() -> void:
	call_deferred("_run")


func check(value: bool, description: String) -> void:
	checks += 1
	if not value:
		failures.append(description)
		push_error(description)


func write(path: String, data: Variant) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()


func victory(level_id: int, unlock_towers: Array = []) -> Dictionary:
	return {
		"generation": 1,
		"level_id": level_id,
		"mode": 1,
		"difficulty": 2,
		"lives": 20,
		"result": "victory",
		"unlock_towers": unlock_towers,
	}


func _run() -> void:
	create_timer(120).timeout.connect(func():
		push_error("Encyclopedia test timeout")
		quit(1)
	)
	DirAccess.make_dir_recursive_absolute(temporary)

	# 1. Loader fail-closed + retry verification.
	var loader := Loader.new()
	root.add_child(loader)
	check(not await loader.initialize("res://data/absent_encyclopedia_manifest.json") and not loader.error_message.is_empty(), "missing manifest fails with retryable error")
	write(temporary + "/bad_enc_manifest.json", {"schema_version": 1, "resources": ["res://data/encyclopedia/missing.png"]})
	check(not await loader.initialize(temporary + "/bad_enc_manifest.json"), "missing atlas resource fails")
	check(await loader.initialize() and loader.loaded, "encyclopedia loader retries and loads cleanly")
	check(loader.definition.towers.size() == 10 and loader.definition.creeps.size() == 68, "KR1 encyclopedia exports 10 towers and 68 creeps")
	loader.queue_free()
	await process_frame

	# 2. Pagination window helper (exact Dove build_page_bar semantics for >11 pages).
	var p1: Array = Room.compute_page_slots(1, 1)
	check(p1.size() == 1 and p1[0].text == "1" and p1[0].selected, "single page bar shows page 1 selected")
	var p2: Array = Room.compute_page_slots(2, 2)
	check(p2.size() == 2 and p2[0].text == "1" and not p2[0].selected and p2[1].text == "2" and p2[1].selected, "two-page KR1 creeps bar highlights page 2")
	var p15_start: Array = Room.compute_page_slots(15, 1)
	check(p15_start.size() == 11 and p15_start[0].text == "<" and not p15_start[0].enabled and p15_start[1].text == "1" and p15_start[9].text == "9" and p15_start[10].text == ">" and p15_start[10].enabled and int(p15_start[10].page) == 10, "15-page window at start has disabled < and > jump +9")
	var p15_mid: Array = Room.compute_page_slots(15, 8)
	check(p15_mid.size() == 11 and p15_mid[0].enabled and int(p15_mid[0].page) == 1 and p15_mid[1].text == "4" and p15_mid[5].text == "8" and p15_mid[5].selected and p15_mid[9].text == "12" and p15_mid[10].enabled and int(p15_mid[10].page) == 15, "15-page window at page 8 centers 4..12 with active arrows")
	var p15_end: Array = Room.compute_page_slots(15, 15)
	check(p15_end.size() == 11 and p15_end[0].enabled and int(p15_end[0].page) == 6 and p15_end[1].text == "7" and p15_end[9].text == "15" and p15_end[9].selected and not p15_end[10].enabled, "15-page window at end clamps 7..15 and disables >")

	# 3. Battle seen decoupling on real existing levels (including bosses and non-notified summons).
	var slot := Progress.new()
	slot.initialize(temporary + "/battle_seen.json")
	check(slot.is_enemy_seen("enemy_goblin") and not slot.is_enemy_seen("eb_juggernaut") and not slot.is_enemy_seen("eb_veznan") and not slot.is_enemy_seen("enemy_skeleton"), "fresh slot starts with template seen only (no backfill)")
	check(not slot.is_tower_unlocked("tower_ranger") and not slot.is_tower_unlocked("tower_tesla"), "fresh slot keeps all KR1 advanced towers locked")

	# Level 6: boss eb_juggernaut + enemy_golem_head + enemy_fat_orc (no notifications) + notified enemy_gargoyle.
	var l6_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(6, 1, 2), slot.data)
	var l6_sim := Sim.new(l6_def, 42)
	for tid: String in ["eb_juggernaut", "enemy_golem_head", "enemy_fat_orc"]:
		l6_sim._spawn_enemy(tid, 0, 0, "test")
		check(l6_sim.seen_enemies.get(tid, false) and not (tid in l6_sim.alerts), "non-notified L6 encyclopedia enemy marks seen without alert: " + tid)
	l6_sim._spawn_enemy("enemy_gargoyle", 0, 0, "test")
	check(l6_sim.seen_enemies.get("enemy_gargoyle", false) and ("enemy_gargoyle" in l6_sim.alerts), "notified enemy marks seen and still triggers alert once")
	l6_sim._spawn_enemy("enemy_gargoyle", 0, 0, "test")
	check(l6_sim.alerts.count("enemy_gargoyle") == 1, "second spawn does not duplicate alert")
	slot.flush_seen(l6_sim.seen_enemies)

	# Level 10: enemy_skeleton, enemy_skeleton_big (no notifications) + ignore_seen_tracker guard.
	var l10_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(10, 1, 2), slot.data)
	l10_def.templates["enemy_demon"].ignore_seen_tracker = true
	var l10_sim := Sim.new(l10_def, 42)
	for tid: String in ["enemy_skeleton", "enemy_skeleton_big"]:
		l10_sim._spawn_enemy(tid, 0, 0, "test")
		check(l10_sim.seen_enemies.get(tid, false), "non-notified KR1 encyclopedia enemy marks seen: " + tid)
	l10_sim._spawn_enemy("enemy_demon", 0, 0, "test")
	check(l10_sim.seen_enemies.get("enemy_demon", false) == l10_def.ui.notifications.has("enemy_demon"), "ignore_seen_tracker skips encyclopedia mark unless explicitly notified")
	l10_def.ui.notifications.erase("enemy_demon_wolf")
	l10_def.templates["enemy_demon_wolf"].ignore_seen_tracker = true
	var l10_ignore_sim := Sim.new(l10_def, 42)
	l10_ignore_sim._spawn_enemy("enemy_demon_wolf", 0, 0, "test")
	check(not l10_ignore_sim.seen_enemies.has("enemy_demon_wolf"), "ignore_seen_tracker prevents seen tracking on non-notified enemy")
	slot.flush_seen(l10_sim.seen_enemies)

	# Level 9 / 5: non-encyclopedia units (enemy_sheep_ground, enemy_spider_tiny) must NOT enter seen_enemies.
	var l5_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(5, 1, 2), slot.data)
	var l5_sim := Sim.new(l5_def, 42)
	l5_sim._spawn_enemy("enemy_spider_tiny", 0, 0, "test")
	check(not l5_sim.seen_enemies.has("enemy_spider_tiny"), "non-encyclopedia enemy_spider_tiny is not marked seen")
	var l9_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(9, 1, 2), slot.data)
	var l9_sim := Sim.new(l9_def, 42)
	l9_sim._spawn_enemy("enemy_sheep_ground", 0, 0, "test")
	l9_sim._spawn_enemy("eb_jt", 0, 0, "test")
	check(not l9_sim.seen_enemies.has("enemy_sheep_ground") and l9_sim.seen_enemies.get("eb_jt", false), "sheep ignored while boss eb_jt marks seen")
	slot.flush_seen(l9_sim.seen_enemies)

	# Level 11 & 12: enemy_demon_imp and eb_veznan.
	var l11_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(11, 1, 2), slot.data)
	var l11_sim := Sim.new(l11_def, 42)
	l11_sim._spawn_enemy("enemy_demon_imp", 0, 0, "test")
	check(l11_sim.seen_enemies.get("enemy_demon_imp", false), "enemy_demon_imp marks seen")
	slot.flush_seen(l11_sim.seen_enemies)

	var l12_def: Dictionary = BattleSetup.create(CampaignLevels.load_definition(12, 1, 2), slot.data)
	var l12_sim := Sim.new(l12_def, 42)
	l12_sim._spawn_enemy("eb_veznan", 0, 0, "test")
	check(l12_sim.seen_enemies.get("eb_veznan", false), "eb_veznan marks seen")
	slot.flush_seen(l12_sim.seen_enemies)

	var reloaded := Progress.new()
	reloaded.initialize(slot.path)
	for tid: String in ["eb_juggernaut", "eb_jt", "eb_veznan", "enemy_fat_orc", "enemy_skeleton", "enemy_skeleton_big", "enemy_demon_imp", "enemy_golem_head"]:
		check(reloaded.is_enemy_seen(tid), "persisted seen survives reload: " + tid)

	# Multi-slot isolation check.
	var slots := Slots.new()
	slots.initialize(temporary + "/slots")
	var s1: RefCounted = slots.select_slot(1)
	s1.flush_seen({"eb_veznan": true})
	var s2: RefCounted = slots.select_slot(2)
	check(s1.is_enemy_seen("eb_veznan") and not s2.is_enemy_seen("eb_veznan"), "seen state stays isolated per save slot")

	# 4. Full App / Map / EncyclopediaRoom modal lifecycle, no-spoiler lock state, dynamic difficulty & upgrades.
	var app := App.instantiate()
	app.settings_path = temporary + "/settings.json"
	app.slots_path = temporary + "/app_slots"
	root.add_child(app)
	await app.menu_ready
	app.menu.start_button.pressed.emit()
	app.menu._select_slot(1)
	await app.map_ready

	var map: Control = app.campaign_map
	check(map.encyclopedia_room == null, "map bootstrap does not instantiate or load encyclopedia")
	map._action("encyclopedia")
	var room: Control = map.encyclopedia_room
	check(room != null and map.overlay == "encyclopedia", "map opens encyclopedia modal")
	while not room.loader.loaded:
		await process_frame
	check(room.active_tab == "towers" and room.selected_tower_index == -1, "fresh slot with all towers locked selects no tower (no spoiler)")

	# Locked tower click must be rejected.
	room._action("select_tower", {"index": 0})
	check(room.selected_tower_index == -1, "clicking locked tower does not reveal details")

	# Camera movement blocked while encyclopedia modal is open.
	var camera: Dictionary = map.snapshot()
	map.pan(Vector2(-120.0, -80.0))
	map.set_map_zoom(2.0, Vector2.ZERO)
	check(map.snapshot() == camera, "encyclopedia modal blocks map pan and zoom")

	# Enemies tab on fresh slot auto-selects enemy_goblin (index 0); locked enemy (index 1) rejected.
	room._action("tab", {"tab": "creeps"})
	check(room.active_tab == "creeps" and room.selected_creep_index == 0 and room.total_pages_for("creeps") == 2, "enemies tab auto-selects pre-seen goblin and has 2 pages")
	room._action("select_creep", {"index": 1})
	check(room.selected_creep_index == 0, "clicking unseen enemy does not switch selection")

	# Page 2 on fresh slot has no seen enemies -> no spoiler (-1).
	room._action("page", {"tab": "creeps", "page": 2})
	check(room.creep_page == 2 and room.selected_creep_index == -1, "enemies page 2 with no seen entries selects nothing")

	# Unlock a page-2 enemy (eb_blackburn is index 67) and verify page 2 auto-selects it.
	app.campaign.flush_seen({"eb_blackburn": true, "eb_veznan": true})
	room._action("page", {"tab": "creeps", "page": 2})
	check(room.selected_creep_index == 67, "enemies page 2 auto-selects newly seen eb_blackburn")

	# Dynamic difficulty reflection on creep stats (enemy_goblin: diff 1 -> 26 HP, diff 4 -> 40 HP).
	var goblin_row: Dictionary = room.definition.creeps[0]
	app.campaign.set_difficulty(1)
	check(room._active_creep_variant(goblin_row).hp == "26", "casual difficulty shows 26 HP for goblin")
	app.campaign.set_difficulty(4)
	check(room._active_creep_variant(goblin_row).hp == "40", "impossible difficulty shows 40 HP for goblin")
	app.campaign.set_difficulty(2)

	# Unlock towers via level progression and test dynamic upgrades + skill view.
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
		Fixture.complete(app.campaign, victory(lv, ut))
	check(app.campaign.is_tower_unlocked("tower_ranger") and app.campaign.is_tower_unlocked("tower_tesla"), "campaign progression unlocks KR1 towers")

	room._action("tab", {"tab": "towers"})
	check(room.selected_tower_index == 0 and room.detail_tower_level == 1, "towers tab selects first unlocked tower")

	# Upgrade engineers 0 -> 6 and verify Tesla damage, reload, and skill price discount update live.
	var tesla_row: Dictionary = room.definition.towers[7]
	var tesla_v0: Dictionary = room._active_tower_variant(tesla_row)
	check(tesla_v0.stats[0].text == "29-53" and tesla_v0.stats[1].text == "2.20" and int(tesla_v0.skills[0].levels[0].price) == 170, "zero-tech Tesla stats match Dove")
	check(app.campaign.set_upgrade_level("engineers", 6), "purchasing engineer lvl 6 succeeds")
	var tesla_v6: Dictionary = room._active_tower_variant(tesla_row)
	check(tesla_v6.stats[0].text == "72-132" and tesla_v6.stats[1].text == "1.98" and int(tesla_v6.skills[0].levels[0].price) == 136, "lvl-6 engineer tech updates Tesla damage, reload, and skill price")

	# Switch into tower skill detail layer 2 and verify skill switching & back button.
	room._action("select_tower", {"index": 7})
	room._action("tower_skills")
	check(room.detail_tower_level == 2 and room.selected_skill_index == 0, "entering skill detail layer 2")
	room._action("select_skill", {"index": 1})
	check(room.selected_skill_index == 1, "switching tower skill tab")
	room._action("tower_overview")
	check(room.detail_tower_level == 1, "returning to tower overview layer 1")

	# Closing & battle round-trip cleanup.
	map.close_overlay()
	check(map.overlay == "" and not room.visible, "closing encyclopedia clears modal state")
	map._action("level", {"id": 1})
	map._action("battle")
	await process_frame
	check(app.battle != null and app.campaign_map == null, "entering battle releases map and encyclopedia room")
	app._return_to_map()
	await app.map_ready
	check(app.campaign_map != null and app.campaign_map.encyclopedia_room == null, "returning to map keeps encyclopedia lazy")

	app.queue_free()
	await process_frame
	await process_frame

	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"towers": 10,
		"creeps": 68,
		"failures": failures,
	}
	write("res://reports/encyclopedia_logic.json", report)
	print("ENCYCLOPEDIA_LOGIC: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
