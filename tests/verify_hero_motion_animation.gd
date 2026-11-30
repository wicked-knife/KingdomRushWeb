extends SceneTree
## Focused regression verification for hero movement trajectory, render interpolation,
## flip stability, animation lifecycle (Alleria/Elora/Ingvar), idle_flip, and confirm_feedback.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const BattleSetup = preload("res://scripts/services/battle_setup.gd")
const Battle = preload("res://scripts/battle/battle_view.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")
const Grid = preload("res://scripts/battle/dove_grid_path.gd")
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
		push_error("HERO_MOTION_ANIM FAIL: " + label)

func _slot(selected: Array) -> Dictionary:
	return {
		"schema_version": 3,
		"last_generation": "kr1",
		"levels": {"kr1": {1: {"stars": 3, 1: 2}}},
		"upgrades": {"kr1": {"list_id": "1", "levels": {"archers": 0, "barracks": 0, "mages": 0, "engineers": 0, "rain": 0, "reinforcements": 0}}},
		"heroes": {"selected": selected},
		"seen": {},
		"locked_towers": [],
	}

func _create_battle(app: Control, level_id: int, selected: Array) -> Control:
	var def := BattleSetup.create(Levels.load_definition(level_id, 1, 2), _slot(selected))
	check(not def.is_empty(), "BattleSetup creates level %d with %s: %s" % [level_id, str(selected), BattleSetup.last_error])
	var battle: Control = Battle.new()
	app.add_child(battle)
	battle.initialize(app.loader, app.audio, def)
	battle.set_process(false)
	battle.set_process_input(false)
	battle.pointer = Vector2(-1000, -1000)
	battle.sim.notices.clear()
	battle.sim.alerts.clear()
	battle.sim.towers.clear()
	battle.sim.enemies.clear()
	return battle

func _redraw(battle: Control) -> void:
	battle.queue_redraw()
	await process_frame
	await process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw

func _hero(sim, template: String) -> Dictionary:
	for s: Dictionary in sim.soldiers:
		if s.has("hero") and s.template == template:
			return s
	return {}

func _frame_in_range(frame_name: String, prefix: String, lo: int, hi: int) -> bool:
	if not frame_name.begins_with(prefix): return false
	var tail := frame_name.trim_prefix(prefix)
	if not tail.is_valid_int(): return false
	var idx := tail.to_int()
	return idx >= lo and idx <= hi

func _run() -> void:
	create_timer(120).timeout.connect(func(): push_error("HERO_MOTION_ANIM timeout"); quit(1))
	var is_native := DisplayServer.get_name() != "headless"
	var res := "%dx%d" % [int(root.size.x), int(root.size.y)]
	var tmp := "user://hero_motion_anim_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var app: Control = App.instantiate()
	app.settings_path = tmp + "/settings.json"
	app.slots_path = tmp + "/saves"
	root.add_child(app)
	await app.menu_ready
	app.menu.hide()
	app.menu.set_process_input(false)

	# Scenario 1: Render interpolation (prev_pos -> pos) on advance() vs exact pos on step() + teleport guard
	scenarios += 1
	var b1 := _create_battle(app, 1, ["hero_malik", "hero_alleria"])
	var sim1 = b1.sim
	for _i in range(30): sim1.step()
	var malik := _hero(sim1, "hero_malik")
	var alleria := _hero(sim1, "hero_alleria")
	var road: Array = sim1.data.paths.paths[0][0]
	var start_pt: Vector2 = sim1.vec(road[15])
	var end_pt: Vector2 = sim1.vec(road[110])
	malik.pos = start_pt; malik.prev_pos = start_pt; malik.dest = start_pt; malik.rally_center = start_pt
	check(sim1.command("move_hero", {"id": malik.id, "pos": end_pt}), "Malik Level 1 move_hero accepted")
	sim1.step()
	check(is_equal_approx(float(sim1.render_alpha), 1.0), "direct sim.step() sets render_alpha = 1.0")
	check(b1._render_pos(malik).is_equal_approx(malik.pos), "render_alpha=1.0 draws exact sim pos")
	# Advance half a tick (sub-frame interpolation)
	sim1.advance(sim1.STEP * 0.5)
	check(is_equal_approx(float(sim1.render_alpha), 0.5), "advance(0.5*STEP) sets render_alpha = 0.5")
	var expected_mid: Vector2 = malik.prev_pos.lerp(malik.pos, 0.5)
	check(b1._render_pos(malik).distance_to(expected_mid) < 0.001, "sub-tick _render_pos interpolates midpoint between prev_pos and pos")
	b1.selected_unit = int(malik.id)
	await _redraw(b1)
	var malik_draws: Array = b1.draw_list.filter(func(d): return str(d.frame).begins_with("hero_reinforce_"))
	check(not malik_draws.is_empty() and malik_draws[0].pos.distance_to(expected_mid) < 0.01, "BattleView draw_list renders interpolated hero position")
	var marker_draws: Array = b1.draw_list.filter(func(d): return str(d.frame).begins_with("selected_"))
	check(not marker_draws.is_empty() and marker_draws[0].pos.distance_to(expected_mid + sim1.vec(sim1.templates.hero_malik.unit.marker_offset)) < 0.01, "selection marker tracks interpolated hero position")
	# Teleport guard (>50px single-tick jump does not smear)
	var saved_prev: Vector2 = malik.prev_pos
	malik.prev_pos = malik.pos + Vector2(120.0, 0.0)
	check(b1._render_pos(malik).is_equal_approx(malik.pos), "teleport guard prevents smearing across >50px jumps")
	malik.prev_pos = saved_prev
	b1.selected_unit = 0

	# Scenario 2: Vertical road walk zero flip oscillation & zero waypoint overshoot (Malik + Alleria) + slowed horizontal flip
	scenarios += 1
	for hero_info in [[malik, "hero_malik"], [alleria, "hero_alleria"]]:
		var h: Dictionary = hero_info[0]
		var hname: String = hero_info[1]
		h.hero_phase = "active"; h.move_immune = 0
		h.pos = start_pt; h.prev_pos = start_pt; h.dest = start_pt; h.rally_center = start_pt; h.flip = false
		var wps: Array = Grid.new().waypoints(sim1.data.terrain, start_pt, start_pt, end_pt, int(sim1.templates[hname].nav_grid.valid_terrains))
		var poly: Array[Vector2] = [start_pt]
		for p: Vector2 in wps: poly.append(p)
		if poly[-1] != end_pt: poly.append(end_pt)
		check(sim1.command("move_hero", {"id": h.id, "pos": end_pt}), "%s vertical road move accepted" % hname)
		var flip_changes := 0
		var last_flip: bool = h.flip
		var max_off := 0.0
		var arrived := false
		for _t in range(250):
			sim1.step()
			if bool(h.flip) != last_flip:
				flip_changes += 1
				last_flip = bool(h.flip)
			var best := INF
			for i in range(poly.size() - 1):
				best = minf(best, h.pos.distance_to(Geometry2D.get_closest_point_to_segment(h.pos, poly[i], poly[i + 1])))
			max_off = maxf(max_off, best)
			if h.hero_phase != "moving":
				arrived = true
				break
		check(arrived and h.pos.is_equal_approx(end_pt) and h.state == "idle" and int(h.move_immune) == 0, "%s arrives cleanly into idle without 1-tick delay" % hname)
		check(flip_changes <= 2, "%s vertical road walk has no flip oscillation (changes=%d)" % [hname, flip_changes])
		check(max_off <= 0.01, "%s stays on waypoint polyline without overshoot (max_off=%.4f)" % [hname, max_off])
	# Pure vertical column walk has strictly 0 flip changes
	malik.hero_phase = "active"; malik.move_immune = 0
	var v_start: Vector2 = sim1.vec(road[15])
	var v_end: Vector2 = sim1.vec(road[30])
	malik.pos = v_start; malik.dest = v_start; malik.rally_center = v_start; malik.flip = false
	check(sim1.command("move_hero", {"id": malik.id, "pos": v_end}), "Malik pure vertical column move accepted")
	var pure_v_flips := 0
	var pure_v_last: bool = malik.flip
	for _t in range(120):
		sim1.step()
		if bool(malik.flip) != pure_v_last:
			pure_v_flips += 1
			pure_v_last = bool(malik.flip)
		if malik.hero_phase != "moving": break
	check(pure_v_flips == 0, "pure vertical column walk triggers 0 flips (got %d)" % pure_v_flips)
	# Heavily slowed purely horizontal movement still flips cleanly
	malik.pos = Vector2(300, 300); malik.dest = Vector2(280, 300); malik.waypoints = []; malik.flip = false; malik.erase("walk_point")
	sim1.Heroes.step_waypoints(malik, 0.5)
	check(malik.flip == true, "slowed horizontal step left (0.5 px) still flips left")
	malik.dest = Vector2(320, 300); malik.waypoints = []; malik.erase("walk_point")
	sim1.Heroes.step_waypoints(malik, 0.5)
	check(malik.flip == false, "slowed horizontal step right (0.5 px) still flips right")

	# Scenario 3: Stun while moving cleans up move_immune/vis.bans + melee slot arrival faces enemy immediately
	scenarios += 1
	malik.hero_phase = "active"; malik.pos = start_pt; malik.dest = start_pt; malik.rally_center = start_pt; malik.move_immune = 0
	check(sim1.command("move_hero", {"id": malik.id, "pos": end_pt}), "Malik move before stun accepted")
	sim1.step()
	check(malik.hero_phase == "moving" and int(malik.move_immune) > 0, "Malik enters moving with move_immune")
	malik.stun_count = 1
	sim1.step()
	check(malik.hero_phase == "active" and int(malik.move_immune) == 0 and int(malik.vis.bans) == int(sim1.templates.hero_malik.vis.bans), "stun while moving restores vis.bans and clears move_immune")
	malik.stun_count = 0
	# Melee slot arrival faces target on the arrival tick
	var orc: Dictionary = sim1._spawn_enemy("enemy_goblin", 0, 0)
	orc.pos = Vector2(400, 300); orc.last_dir = Vector2(1, 0); orc.max_hp = 5000.0; orc.hp = 5000.0
	malik.target = orc.id; orc.blockers = [malik.id]; orc.blocker = malik.id
	var slot_pt: Vector2 = sim1.melee_slot(malik, orc)
	malik.pos = slot_pt - Vector2(1.0, 0.0) # moving right to reach slot, while orc is to the LEFT of slot!
	malik.dest = slot_pt; malik.rally_center = slot_pt; malik.flip = false
	sim1.step()
	check(malik.pos.is_equal_approx(slot_pt) and malik.flip == (orc.pos.x < malik.pos.x), "hero immediately faces enemy on melee slot arrival tick")
	sim1.enemies.clear(); sim1._unblock(malik)

	# Scenario 4: Alleria continuous ranged shots have zero 1-tick idle flicker + wildcat smooth waypoints
	scenarios += 1
	for l in range(1, 11):
		alleria.hero.level = l
		sim1.Heroes.level_up(sim1, alleria)
	# Disable multishot & missileshot & callofwild so pure basic bow rapid fire (0.4s / 12 frames) is tested
	sim1.templates.hero_alleria.ranged.attacks[1].disabled = true
	sim1.templates.hero_alleria.ranged.attacks[2].disabled = true
	sim1.templates.hero_alleria.timed_attacks.list[0].disabled = true
	alleria.hero_phase = "active"; alleria.pending = {}; alleria.move_immune = 0
	alleria.pos = Vector2(300, 300); alleria.dest = alleria.pos; alleria.rally_center = alleria.pos
	alleria.ranged_ts = [0, 0, 0]; alleria.last_range_ts = 0
	var dummy: Dictionary = sim1._spawn_enemy("enemy_goblin", 0, 0)
	dummy.pos = Vector2(410, 300); dummy.max_hp = 50000.0; dummy.hp = 50000.0
	var idle_between_shots := 0
	var shots_started := 0
	var prev_state := ""
	for _t in range(42):
		dummy.pos = Vector2(410, 300)
		sim1.step()
		if alleria.state == "shoot" and (prev_state != "shoot" or int(alleria.state_at) == sim1.tick):
			shots_started += 1
		if shots_started >= 1 and alleria.state == "idle":
			idle_between_shots += 1
		prev_state = str(alleria.state)
	check(shots_started >= 3 and idle_between_shots == 0, "Alleria continuous rapid shooting has zero 1-tick idle flicker (shots=%d, idle_ticks=%d)" % [shots_started, idle_between_shots])
	sim1.enemies.clear()
	for _i in range(15): sim1.step()
	check(alleria.state == "idle", "Alleria returns cleanly to idle when no ranged targets remain")

	# Scenario 5: Hero corpse stays opaque until tombstone (Alleria 90t, Elora 60t) + Scenario 6: Elora frostEffect never flips
	scenarios += 2
	b1.queue_free(); await process_frame
	var b2 := _create_battle(app, 13, ["hero_alleria", "hero_elora"])
	var sim2 = b2.sim
	for _i in range(35): sim2.step()
	var al2 := _hero(sim2, "hero_alleria")
	var el2 := _hero(sim2, "hero_elora")
	# Check Elora frostEffect never flips when Elora faces left or right
	for flip_val in [false, true]:
		el2.flip = flip_val
		await _redraw(b2)
		var body_items: Array = b2.draw_list.filter(func(d): return str(d.frame).begins_with("hero_frost_0"))
		var fx_items: Array = b2.draw_list.filter(func(d): return str(d.frame).begins_with("hero_frost_idleEffect"))
		check(not body_items.is_empty() and bool(body_items[0].flip) == flip_val, "Elora body sprite respects flip=%s" % str(flip_val))
		check(not fx_items.is_empty() and bool(fx_items[0].flip) == false, "Elora frostEffect stays unflipped when hero flip=%s" % str(flip_val))
	# Kill Alleria & Elora -> check alpha == 1.0 at tick +55 (old bug faded them out by tick 60!)
	sim2.damage(al2, 9999, 2)
	sim2.damage(el2, 9999, 2)
	for _i in range(55): sim2.step()
	await _redraw(b2)
	var al_corpse: Array = b2.draw_list.filter(func(d): return str(d.frame).begins_with("hero_archer_"))
	var el_corpse: Array = b2.draw_list.filter(func(d): return str(d.frame).begins_with("hero_frost_0"))
	check(not al_corpse.is_empty() and is_equal_approx(al_corpse[0].tint.a, 1.0), "Alleria corpse remains fully opaque (alpha=1.0) before 90-tick tombstone")
	check(not el_corpse.is_empty() and is_equal_approx(el_corpse[0].tint.a, 1.0), "Elora corpse remains fully opaque (alpha=1.0) before 60-tick tombstone")
	for _i in range(40): sim2.step()
	check(al2.hero_phase == "tombstone" and el2.hero_phase == "tombstone", "Both Alleria and Elora transition cleanly to tombstone")

	# Scenario 7: Ingvar Bear death plays toViking (14 frames) before death (8 frames)
	scenarios += 1
	b2.queue_free(); await process_frame
	var b3 := _create_battle(app, 18, ["hero_ingvar", "hero_malik"])
	var sim3 = b3.sim
	for _i in range(35): sim3.step()
	var ing := _hero(sim3, "hero_ingvar")
	var mk3 := _hero(sim3, "hero_malik")
	ing.hero.level = 10; sim3.Heroes.level_up(sim3, ing)
	ing.ancestors_ts_sec = 999.0; ing.bear_ts_sec = -100.0; ing.hp = 200.0
	for _i in range(25): sim3.step()
	check(ing.is_bear and ing.prefix == "hero_ingvar_bear", "Ingvar is in Bear form before lethal damage")
	# Kill Bear Ingvar via instakill (4096 bypasses DAMAGE_BASE_TYPES)
	sim3.damage(ing, 9999, 4096)
	sim3.step()
	await _redraw(b3)
	check(ing.hero_phase == "to_viking" and ing.state == "toViking" and ing.prefix == "hero_ingvar_bear", "Bear Ingvar death enters toViking phase first")
	check(b3.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_viking_", 98, 111)), "Native draw_list renders Bear toViking frames (hero_viking_0098..0111) on Bear death")
	for _i in range(15): sim3.step()
	await _redraw(b3)
	check(ing.prefix == "hero_ingvar" and ing.hero_phase == "death" and ing.state == "death", "Ingvar enters Viking death animation after toViking completes")
	check(b3.draw_list.any(func(d): return _frame_in_range(str(d.frame), "hero_viking_", 240, 247)), "Native draw_list renders Viking death frames (hero_viking_0240..0247) after toViking")
	for _i in range(520): sim3.step()
	check(ing.hero_phase == "active" and ing.hp == ing.max_hp and ing.can_click, "Ingvar respawns cleanly into active Viking form")

	# Scenario 8: Hero idle_flip triggers without mutating sim.rng + hero move triggers confirm_feedback
	scenarios += 1
	var rng_state_before: int = sim3.rng.state
	var idle_flips := 0
	var prev_mk_flip: bool = mk3.flip
	for _i in range(650):
		sim3.step()
		if bool(mk3.flip) != prev_mk_flip:
			idle_flips += 1
			prev_mk_flip = bool(mk3.flip)
	check(idle_flips >= 1, "standing idle hero triggers Dove idle_flip look-around (flips=%d)" % idle_flips)
	check(sim3.rng.state == rng_state_before, "hero idle_flip does not mutate sim.rng state")
	# Confirm feedback frames resolve and hero move uses confirm_fx instead of rally_fx
	for idx in range(1, 12):
		check(not b3._frame("confirm_feedback_%04d" % idx).is_empty(), "confirm_feedback_%04d loads from hero combat bundle" % idx)
	var dest_l18: Vector2 = sim3.vec(sim3.data.paths.paths[0][0][40])
	b3._action("hero_select", {"id": mk3.id})
	await _redraw(b3)
	var click_ev := InputEventMouseButton.new()
	click_ev.position = b3.world(dest_l18) * b3.zoom
	click_ev.button_index = MOUSE_BUTTON_LEFT
	click_ev.pressed = true
	b3._gui_input(click_ev)
	check(not b3.feedback.confirm_fx.is_empty() and b3.feedback.rally_fx.is_empty(), "hero move command triggers confirm_fx (not barrack rally_fx)")
	b3.advance_target_feedback(0.4)
	check(b3.feedback.confirm_fx.is_empty(), "confirm_fx expires cleanly after 11/30s")

	b3.queue_free(); await process_frame
	app.queue_free(); await process_frame
	if DirAccess.dir_exists_absolute(tmp + "/saves"):
		for f in DirAccess.get_files_at(tmp + "/saves"): DirAccess.remove_absolute(tmp + "/saves/" + f)
		DirAccess.remove_absolute(tmp + "/saves")
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_scenarios": scenarios,
		"native": is_native,
		"resolution": res,
		"failures": failures,
		"browser_tested": false,
	}
	preload("res://tests/report_writer.gd").json_file("res://reports/hero_motion_animation_%s.json" % ("native" if is_native else "headless"), report)
	print("HERO_MOTION_ANIM: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
