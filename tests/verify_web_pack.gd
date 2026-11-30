extends SceneTree
## Verify the mounted pack itself, rather than accidentally resolving files from the dev tree.

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	# A script error can abort this method without exiting the SceneTree.
	# Keep an isolated failed check from leaving its OS.execute parent waiting forever.
	create_timer(120.0).timeout.connect(func():
		push_error("Isolated PCK verification did not finish within 120 seconds")
		quit(1))
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Pass the exported PCK after --")
		quit(1)
		return
	# Spawn an isolated resource namespace so missing files cannot fall back to the workspace.
	if args.size() == 1:
		var folder := ProjectSettings.globalize_path("res://build/pack_check")
		DirAccess.make_dir_recursive_absolute(folder)
		var ignore := FileAccess.open(ProjectSettings.globalize_path("res://build/.gdignore"), FileAccess.WRITE)
		ignore.close()
		var project := FileAccess.open(folder + "/project.godot", FileAccess.WRITE)
		project.store_string("config_version=5\n")
		project.close()
		DirAccess.copy_absolute(get_script().resource_path, folder + "/verify.gd")
		var output: Array = []
		var result := OS.execute(OS.get_executable_path(), ["--headless", "--path", folder, "--script", folder + "/verify.gd", "--", args[0], "isolated"], output, true)
		for line: String in output:
			print(line)
		quit(result)
		return
	if not ProjectSettings.load_resource_pack(args[0]):
		push_error("Unable to mount " + args[0])
		quit(1)
		return
	# This checker validates the complete exported union. Cold boot and selective
	# mounting are checked separately, so source files cannot hide missing packs.
	var index_path := "res://data/web_packs.json"
	if FileAccess.file_exists(index_path):
		var pack_index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(index_path))
		for pack: Dictionary in pack_index.packs.values():
			var path: String = args[0].get_base_dir().path_join(pack.url)
			if FileAccess.get_sha256(path) != pack.sha256 or not ProjectSettings.load_resource_pack(path, false):
				push_error("Unable to verify/mount " + path)
				quit(1)
				return
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/menu_manifest.json"))
	var expected: Array = [manifest.catalog, manifest.locale, manifest.sounds, manifest.font, manifest.background]
	expected.append("res://data/save/definition.json")
	expected.append("res://data/upgrades/definition.json")
	expected.append_array(manifest.get("fonts", [manifest.font]))
	expected.append(manifest.font_roles)
	expected.append_array(manifest.scenes)
	expected.append_array(manifest.scripts)
	expected.append_array(manifest.textures)
	expected.append_array(manifest.audio.values())
	expected.append_array(manifest.atlases.values())
	var content: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/campaign_content.json"))
	expected.append("res://data/campaign_content.json")
	expected.append_array(content.runtime_scripts)
	expected.append_array(content.controllers.values())
	for entry: Dictionary in content.levels.values():
		var base := "res://data/%s/" % entry.folder
		var level: Dictionary = _read_json(base + "manifest.json")
		expected.append_array(level.resources)
		expected.append_array(level.data)
		expected.append(base + "manifest.json")
		for bucket: Variant in level.get("shared_groups", []):
			var shared_base := "res://data/battle_shared/%s/" % str(bucket)
			var shared: Dictionary = _read_json(shared_base + "manifest.json")
			expected.append_array(shared.resources)
			expected.append_array(shared.data)
			expected.append(shared_base + "manifest.json")
	var campaign_map: Dictionary = _read_json("res://data/map_kr1/manifest.json")
	expected.append_array(campaign_map.resources)
	expected.append_array(campaign_map.data)
	expected.append("res://data/map_kr1/manifest.json")
	var heroes: Dictionary = _read_json("res://data/heroes/manifest.json")
	expected.append_array(heroes.resources)
	expected.append_array(heroes.data)
	expected.append("res://data/heroes/manifest.json")
	var encyclopedia: Dictionary = _read_json("res://data/encyclopedia/manifest.json")
	expected.append_array(encyclopedia.resources)
	expected.append_array(encyclopedia.data)
	expected.append("res://data/encyclopedia/manifest.json")
	for entry: Dictionary in content.get("combat_heroes",{}).values():
		var base: String="res://data/"+entry.folder+"/"
		var combat: Dictionary=_read_json(base+"manifest.json")
		expected.append_array(combat.resources);expected.append_array(combat.data);expected.append(base+"manifest.json")
	if content.levels.has("12"):
		var end_manifest:Dictionary=_read_json("res://data/kr1_end/manifest.json")
		expected.append_array(end_manifest.resources);expected.append_array(end_manifest.data);expected.append("res://data/kr1_end/manifest.json")
	var allowed_data := expected.duplicate()
	allowed_data.append("res://data/menu_manifest.json")
	var failures: Array[String] = []
	for path: String in expected:
		if path.ends_with(".json"):
			if not _json_exists(path):
				failures.append("Missing JSON: " + path)
		elif not ResourceLoader.exists(path):
			failures.append("Missing resource: " + path)
	if not failures.is_empty():
		_finish(args[0], failures)
		return
	for path: String in expected:
		if not path.ends_with(".gd"):
			continue
		var script := load(path) as Script
		if script == null or not script.can_instantiate():
			failures.append("Exported script dependencies failed to load: " + path)
			_finish(args[0], failures)
			return
	if load("res://scenes/app_root.tscn") == null:
		failures.append("Exported main scene or script dependencies failed to load")
		_finish(args[0], failures)
		return
	var upgrades = load("res://scripts/battle/dove_upgrades.gd")
	var setup = load("res://scripts/services/battle_setup.gd")
	if upgrades == null or setup == null or upgrades.definition().techs.size()!=36: failures.append("Default technology registry missing in pack")
	if load("res://scripts/map/upgrades_room.gd")==null: failures.append("Technology room missing in pack")
	var progress_script = load("res://scripts/services/campaign_progress.gd")
	var smoke_path := args[0].get_base_dir() + "/slot_smoke.json"
	var session = progress_script.new(); session.initialize(smoke_path)
	if not progress_script.valid(progress_script.read_json("res://data/save/definition.json").template) or session.max_stars != 660:
		failures.append("Unified slot template or source star total missing")
	session.data.last_victory = {"gen_id": "kr1", "level_idx": 1, "level_mode": 1, "level_difficulty": 2, "stars": 3, "unlock_towers": ["tower_ranger"]}
	var settlement: Dictionary = session.enter_map()
	if session.record(1).get(1, 0) != 2 or settlement.unlocked != [2] or session.data.has("last_victory") or "tower_ranger" in session.data.locked_towers:
		failures.append("Exported unified slot settlement failed")
	if not session.set_upgrade_level("archers",2) or session.upgrade_summary().spent!=2: failures.append("Exported technology purchase failed")
	for suffix in ["", ".tmp", ".bak"]:
		if FileAccess.file_exists(smoke_path + suffix): DirAccess.remove_absolute(smoke_path + suffix)
	var definition: Dictionary = _read_json("res://data/level01/definition.json")
	var hero_definition: Dictionary = _read_json("res://data/heroes/definition.json")
	if hero_definition.get("heroes", []).size() != hero_definition.get("hero_ids", []).size() or hero_definition.get("hero_ids", []).is_empty(): failures.append("Hero roster incomplete")
	if hero_definition.source.commit != content.source.commit or hero_definition.heroes.size()!=95: failures.append("Hero roster does not match current Dove source")
	for id: String in ["hero_zefira","hero_illiana","hero_malik_kr6","hero_osnir","hero_princess"]:
		var matching: Array=hero_definition.heroes.filter(func(row):return row.name==id)
		if matching.size()!=1 or str(matching[0].get("available",{}).get("mode",""))!="level" or str(matching[0].get("available",{}).get("gen",""))!="kr6":failures.append("New hero unlock metadata invalid: "+id)
	if definition.waves.groups.size() != 7 or definition.waves.cash != 270:
		failures.append("First campaign data invalid")
	for atlas_path: String in ["res://data/level01/atlas.json", "res://data/battle_shared/core/atlas.json"]:
		var atlas: Dictionary = _read_json(atlas_path)
		for frame: Dictionary in atlas.frames.values():
			if not ResourceLoader.exists(atlas.texture_directory + frame.sheet):
				failures.append("Missing first-level atlas " + frame.sheet)
	var sim_script = load("res://scripts/battle/level01_sim.gd")
	var hero_levels = load("res://scripts/services/campaign_levels.gd")
	var hero_stage: Dictionary=setup.create(hero_levels.load_definition(3),{"heroes":{"selected":["hero_malik"]}})
	if hero_stage.is_empty():failures.append("Pack hero setup failed")
	else:
		var hero_sim=sim_script.new(hero_stage)
		if hero_sim.soldiers.filter(func(s):return s.has("hero") and s.hero.level==1 and s.hp==450).size()!=1:failures.append("Pack Malik entry failed")
		var hero_art=load("res://scripts/dove_asset_catalog.gd").new("res://data/hero_malik_combat/catalog.json")
		for image: String in ["hero_reinforce_0001","hero_reinforce_0108","hero_reinforce_rocks_0017","hero_portraits_0003"]:
			if hero_art.get_frame("hero_malik_combat",image).is_empty():failures.append("Pack hero image missing "+image)
		if hero_art.get_sound("HeroReinforcementTauntIntro").is_empty():failures.append("Pack hero voice missing")
	var gerald_elora_stage: Dictionary = setup.create(hero_levels.load_definition(13), {"heroes": {"selected": ["hero_gerald", "hero_elora"]}})
	if gerald_elora_stage.is_empty():
		failures.append("Pack Gerald/Elora setup failed")
	else:
		var ge_sim = sim_script.new(gerald_elora_stage)
		if ge_sim.soldiers.filter(func(s): return s.template == "hero_gerald").size() != 1 or ge_sim.soldiers.filter(func(s): return s.template == "hero_elora").size() != 1:
			failures.append("Pack Gerald/Elora dual entry failed")
		var gerald_art = load("res://scripts/dove_asset_catalog.gd").new("res://data/hero_gerald_combat/catalog.json")
		if gerald_art.get_frame("hero_gerald_combat", "hero_barracks_0001").is_empty() or gerald_art.get_sound("HeroPaladinTauntIntro").is_empty():
			failures.append("Pack Gerald art or voice missing")
		var elora_art = load("res://scripts/dove_asset_catalog.gd").new("res://data/hero_elora_combat/catalog.json")
		if elora_art.get_frame("hero_elora_combat", "hero_frost_0001").is_empty() or elora_art.get_sound("HeroFrostTauntIntro").is_empty():
			failures.append("Pack Elora art or voice missing")
	var ingvar_thor_stage: Dictionary = setup.create(hero_levels.load_definition(18), {"heroes": {"selected": ["hero_ingvar", "hero_thor"]}})
	if ingvar_thor_stage.is_empty():
		failures.append("Pack Ingvar/Thor setup failed")
	else:
		var it_sim = sim_script.new(ingvar_thor_stage)
		if it_sim.soldiers.filter(func(s): return s.template == "hero_ingvar").size() != 1 or it_sim.soldiers.filter(func(s): return s.template == "hero_thor").size() != 1:
			failures.append("Pack Ingvar/Thor dual entry failed")
		var ingvar_art = load("res://scripts/dove_asset_catalog.gd").new("res://data/hero_ingvar_combat/catalog.json")
		if ingvar_art.get_frame("hero_ingvar_combat", "hero_viking_0001").is_empty() or ingvar_art.get_sound("HeroVikingTauntIntro").is_empty():
			failures.append("Pack Ingvar art or voice missing")
		var thor_art = load("res://scripts/dove_asset_catalog.gd").new("res://data/hero_thor_combat/catalog.json")
		if thor_art.get_frame("hero_thor_combat", "thor_0001").is_empty() or thor_art.get_sound("HeroThorTauntIntro").is_empty():
			failures.append("Pack Thor art or voice missing")
	for script: String in ["res://scripts/map/dove_map_flag.gd", "res://scripts/battle/battle_wave_flags.gd", "res://scripts/battle/battle_feedback.gd", "res://scripts/battle/battle_victory.gd"]:
		if not ResourceLoader.exists(script) or load(script) == null: failures.append("Interaction script missing: " + script)
	for id: int in content.levels.keys().map(func(key): return int(key)):
		var stage: Dictionary = _read_json("res://data/level%02d/definition.json" % id)
		var expected_entrances := {1:1, 2:1, 3:2, 4:2, 5:3, 6:5, 7:3, 8:4, 9:3, 10:2, 11:2, 12:2, 13:4, 14:3, 15:4, 16:3, 17:5, 18:4, 19:3, 22:5}
		if stage.get("locations", {}).get("entrances", []).size() != expected_entrances.get(id, -1): failures.append("Exported entrances incomplete %d" % id)
		var art = load("res://scripts/dove_asset_catalog.gd").new(stage.level.root + "catalog.json")
		for image: String in ["nextwaveTimer_Full", "nextwaveTimer_0001", "nextwaveTimer_0002", "nextwaveTimer_0020", "nextwaveTimer_glow_0001"]:
			if art.get_frame(stage.level.group, image).is_empty(): failures.append("Exported wave flag art missing: " + image)
		for image: String in ["nextwave_coin_0001", "nextwave_coin_0014", "waveReward_0011", "waveRewardTimer_0011", "waveRewardTimer_0012"]:
			if art.get_frame(stage.level.group, image).is_empty(): failures.append("Exported wave reward art missing: " + image)
		for frame in range(1,15):
			if art.get_frame(stage.level.group, "error_feedback_%04d" % frame).is_empty(): failures.append("Exported invalid-point feedback missing %d/%d" % [id,frame])
		for image: String in ["selected_small", "selected_med", "selected_big", "selected_soldier_small", "pointer_user_power_0001", "pointer_user_power_0002", "special_icons_0000", "power_rank_0001", "power_rank_0002", "button_continue_chains", "button_restart_chains", "victory_star"]:
			if art.get_frame(stage.level.group, image).is_empty(): failures.append("Exported battle UI frame missing %d/%s" % [id,image])
		for image: String in ["build_terrain_0001_over","build_terrain_0002_over","terrain_archer_0001_over","terrain_barrack_0001_over","terrain_mage_0001_over","terrain_artillery_0001_over","tooltip_bg_small"]:
			if art.get_frame(stage.level.group,image).is_empty():failures.append("Exported feedback frame missing %d/%s" % [id,image])
		for family: Array in [["pointer_set_rally",10],["pointer_fireball",32],["pointer_point_orange",10],["rally_feedback",30],["effect_powerbuy",23]]:
			for frame in range(1,int(family[1])+1):
				if art.get_frame(stage.level.group, "%s_%04d" % [family[0],frame]).is_empty(): failures.append("Exported battle UI animation missing %d/%s/%d" % [id,family[0],frame])
		var offsets: Array = stage.ui.get("tower_menu_power_offset",[]).map(func(point):return Vector2(point.x,point.y))
		if offsets != [Vector2(7,-16),Vector2(25,-9),Vector2(31,8)]: failures.append("Exported power rank offsets invalid %d" % id)
		if stage.ui.get("selection_markers",{}).get("rally",{}).get("name","") != "decal_rally_feedback": failures.append("Exported rally marker metadata missing %d" % id)
		var animations: Dictionary = _read_json(stage.level.root + "animations.json")
		if not animations.get("animations",{}).has("decal_rally_feedback"): failures.append("Exported rally marker animation missing %d" % id)
		var placement = sim_script.new(stage)
		if id==12:
			if placement.veznan.boss_id<=0 or placement.veznan.portals.size()!=3:failures.append("Pack twelfth controller missing")
			var ending_art=load("res://scripts/dove_asset_catalog.gd").new("res://data/kr1_end/catalog.json")
			var ending:Dictionary=_read_json("res://data/kr1_end/definition.json")
			if ending.comics.size()!=2 or ending.has("credits"):failures.append("Pack ending structure invalid")
			for comic:Array in ending.comics:
				for page:Dictionary in comic:
					if page.order.is_empty():failures.append("Pack ending layers missing")
					for sprite:Dictionary in page.sprites.values():
						if ending_art.get_frame("kr1_end",sprite.image).is_empty():failures.append("Pack ending frame missing")
		if id==11:
			if placement.layout_spawners.size()!=1:failures.append("Pack eleventh generator missing")
			for name:String in ["enemy_necromancer","enemy_lava_elemental","enemy_skeleton","enemy_skeleton_big","bolt_necromancer"]:
				if not stage.templates.has(name):failures.append("Pack eleventh dependency missing "+name)
			var necro:Dictionary=placement._spawn_enemy("enemy_necromancer",0)
			if not necro.has("necromancer"):failures.append("Pack necromancer coroutine missing")
			if art.get_sound("RockElementalDeath").is_empty():failures.append("Pack lava generator audio missing")
		if id==9:
			placement.notices.clear();placement.gold=100000
			for row:Array in [["1","tower_sorcerer"],["2","tower_sunray"]]:
				if not placement.command("build",{"id":row[0],"type":"mage"}):failures.append("Pack ninth mage build failed")
				placement.tick+=30
				for next:String in ["tower_mage_2","tower_mage_3",row[1]]:
					if not placement.command("upgrade",{"id":row[0],"upgrade_to":next}):failures.append("Pack ninth upgrade failed "+next)
			var jt:Dictionary=placement._spawn_enemy("eb_jt",0)
			placement.damage(jt,jt.hp,1);placement._enemy_step(jt)
			if not jt.get("dying",false) or jt.jt.phase!="death":failures.append("Pack JT lethal interception missing")
			for name:String in ["mod_jt_tower","jt_spawner_aura","soldier_elemental","enemy_sheep_fly","fx_mod_polymorph_sorcerer_big","mod_rocketeer_speed_buff"]:
				if not stage.templates.has(name):failures.append("Pack ninth dependency missing "+name)
		if id==6:
			var preview: Dictionary=placement.power_preview({"template":"tower_arcane_wizard","type":"mage","powers":{"disintegrate":1}},"disintegrate")
			var copy:=""
			for run: Dictionary in preview.runs:copy+=run.text
			if not copy.contains("20→18") or not copy.contains("1098.9→1209.45") or not copy.contains("4.7%"):
				failures.append("Exported safe skill comparison or percentage incorrect: " + copy)
		var grass: Vector2 = {1:Vector2(256,424), 2:Vector2(256,328), 3:Vector2(256,376), 4:Vector2(100,100), 5:Vector2(100,100), 6:Vector2(100,100), 7:Vector2(100,100), 8:Vector2(100,100),9:Vector2(100,100),10:Vector2(100,100),11:Vector2(100,100),12:Vector2(100,100),13:Vector2(100,100),14:Vector2(100,100),16:Vector2(100,100),17:Vector2(100,100)}.get(id, Vector2(100,100))
		if placement.valid_power_point("reinforcements", grass) or not placement.valid_power_point("reinforcements", placement.towers[0].rally): failures.append("Exported troop placement rules invalid %d" % id)
		if id == 2:
			placement.notices.clear(); placement.command("build", {"id":"5", "type":"barrack"})
			var barrack: Dictionary = placement.tower_by_id("5"); placement.tick = barrack.ready
			if not placement.command("rally", {"id":"5", "pos":Vector2(129,150)}) or barrack.rally.distance_to(Vector2(424.8,150)) > 0.002: failures.append("Exported directional rally fallback invalid")
		if art.get_sound("GUICoins").is_empty(): failures.append("Exported wave reward sound missing %d" % id)
		if art.get_sound("GUIQuestCompleted").is_empty(): failures.append("Exported victory fanfare missing %d" % id)
		if art.get_sound("GUISpellRefresh").is_empty(): failures.append("Exported skill refresh sound missing %d" % id)
	var map_definition: Dictionary = _read_json("res://data/map_kr1/definition.json")
	if map_definition.levels.size() != 27 or map_definition.animations.size() != 124:
		failures.append("Generation-one map data incomplete")
	var map_catalog = load("res://scripts/dove_asset_catalog.gd").new("res://data/map_kr1/catalog.json")
	var map_atlas: Dictionary = map_catalog.load_group("map_kr1")
	for frame: Dictionary in map_atlas.frames.values():
		if not ResourceLoader.exists(map_atlas.texture_directory + frame.sheet): failures.append("Missing map atlas " + frame.sheet)
	if map_catalog.get_frame("map_kr1", "map_background_kr1").is_empty(): failures.append("Map background unavailable")
	if map_catalog.get_sound("GUIBuyUpgrade").is_empty(): failures.append("Technology purchase audio missing")
	for tech: Dictionary in upgrades.definition().techs.values():
		if map_catalog.get_frame("map_kr1",tech.image).is_empty(): failures.append("Technology icon missing: "+tech.title)
	var hero_catalog = load("res://scripts/dove_asset_catalog.gd").new("res://data/heroes/catalog.json")
	var hero_atlas: Dictionary = hero_catalog.load_group("heroes")
	for frame: Dictionary in hero_atlas.get("frames", {}).values():
		if not ResourceLoader.exists(hero_atlas.texture_directory + frame.sheet): failures.append("Missing hero atlas " + frame.sheet)
	if hero_catalog.get_frame("heroes", "portrait_notxt_0001").is_empty(): failures.append("Hero portrait unavailable")
	for hero: Dictionary in hero_definition.get("heroes", []):
		if not hero_atlas.lookup.has(hero.thumbnail) or not hero_atlas.lookup.has(hero.portrait) or not map_atlas.lookup.has(hero.map_icon): failures.append("Hero artwork unavailable " + hero.name)
	var enc_definition: Dictionary = _read_json("res://data/encyclopedia/definition.json")
	var enc_catalog = load("res://scripts/dove_asset_catalog.gd").new("res://data/encyclopedia/catalog.json")
	var enc_atlas: Dictionary = enc_catalog.load_group("encyclopedia")
	if enc_definition.get("towers", []).size() != 10 or enc_definition.get("creeps", []).size() != 68:
		failures.append("Encyclopedia KR1 roster incomplete")
	if enc_definition.get("source", {}).get("commit", "") != content.source.commit:
		failures.append("Encyclopedia source does not match current Dove catalog")
	for frame: Dictionary in enc_atlas.get("frames", {}).values():
		if not ResourceLoader.exists(enc_atlas.texture_directory + frame.sheet): failures.append("Missing encyclopedia atlas " + frame.sheet)
	for ui_frame: String in ["encyclopedia_bg", "encyclopedia_frame", "encyclopedia_pageNbr_clean", "encyclopedia_tower_thumbs_lock", "encyclopedia_creep_thumbs_lock"]:
		if enc_catalog.get_frame("encyclopedia", ui_frame).is_empty(): failures.append("Encyclopedia UI frame unavailable: " + ui_frame)
	if enc_catalog.get_sound("GUINotificationPaperOver").is_empty(): failures.append("Encyclopedia paper sound unavailable")
	for tower_row: Dictionary in enc_definition.get("towers", []):
		if not enc_atlas.lookup.has(tower_row.thumbnail) or not enc_atlas.lookup.has(tower_row.portrait): failures.append("Encyclopedia tower artwork unavailable: " + str(tower_row.name))
	for creep_row: Dictionary in enc_definition.get("creeps", []):
		if not enc_atlas.lookup.has(creep_row.thumbnail) or not enc_atlas.lookup.has(creep_row.portrait): failures.append("Encyclopedia creep artwork unavailable: " + str(creep_row.template_name))
	if sim_script == null: failures.append("First-level simulation cannot be loaded")
	else:
		var simulation = sim_script.new(definition)
		if simulation.towers.size() != 8: failures.append("Exported simulation initialization failed")
		var upgraded = sim_script.new(setup.create(definition,session.data),42)
		if upgraded.upgrades.effective.archers!=2 or upgraded.templates.tower_archer_1.tower.price!=67 or simulation.templates.tower_archer_1.tower.price!=70: failures.append("Exported battle setup or zero-technology isolation failed")
		var levels = load("res://scripts/services/campaign_levels.gd")
		for id in levels.ids():
			for mode in [1,2,3]:
				var active: Dictionary=levels.load_definition(id,mode,2)
				if active.is_empty():failures.append("Exported mode dependencies invalid %d/%d" % [id,mode]);continue
				var challenge=sim_script.new(active,42)
				if challenge.data.level.id!=id or challenge.data.level.mode!=mode:failures.append("Exported mode identity invalid %d/%d" % [id,mode])
				var art=load("res://scripts/dove_asset_catalog.gd").new(active.level.root+"catalog.json")
				if art.get_frame(active.level.group,"victoryBadges_notxt_%04d" % {1:2,2:3,3:1}[mode]).is_empty():failures.append("Exported mode victory badge missing %d/%d" % [id,mode])
				if mode==1:continue
				var challenge_gold := {
					2: {1:230, 2:310, 3:400, 4:750, 5:1000, 6:1200, 7:1000, 8:1100, 9:2000, 10:1800, 11:2100, 12:1600, 13:1400, 14:2000, 15:1000, 16:1250, 17:1500, 18:1500, 19:1900, 22:1700},
					3: {1:360, 2:275, 3:660, 4:1500, 5:1500, 6:800, 7:1200, 8:1200, 9:2400, 10:2200, 11:2600, 12:2800, 13:1400, 14:1600, 15:800, 16:1300, 17:1800, 18:1800, 19:2200, 22:3500},
				}
				if challenge.lives!=1 or challenge.gold!=challenge_gold[mode].get(id,-1) or active.waves.groups.size()!=(6 if mode==2 else 1):failures.append("Exported challenge initial state invalid %d/%d" % [id,mode])
				while not challenge.notices.is_empty():challenge.command("confirm")
				for kind: String in sim_script.TYPES:
					if not challenge.tower_locked("tower_build_"+kind):continue
					var empty: Dictionary=challenge.towers.filter(func(t):return t.type=="")[0]
					var gold: int=challenge.gold
					if challenge.command("build",{"id":empty.id,"type":kind}) or challenge.gold!=gold:failures.append("Exported forbidden build accepted %d/%d" % [id,mode])
				if id==6 and mode==3:
					if challenge.towers.filter(func(t):return t.template=="tower_mage_3" and t.spent==0).size()!=2: failures.append("Pack sixth iron free mages invalid")
					if not challenge.command("upgrade",{"id":"8","upgrade_to":"tower_arcane_wizard"}): failures.append("Pack sixth advanced tower transaction failed")
				if id==7 and mode==3:
					if challenge.towers.filter(func(t):return t.template=="tower_barrack_2" and t.spent==0).size()!=3 or not challenge.tower_locked("tower_build_barrack") or not challenge.tower_locked("tower_build_engineer"): failures.append("Pack seventh iron barracks or restrictions invalid")
				if id==8 and mode==3:
					if challenge.tower_by_id("20").template!="tower_mage_2" or challenge.tower_by_id("20").spent!=0 or not challenge.tower_locked("tower_build_archer") or not challenge.tower_locked("tower_build_mage"): failures.append("Pack eighth iron mage or restrictions invalid")
				if id==5 and mode==3:
					if challenge.towers.filter(func(t):return t.template=="tower_archer_3" and t.spent==0).size()!=3:failures.append("Pack fifth iron free archers invalid")
					for site in ["5","7"]:
						if not challenge.command("upgrade",{"id":site,"upgrade_to":"tower_elf"}) or not challenge.command("buy_soldier",{"id":site,"type":"soldier_elf"}):failures.append("Pack fifth iron camp transaction failed "+site)
		for id in [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 16, 17]:
			var stage: Dictionary = levels.load_definition(id)
			if stage.is_empty(): failures.append("Exported campaign dependencies invalid %d" % id); continue
			var campaign = sim_script.new(stage)
			var expected_sites := {2: 7, 3: 12, 4: 15, 5:14, 6:15, 7:11, 8:13, 9:15, 10:14, 11:18, 12:13, 13:14, 14:16, 16:14, 17:15}
			var expected_waves := {2: 7, 3: 11, 4: 13, 5:15, 6:17, 7:16, 8:18, 9:19, 10:19, 11:19, 12:15, 13:20, 14:20, 16:15, 17:15}
			if campaign.towers.size() != expected_sites[id] or campaign.data.waves.groups.size() != expected_waves[id]: failures.append("Exported campaign initialization invalid %d" % id)
			if id == 13:
				for name: String in ["eb_sarelgaz", "enemy_sarelgaz_small", "enemy_sarelgaz_egg", "enemy_spider_bigger_egg", "enemy_spider_small_derived", "decal_fredo"]:
					if not stage.templates.has(name): failures.append("Pack thirteenth dependency missing " + name)
			if id == 14:
				for name: String in ["eb_gulthak", "enemy_orc_rider", "enemy_orc_armored_mad", "enemy_goblin_zapper", "enemy_forest_troll"]:
					if not stage.templates.has(name): failures.append("Pack fourteenth dependency missing " + name)
			if id == 16:
				for name: String in ["enemy_pillager", "enemy_raider", "ball_raider"]:
					if not stage.templates.has(name): failures.append("Pack sixteenth dependency missing " + name)
			if id == 17:
				for name: String in ["eb_kingpin", "kingpin_damage_aura", "decal_s17_barricade"]:
					if not stage.templates.has(name): failures.append("Pack seventeenth dependency missing " + name)
			if id == 8:
				campaign.notices.clear(); campaign.gold=10000
				if campaign.snow.tunnels.size()!=1 or campaign.tower_by_id("91").template!="tower_sasquash_holder": failures.append("Pack eighth tunnel or frozen camp missing")
				for branch: Array in [["09","barrack","tower_barbarian"],["11","engineer","tower_bfg"]]:
					if not campaign.command("build",{"id":branch[0],"type":branch[1]}): failures.append("Pack eighth build failed "+branch[1])
					campaign.tick+=30
					for target: String in ["tower_"+branch[1]+"_2","tower_"+branch[1]+"_3",branch[2]]:
						if not campaign.command("upgrade",{"id":branch[0],"upgrade_to":target}): failures.append("Pack eighth upgrade failed "+target)
					for power: String in campaign.tower_by_id(branch[0]).get("powers",{}):
						if not campaign.command("upgrade_power",{"id":branch[0],"power":power}): failures.append("Pack eighth power failed "+power)
				if not campaign.command("wave"): failures.append("Pack eighth first wave failed")
				while not campaign.notices.is_empty(): campaign.command("confirm")
				if not campaign.command("cast",{"power":"fire","pos":campaign.tower_by_id("91").pos}): failures.append("Pack eighth camp fire rejected")
				for frame in 150:
					while not campaign.notices.is_empty(): campaign.command("confirm")
					campaign.step()
				if campaign.tower_by_id("91").template!="tower_sasquash" or not campaign.command("buy_soldier",{"id":"91","type":"soldier_sasquash"}): failures.append("Pack eighth thaw or hire failed")
				# Run the normal soldier update in the mounted pack, including a locked
				# twister that has no individual cooldown in the source template.
				var contact: Dictionary=campaign._spawn_enemy("enemy_goblin",0)
				contact.node=40;contact.pos=campaign.vec(stage.paths.paths[0][0][40]);contact.hp=100000;contact.stun_count=1
				var barb: Dictionary=campaign._soldier("soldier_barbarian","",0,contact.pos,contact.pos)
				barb.target=contact.id;contact.blockers=[barb.id];contact.blocker=barb.id
				barb.pos=campaign.melee_slot(barb,contact);barb.dest=barb.pos;barb.rallying=false
				campaign.step()
				if barb.advanced_job.is_empty() or barb.advanced_job.kind!="melee" or barb.advanced_job.index!=0:failures.append("Pack eighth normal barbarian attack selection failed")
				for name: String in ["enemy_yeti","enemy_troll_axe_thrower","enemy_troll_chieftain"]:
					var enemy: Dictionary=campaign._spawn_enemy(name,0)
					if not enemy.has("rage_job" if name=="enemy_troll_chieftain" else "mixed_melee_job"): failures.append("Pack eighth enemy coroutine missing "+name)
			if id == 7:
				campaign.notices.clear(); campaign.gold=10000
				if campaign.snow.tunnels.size()!=2 or not campaign.command("build",{"id":"1","type":"archer"}): failures.append("Pack seventh tunnel or build dependencies failed")
				campaign.tick+=30
				for target in ["tower_archer_2","tower_archer_3","tower_musketeer"]:
					if not campaign.command("upgrade",{"id":"1","upgrade_to":target}): failures.append("Pack seventh branch upgrade failed "+target)
				for power in ["sniper","shrapnel"]:
					if not campaign.command("upgrade_power",{"id":"1","power":power}): failures.append("Pack seventh power failed "+power)
			if id == 5:
				campaign.notices.clear()
				if campaign.gold != 700 or not campaign.command("upgrade",{"id":"5","upgrade_to":"tower_elf"}) or not campaign.command("buy_soldier",{"id":"5","type":"soldier_elf"}) or not campaign.command("upgrade",{"id":"4","upgrade_to":"tower_ranger"}): failures.append("Pack fifth camp/ranger transactions failed")
				for tick in range(90): campaign.step()
				if campaign.soldiers.size() != 1 or campaign.gold != 180: failures.append("Pack fifth recruitment failed")
				var mother: Dictionary = campaign._spawn_enemy("enemy_spider_big",0,0)
				mother.egg_at = campaign.tick-1; campaign.Spider.lay(campaign,mother)
				if campaign.eggs.size() != 1: failures.append("Pack fifth egg dependency failed")
			if id == 4:
				campaign.notices.clear(); campaign.gold = 2500
				for kind: String in sim_script.TYPES:
					var site: String = {"archer":"01", "barrack":"02", "mage":"03", "engineer":"04"}[kind]
					if not campaign.command("build", {"id":site, "type":kind}): failures.append("Pack build failed " + kind)
					for tick in range(25): campaign.step()
					for tier in [2, 3]:
						if not campaign.command("upgrade", {"id":site, "upgrade_to":"tower_%s_%d" % [kind,tier]}): failures.append("Pack upgrade failed " + kind)
			var art = load("res://scripts/dove_asset_catalog.gd").new(stage.level.root + "catalog.json")
			if art.get_frame(stage.level.group, stage.level.background).is_empty(): failures.append("Exported campaign background missing %d" % id)
	var background := load(manifest.background) as Texture2D
	if background == null or background.get_size() != Vector2(1920, 1080):
		failures.append("Exported menu background or its atlas dependency failed to load")
	var files: Array[String] = []
	_collect("res://", files)
	files.erase("res://verify.gd")
	files.erase("res://project.godot")
	for path: String in files:
		if path.begins_with("res://assets/") and not path.trim_suffix(".import") in allowed_data:
			failures.append("Unexpected asset: " + path)
		for excluded: String in ["source_assets", "reports", "tests", "tools", "docs"]:
			if path.begins_with("res://" + excluded + "/"):
				failures.append("Excluded directory found: " + path)
	_finish(args[0], failures, content.levels.size() * 3, files)


func _finish(pack_path: String, failures: Array[String], combinations: int = 0, files: Array[String] = []) -> void:
	var report := {"passed": failures.is_empty(), "failures": failures, "mode_combinations_checked": combinations, "files": files}
	var report_path := pack_path.get_base_dir().path_join("pack_files.json")
	var report_file := FileAccess.open(report_path, FileAccess.WRITE)
	if report_file == null:
		push_error("Cannot write PCK verification report: " + report_path)
		quit(1)
		return
	report_file.store_string(JSON.stringify(report, "\t"))
	report_file.close()
	print("WEB_PACK_VERIFICATION: ", "PASS" if failures.is_empty() else JSON.stringify(failures), " (", files.size(), " files)")
	quit(0 if failures.is_empty() else 1)


func _json_exists(path: String) -> bool:
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + ".gz")


func _read_json(path: String) -> Dictionary:
	var text := ""
	if FileAccess.file_exists(path):
		text = FileAccess.get_file_as_string(path)
	elif FileAccess.file_exists(path + ".gz"):
		var raw := FileAccess.get_file_as_bytes(path + ".gz")
		if not raw.is_empty():
			var unpacked := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
			if not unpacked.is_empty():
				text = unpacked.get_string_from_utf8()
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _collect(path: String, output: Array[String]) -> void:
	var directory := DirAccess.open(path)
	directory.include_hidden = true
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if directory.current_is_dir():
				_collect(child, output)
			else:
				output.append(child)
		entry = directory.get_next()
	directory.list_dir_end()
