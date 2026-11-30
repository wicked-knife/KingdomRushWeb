extends SceneTree
## Native window (1280x720) render-queue and lifecycle verification for L15, L18, L19, L22.
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Battle = preload("res://scripts/battle/battle_view.gd")
const App = preload("res://scenes/app_root.tscn")
const Anim = preload("res://scripts/battle/dove_animation.gd")
const Sim = preload("res://scripts/battle/level01_sim.gd")

var checks := 0
var failures: Array[String] = []
var app: Control

func _init() -> void:
	call_deferred("run")

func check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures.append(msg)
		push_error(msg)

func open_battle(level_id: int) -> Control:
	var def: Dictionary = Levels.load_definition(level_id, 1, 2)
	check(not def.is_empty(), "native L%d def loads" % level_id)
	var b := Battle.new()
	app.add_child(b)
	b.initialize(app.loader, app.audio, def)
	b.set_process(false); b.set_process_input(false); b.pointer = Vector2(-1000, -1000)
	b.sim.notices.clear(); b.sim.alerts.clear()
	return b

func redraw(b: Control) -> void:
	b.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw

func run() -> void:
	create_timer(60.0).timeout.connect(func(): push_error("ELITE_MID_NATIVE timeout"); quit(1))
	var tmp := "user://elite_mid_native_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	app = App.instantiate()
	app.settings_path = tmp + "/settings.json"
	app.slots_path = tmp + "/saves"
	root.add_child(app)
	await app.menu_ready
	app.menu.hide(); app.menu.set_process_input(false)

	# Scenario 1 (L18): foreground masks, troll_skater skating frame, decal_scrat 2-layer lifecycle
	var b18 := open_battle(18)
	var ice_pt := Vector2.ZERO
	for pi in range(b18.sim.data.paths.paths.size()):
		for pt: Dictionary in b18.sim.data.paths.paths[pi][0]:
			var v: Vector2 = Sim.vec(pt)
			if (b18.sim._terrain_flags(v) & 2048) != 0 and (b18.sim._terrain_flags(v) & 256) == 0:
				ice_pt = v; break
		if ice_pt != Vector2.ZERO: break
	var skater: Dictionary = b18.sim._spawn_enemy("enemy_troll_skater", 0, 0)
	skater.pos = ice_pt
	b18.sim.step()
	await redraw(b18)
	check(b18.draw_list.any(func(d): return str(d.frame).begins_with("stage_18_000")), "L18 draws foreground mask(s)")
	check(b18.draw_list.any(func(d): return str(d.frame).begins_with("troll_skater_")), "L18 draws troll_skater frame")
	var scrat: Dictionary = b18.sim.decals.filter(func(d): return d.get("scrat", false))[0]
	for _i in range(10): b18.sim.command("decal_click", {"id": scrat.id})
	for _t in range(120): b18.sim.step()
	await redraw(b18)
	check(b18.draw_list.any(func(d): return str(d.frame).begins_with("Stage18_squirrel_ice_")), "L18 draws decal_scrat ice layer after play finishes")
	check(not b18.draw_list.any(func(d): return str(d.frame).begins_with("Stage18_squirrel_") and not str(d.frame).begins_with("Stage18_squirrel_ice_") and not str(d.frame).begins_with("Stage18_squirrel_touch")), "L18 hides decal_scrat layer 1 after play finishes")
	b18.queue_free(); await process_frame

	# Scenario 2 (L19): Ulguk-Hai boss + death fade-out + frozen mushroom click
	var b19 := open_battle(19)
	var ulg: Dictionary = b19.sim._spawn_enemy("eb_ulgukhai", 0, 0)
	var mush: Dictionary = b19.sim.decals.filter(func(d): return d.get("click_play", false))[0]
	b19.sim.command("decal_click", {"id": mush.id})
	await redraw(b19)
	check(b19.draw_list.any(func(d): return str(d.frame).begins_with("TrollBoss_")), "L19 draws Ulguk-Hai sprite")
	check(b19.draw_list.any(func(d): return str(d.frame).begins_with("FrozenMushroom_")), "L19 draws clicked frozen mushroom")
	ulg.ignore_damage = false
	b19.sim.damage(ulg, ulg.hp + 100.0, 1)
	b19.sim.step()
	var death_dur: int = Anim.duration(b19.sim.animations, "eb_ulgukhai_death")
	for _t in range(death_dur + 30): b19.sim.step()
	await redraw(b19)
	var ulg_items: Array = b19.draw_list.filter(func(d): return str(d.frame).begins_with("TrollBoss_"))
	check(not ulg_items.is_empty() and float(ulg_items[0].tint.a) < 0.99 and float(ulg_items[0].tint.a) > 0.0, "L19 Ulguk-Hai fades out over fade_time_after_death=2")
	for _t in range(45): b19.sim.step()
	await redraw(b19)
	check(not b19.draw_list.any(func(d): return str(d.frame).begins_with("TrollBoss_")), "L19 Ulguk-Hai fully hidden after fade_time_after_death")
	b19.queue_free(); await process_frame

	# Scenario 3 (L15): Greenmuck + bomb_greenmuck
	var b15 := open_battle(15)
	var gm: Dictionary = b15.sim._spawn_enemy("eb_greenmuck", 0, 0)
	var s15: Dictionary = b15.sim._soldier("soldier_paladin", "", 0, gm.pos + Vector2(60, 0), gm.pos + Vector2(60, 0))
	s15.max_hp = 2000.0; s15.hp = 2000.0
	gm.greenmuck.shoot_ts = b15.sim.tick - 300
	for _t in range(20): b15.sim.step()
	await redraw(b15)
	check(b15.draw_list.any(func(d): return str(d.frame).begins_with("BossRotten_")), "L15 draws Greenmuck sprite")
	check(b15.draw_list.any(func(d): return str(d.frame).contains("Proyectile_RottenBoss")), "L15 draws bomb_greenmuck projectile")
	b15.queue_free(); await process_frame

	# Scenario 4 (L22): Myconid + enemy_rotten_lesser hide_after_death + preplaced tower_elf__1
	var b22 := open_battle(22)
	var elf_towers: Array = b22.sim.towers.filter(func(t): return str(t.template).begins_with("tower_elf"))
	check(elf_towers.size() == 1 and int(elf_towers[0].get("hired", -1)) == 0 and elf_towers[0].slots.size() == 4, "L22 preplaced tower_elf__1 initializes 4 mercenary slots with hired=0")
	var mc: Dictionary = b22.sim._spawn_enemy("eb_myconid", 0, 0)
	mc.node = 30; mc.pos = Sim.vec(b22.sim.data.paths.paths[0][0][30])
	var shroom: Dictionary = b22.sim._spawn_enemy("enemy_rotten_lesser", 0, 0)
	await redraw(b22)
	check(b22.draw_list.any(func(d): return str(d.frame).begins_with("mushroomBoss_")), "L22 draws Myconid sprite")
	check(b22.draw_list.any(func(d): return str(d.frame).begins_with("mushroom_")), "L22 draws enemy_rotten_lesser sprite")
	b22.sim.damage(shroom, shroom.hp + 50.0, 1)
	for _t in range(45): b22.sim.step()
	await redraw(b22)
	check(not b22.draw_list.any(func(d): return str(d.frame).begins_with("mushroom_")), "L22 enemy_rotten_lesser hides after death animation")
	b22.queue_free(); await process_frame

	var report := {
		"passed": failures.is_empty(),
		"checks": checks,
		"independent_scenarios": 4,
		"resolution": "1280x720",
		"native": true,
		"failures": failures,
		"browser_tested": false,
	}
	preload("res://tests/report_writer.gd").json_file("res://reports/elite_mid_levels_native_1280x720.json", report)
	print("ELITE_MID_LEVELS_NATIVE: ", JSON.stringify(report))
	app.queue_free(); await process_frame
	quit(0 if failures.is_empty() else 1)
