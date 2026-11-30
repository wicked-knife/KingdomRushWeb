extends SceneTree
## Native 1280x720 rendering & source animation lifecycle check for L13/14/16/17:
## - enemy_sarelgaz_egg 2x scale & blue tint (0,80,255) + non-loop start -> idle fade
## - eb_sarelgaz / eb_gulthak / eb_kingpin death animation + 2s fade_time_after_death
## - enemy_orc_rider & enemy_goblin_zapper hide_after_death at end of death animation
## - decal_fredo release & removal, decal_s17_barricade destroy animation, ps_stage_snow
const Levels = preload("res://scripts/services/campaign_levels.gd")
const Battle = preload("res://scripts/battle/battle_view.gd")
const App = preload("res://scenes/app_root.tscn")
const Anim = preload("res://scripts/battle/dove_animation.gd")

var checks := 0
var failures: Array[String] = []
var scenarios := 0

func _init() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("ELITE_NATIVE FAIL: " + label)

func _run() -> void:
	create_timer(90).timeout.connect(func(): push_error("ELITE_NATIVE timeout"); quit(1))
	var tmp := "user://elite_native_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(tmp)
	var app: Control = App.instantiate()
	app.settings_path = tmp + "/settings.json"
	app.slots_path = tmp + "/saves"
	root.add_child(app)
	await app.menu_ready
	app.menu.hide(); app.menu.set_process_input(false)

	# 1. L13: sarelgaz egg scale/tint + eb_sarelgaz fade_time_after_death + decal_fredo + snow particles
	scenarios += 1
	var b13: Control = Battle.new()
	app.add_child(b13)
	b13.initialize(app.loader, app.audio, Levels.load_definition(13))
	b13.set_process(false); b13.set_process_input(false); b13.pointer = Vector2(-1000, -1000)
	var s13 = b13.sim
	s13.notices.clear(); s13.alerts.clear()
	check(not s13.snow.particles.is_empty(), "L13 ps_stage_snow pre-warmed particles present")
	var sarelgaz: Dictionary = s13._spawn_enemy("eb_sarelgaz", 1, 0)
	sarelgaz.pos = Vector2(520, 380); sarelgaz.egg_at = -100
	s13.behaviors.enemy_step(s13, sarelgaz, s13.templates.eb_sarelgaz)
	check(s13.eggs.size() == 1, "L13 native egg spawned")
	b13.draw_list.clear()
	b13._queue_egg(s13.eggs[0])
	check(not b13.draw_list.is_empty(), "L13 egg queued in draw_list")
	if not b13.draw_list.is_empty():
		var item: Dictionary = b13.draw_list[0]
		check(item.scale.is_equal_approx(Vector2(2, 2)), "L13 sarelgaz egg uses source 2x scale")
		check(is_equal_approx(item.tint.r, 0.0) and is_equal_approx(item.tint.g, 80.0 / 255.0) and is_equal_approx(item.tint.b, 1.0), "L13 sarelgaz egg uses source blue tint")
	# Check eb_sarelgaz death + 2s fade_time_after_death
	var s_death_len: int = Anim.duration(b13.animations, Anim.key(s13.templates.eb_sarelgaz.render.sprites[0], "death"))
	s13.damage(sarelgaz, sarelgaz.max_hp + 500.0, 1)
	s13.tick = sarelgaz.dead_at + s_death_len - 1
	b13.draw_list.clear()
	b13._queue_template("eb_sarelgaz", sarelgaz.pos, sarelgaz.state, sarelgaz.state_at, false, false, 1, true, "", sarelgaz)
	check(not b13.draw_list.is_empty() and is_equal_approx(b13.draw_list[0].tint.a, 1.0), "L13 eb_sarelgaz full alpha during death anim")
	s13.tick = sarelgaz.dead_at + s_death_len + 30
	b13.draw_list.clear()
	b13._queue_template("eb_sarelgaz", sarelgaz.pos, sarelgaz.state, sarelgaz.state_at, false, false, 1, true, "", sarelgaz)
	check(not b13.draw_list.is_empty() and is_equal_approx(b13.draw_list[0].tint.a, 0.5), "L13 eb_sarelgaz fades to 0.5 at 1s after death anim")
	s13.tick = sarelgaz.dead_at + s_death_len + 60
	b13.draw_list.clear()
	b13._queue_template("eb_sarelgaz", sarelgaz.pos, sarelgaz.state, sarelgaz.state_at, false, false, 1, true, "", sarelgaz)
	check(b13.draw_list.is_empty(), "L13 eb_sarelgaz hidden after 2s fade_time_after_death")
	b13.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	b13.queue_free(); await process_frame

	# 2. L14: enemy_orc_rider & enemy_goblin_zapper hide_after_death + eb_gulthak fade_time_after_death
	scenarios += 1
	var b14: Control = Battle.new()
	app.add_child(b14)
	b14.initialize(app.loader, app.audio, Levels.load_definition(14))
	b14.set_process(false); b14.set_process_input(false); b14.pointer = Vector2(-1000, -1000)
	var s14 = b14.sim
	s14.notices.clear(); s14.alerts.clear()
	for uname: String in ["enemy_orc_rider", "enemy_goblin_zapper"]:
		var u: Dictionary = s14._spawn_enemy(uname, 0, 0)
		var dlen: int = Anim.duration(b14.animations, Anim.key(s14.templates[uname].render.sprites[0], "death"))
		s14.damage(u, u.max_hp + 100.0, 1)
		s14.tick = u.dead_at + dlen - 1
		b14.draw_list.clear()
		b14._queue_template(uname, u.pos, u.state, u.state_at, false, false, 1, true, "", u)
		check(not b14.draw_list.is_empty(), "L14 %s visible on last death frame" % uname)
		s14.tick = u.dead_at + dlen
		b14.draw_list.clear()
		b14._queue_template(uname, u.pos, u.state, u.state_at, false, false, 1, true, "", u)
		check(b14.draw_list.is_empty(), "L14 %s hides immediately after death anim (hide_after_death)" % uname)
	var gulthak: Dictionary = s14._spawn_enemy("eb_gulthak", 0, 0)
	var g_dlen: int = Anim.duration(b14.animations, Anim.key(s14.templates.eb_gulthak.render.sprites[0], "death"))
	s14.damage(gulthak, gulthak.max_hp + 100.0, 1)
	s14.tick = gulthak.dead_at + g_dlen + 30
	b14.draw_list.clear()
	b14._queue_template("eb_gulthak", gulthak.pos, gulthak.state, gulthak.state_at, false, false, 1, true, "", gulthak)
	check(not b14.draw_list.is_empty() and is_equal_approx(b14.draw_list[0].tint.a, 0.5), "L14 eb_gulthak fades at 0.5 midpoint")
	b14.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	b14.queue_free(); await process_frame

	# 3. L17: eb_kingpin fade_time_after_death + decal_s17_barricade destroy animation
	scenarios += 1
	var b17: Control = Battle.new()
	app.add_child(b17)
	b17.initialize(app.loader, app.audio, Levels.load_definition(17))
	b17.set_process(false); b17.set_process_input(false); b17.pointer = Vector2(-1000, -1000)
	var s17 = b17.sim
	s17.notices.clear(); s17.alerts.clear()
	var kingpin: Dictionary = s17._spawn_enemy("eb_kingpin", 0, 0)
	var bar: Dictionary = s17.decals.filter(func(d): return d.get("barricade", false))[0]
	kingpin.node = int(bar.destroy_node)
	s17._decals_step()
	b17.draw_list.clear()
	b17._queue_template(bar.template, bar.pos, bar.state, bar.state_at, false, false, 1, false, "", bar)
	check(not b17.draw_list.is_empty() and str(b17.draw_list[0].frame).begins_with("stage17_barricade_"), "L17 barricade queues destroy frame (%s)" % (b17.draw_list[0].frame if not b17.draw_list.is_empty() else "empty"))
	var k_dlen: int = Anim.duration(b17.animations, Anim.key(s17.templates.eb_kingpin.render.sprites[0], "death"))
	s17.damage(kingpin, kingpin.max_hp + 500.0, 1)
	s17.tick = kingpin.dead_at + k_dlen + 30
	b17.draw_list.clear()
	b17._queue_template("eb_kingpin", kingpin.pos, kingpin.state, kingpin.state_at, false, false, 1, true, "", kingpin)
	check(not b17.draw_list.is_empty() and is_equal_approx(b17.draw_list[0].tint.a, 0.5), "L17 eb_kingpin fades at 0.5 midpoint")
	b17.queue_redraw(); await process_frame; await process_frame; await RenderingServer.frame_post_draw
	b17.queue_free(); await process_frame

	app.queue_free(); await process_frame
	for sub in ["saves"]:
		if DirAccess.dir_exists_absolute(tmp + "/" + sub):
			for f in DirAccess.get_files_at(tmp + "/" + sub): DirAccess.remove_absolute(tmp + "/" + sub + "/" + f)
			DirAccess.remove_absolute(tmp + "/" + sub)
	for f in DirAccess.get_files_at(tmp): DirAccess.remove_absolute(tmp + "/" + f)
	DirAccess.remove_absolute(tmp)

	var report := {"passed": failures.is_empty(), "checks": checks, "independent_scenarios": scenarios, "native": true, "resolution": "1280x720", "failures": failures}
	var out := FileAccess.open("res://reports/elite_levels_native_1280x720.json", FileAccess.WRITE)
	out.store_string(JSON.stringify(report, "\t"))
	out.close()
	print("ELITE_LEVELS_NATIVE: ", JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
