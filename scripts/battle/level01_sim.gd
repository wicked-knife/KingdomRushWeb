extends RefCounted
## Deterministic 30 Hz campaign state. All player actions go through command().
signal event(kind: String, payload: Dictionary)

const STEP := 1.0 / 30.0
const TYPES := ["archer", "barrack", "mage", "engineer"]
const UPGRADES := {"tower_archer_1": "tower_archer_2", "tower_barrack_1": "tower_barrack_2", "tower_mage_1": "tower_mage_2", "tower_engineer_1": "tower_engineer_2",
	"tower_archer_2": "tower_archer_3", "tower_barrack_2": "tower_barrack_3", "tower_mage_2": "tower_mage_3", "tower_engineer_2": "tower_engineer_3"}
const SpriteAnimation = preload("res://scripts/battle/dove_animation.gd")
const Projectile = preload("res://scripts/battle/dove_projectile.gd")
const DamageFactors = preload("res://scripts/battle/dove_damage_factors.gd")
const PowerPreview = preload("res://scripts/battle/dove_power_preview.gd")
const ArrowMissile = preload("res://scripts/battle/dove_arrow_missile.gd")
const Ranger = preload("res://scripts/battle/dove_ranger.gd")
const Modifiers = preload("res://scripts/battle/dove_modifiers.gd")
const Elf = preload("res://scripts/battle/dove_elf.gd")
const Spider = preload("res://scripts/battle/dove_spider.gd")
const Content = preload("res://scripts/services/campaign_levels.gd")
const Controller = preload("res://scripts/battle/dove_level_controller.gd")
const Behaviors = preload("res://scripts/battle/dove_behaviors.gd")
const Targets = preload("res://scripts/battle/dove_targeting.gd")
const EnemyProjectiles = preload("res://scripts/battle/dove_enemy_projectiles.gd")
const Difficulty = preload("res://scripts/battle/dove_difficulty.gd")
const Upgrades = preload("res://scripts/battle/dove_upgrades.gd")
var upgrades := Upgrades.new()
const Heroes = preload("res://scripts/battle/dove_heroes.gd")
var heroes := Heroes.new()
const Snow = preload("res://scripts/battle/dove_snow.gd")
var snow := Snow.new()
var wasteland := Behaviors.Wasteland.new()
var jt := Behaviors.Jt.new()
var veznan := Behaviors.Veznan.new()
var rotten := Behaviors.Rotten.new()
var base_templates: Dictionary
var base_rules: Dictionary
var controller: RefCounted
var behaviors: RefCounted
var modifiers := Modifiers.new()
# Frozen Dove path_db:path_width and game_gui POWER_1 / POWER_2 rules.
const PATH_WIDTH := 42.0
const FIRE_PATH_WIDTH_FACTOR := 1.4285714285714286
const RALLY_TERRAINS := 1 | 2048 # LAND | ICE; cell_is_only excludes all other bits.
const RALLY_MOVE_IMMUNE := 16711679 # DAMAGE_ALL_TYPES & ~DAMAGE_POISON (all/components.lua nav_rally.immune_to).
const FIRE_EXCLUDED_TERRAINS := 4 | 1024 # CLIFF | FAERIE.
const NF_RALLY := 1
const NF_POWER_1 := 128
var data: Dictionary
var templates: Dictionary
var animations: Dictionary
var towers: Array = []
var enemies: Array = []
var soldiers: Array = []
var projectiles: Array = []
var effects: Array = []
var decals: Array = []
var spawn_log: Array = []
var spawn_queue: Array = []
var eggs: Array = []
var pending_entities: Array = []
var spawners: Array = []
var layout_spawners: Array = []
var auras: Array = []
var notices: Array = []
var unlocked := {"reinforcements": false, "fire": false}
var cooldowns := {"reinforcements": 0, "fire": 0}
var rng := RandomNumberGenerator.new()
# Presentation-only PRNG for barrack soldier idle_flip so combat RNG stays untouched.
var soldier_idle_rng := RandomNumberGenerator.new()
var tick := 0
var gold := 270
var lives := 20
var wave := 0
var next_wave_tick := -1
var wave_end_tick := -1
var result := ""
var victory_ready_at := -1
var victory_animation_end := -1
var paused := false
var speed := 1
var accumulator := 0.0
var render_alpha := 1.0
var next_id := 1
var kills := 0
var leaks := 0
var developer_enabled := false
var developer_used := false
var seen_enemies := {}
var alerts: Array[String] = []
var enemy_cells := {}
var cell_for_enemy := {}
var spatial_tick := -1

static var _anim_cache: Dictionary = {}

static func _load_animations(root: String, bundles: Array) -> Dictionary:
	var key := root if bundles.is_empty() else root + "|" + ",".join(bundles)
	if _anim_cache.has(key): return _anim_cache[key]
	if not _anim_cache.has(root):
		_anim_cache[root] = Content.read_json(root + "animations.json").get("animations", {})
	var merged: Dictionary = _anim_cache[root]
	if not bundles.is_empty():
		merged = merged.duplicate(false)
		for base: String in bundles:
			if not _anim_cache.has(base):
				_anim_cache[base] = Content.read_json(base + "animations.json").get("animations", {})
			merged.merge(_anim_cache[base], false)
		_anim_cache[key] = merged
	return merged

func _init(definition: Dictionary = {}, seed_value: int = 1, allow_developer: bool = false) -> void:
	developer_enabled = allow_developer and OS.is_debug_build()
	data = definition.duplicate(true) if not definition.is_empty() else Content.read_json("res://data/level01/definition.json")
	base_templates = data.templates
	base_rules = data.rules
	templates = base_templates
	var catalog := Content.catalog()
	controller = Controller.create(data.level.get("controller", "default"), catalog)
	assert(controller != null, "Missing controller for " + str(data.level))
	var behavior_error := Behaviors.validate(data, catalog)
	assert(behavior_error.is_empty(), behavior_error)
	behaviors = Behaviors.new(data, catalog)
	animations = _load_animations(data.get("level", {}).get("root", "res://data/level01/"), data.get("combat_bundles", []))
	for template_name: String in templates:
		if behaviors.role(template_name) != "arcane": continue
		var animation_error := Behaviors.Arcane.animation_error(templates[template_name], animations)
		assert(animation_error.is_empty(), animation_error)
	reset(seed_value)

func reset(seed_value: int = 1) -> void:
	modifiers.clear(self)
	data.templates = base_templates.duplicate(true)
	data.rules = base_rules.duplicate(true)
	templates = data.templates
	Difficulty.apply(data)
	upgrades.apply(data)
	rng.seed = seed_value
	soldier_idle_rng.seed = (seed_value ^ 0x51a7c3) + 17
	tick = 0; gold = int(data.waves.cash); lives = int(data.waves.lives)
	wave = 0; next_wave_tick = -1; wave_end_tick = -1; result = ""; victory_ready_at = -1; victory_animation_end = -1
	paused = false; speed = 1; accumulator = 0; render_alpha = 1.0; next_id = 1; kills = 0; leaks = 0
	developer_used = false
	towers.clear(); enemies.clear(); soldiers.clear(); projectiles.clear(); effects.clear(); decals.clear(); spawn_queue.clear(); spawn_log.clear()
	eggs.clear()
	pending_entities.clear(); spawners.clear(); auras.clear()
	controller.reset(self)
	wasteland.reset()
	Behaviors.Spawner.reset_layout(self)
	# Dove enables the non-tutorial powers from the first next-wave-sent event,
	# not while the battlefield is still in its pre-wave setup state.
	unlocked = {"reinforcements": false, "fire": false}
	seen_enemies.clear(); alerts.clear()
	seen_enemies.merge(data.get("seen", {}), true)
	enemy_cells.clear(); cell_for_enemy.clear(); spatial_tick = -1
	cooldowns = {"reinforcements": 0, "fire": 0}
	for index in range(data.layout.entities_list.size()):
		var e: Dictionary = data.layout.entities_list[index]
		if e.has("tower.holder_id") and templates.has(e.template):
			var holder: String = e.template if str(e.template).begins_with("tower_holder") else str(data.layout.get("level_terrain_style", "tower_holder_grass"))
			var tower := _holder({"id": str(e["tower.holder_id"]), "pos": vec(e.pos), "rally": vec(e["tower.default_rally_pos"]), "holder": holder})
			if not str(e.template).begins_with("tower_holder"):
				tower.template = e.template; tower.type = "barrack" if templates[e.template].has("barrack") else str(templates[e.template].tower.type)
				tower.inserted = true # Preplaced towers have no purchased investment or insertion sound.
				if templates[e.template].has("unfreeze_upgrade_to"): tower.terrain_base = false
				if behaviors.role(e.template) == "mercenary" and not str(e.template).begins_with("tower_sasquash"):
					Behaviors.Elf.initialize(tower)
				elif templates[e.template].has("barrack"):
					var cap: int = int(templates[e.template].barrack.get("max_soldiers", 3))
					while tower.slots.size() < cap: tower.slots.append(0)
			towers.append(tower)
		elif templates.has(e.template) and templates[e.template].has("soldier"):
			var soldier := _soldier(e.template, "", 0, vec(e.pos), vec(e["nav_rally.center"]))
			soldier.dest = vec(e["nav_rally.pos"]); soldier.rally_center = vec(e["nav_rally.center"])
		elif templates.has(e.template) and (templates[e.template].has("delayed_play") or templates[e.template].template_name == "decal_fish"):
			var fish: bool = templates[e.template].template_name == "decal_fish"
			var d: Dictionary = templates[e.template].get("delayed_play", {"min_delay": 5, "max_delay": 10})
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "clicks": 0, "clicked_at": -1000, "removed": false,
				"state": d.get("idle_animation", ""), "hidden": not d.has("idle_animation"), "fish": fish, "state_at": 0, "next_play": frames(rng.randf_range(d.min_delay, d.max_delay)),
				"flip": rng.randf() < float(d.get("flip_chance", 0)), "alternate": rng.randf() < float(d.get("required_clicks_fx_alt_chance", 0))})
		elif templates.has(e.template) and templates[e.template].template_name == "decal_fredo":
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "clicks": 0, "removed": false, "state": "idle", "hidden": false, "fredo": true, "releasing": false, "state_at": 0, "flip": false, "playback_loop": false})
		elif templates.has(e.template) and templates[e.template].template_name == "decal_s17_barricade":
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "removed": false, "state": "idle", "hidden": false, "barricade": true, "destroyed": false, "destroy_node": int(e.get("destroy_node", 0)), "boss_name": str(templates[e.template].get("boss_name", "eb_kingpin")), "state_at": 0, "flip": false, "playback_loop": false})
		elif templates.has(e.template) and templates[e.template].template_name == "decal_scrat":
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "clicks": 0, "removed": false, "state": "idle", "hidden": false, "scrat": true, "phase": "idle", "state_at": 0, "flip": false, "layers": {1: {"state": "idle", "at": 0, "loop": true, "visible": true}, 2: {"state": "idle", "at": 0, "loop": false, "visible": true}}})
		elif templates.has(e.template) and templates[e.template].has("click_play"):
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "removed": false, "state": "idle", "hidden": false, "click_play": true, "played": false, "state_at": 0, "flip": false, "playback_loop": false})
		elif templates.has(e.template) and templates[e.template].template_name == "decal_demon_portal_big":
			decals.append({"id": index, "template": e.template, "pos": vec(e.pos), "removed": false, "state": "", "hidden": true, "demon_portal": true, "portal_active": false, "out_nodes": e.get("out_nodes", []), "alpha": 0.0, "tween_at": -1000, "skip_tween": true, "state_at": 0, "flip": false})
	upgrades.refresh_mages(self)
	jt.reset()
	snow.reset(self)
	heroes.reset(self)
	veznan.reset(self)
	rotten.reset(self)

static func vec(v: Dictionary) -> Vector2:
	return Vector2(v.x, v.y)

func power_preview(tower: Dictionary, power: String) -> Dictionary:
	return PowerPreview.preview(self, tower, power)

static func frames(seconds: float) -> int:
	return maxi(1, roundi(seconds * 30.0))

static func source_wait_ticks(start: int, seconds: float) -> int:
	var count := maxi(1,floori(seconds*30))
	while float(start+count)/30-float(start)/30 < seconds: count+=1
	return count

static func source_unconditional_wait_ticks(start: int, seconds: float) -> int:
	var count := maxi(1,floori(seconds*30))
	while float(start+count)/30 < float(start)/30+seconds: count+=1
	return count

static func distance(a: Vector2, b: Vector2) -> float:
	var delta := a - b
	return Vector2(delta.x, delta.y / 0.7).length()

func tower_by_id(id: String) -> Dictionary:
	for tower: Dictionary in towers:
		if tower.id == id: return tower
	return {}

func unit_by_id(id: int) -> Dictionary:
	for u: Dictionary in enemies + soldiers:
		if u.id == id: return u
	return {}

func _holder(tower: Dictionary) -> Dictionary:
	return {"id": tower.id, "pos": tower.pos, "rally": tower.rally, "holder": tower.holder,
		"template": tower.holder, "spent": 0, "type": "", "ready": 0, "attack_at": 0,
		"shot_at": -1000, "shot_up": false, "pending": {}, "slots": [0, 0, 0]}

func tower_template(tower: Dictionary) -> Dictionary:
	return templates[tower.template]

func unit_template(unit: Dictionary) -> Dictionary:
	return unit.get("combat_template",templates[unit.template])

func upgrade_options(tower: Dictionary) -> Array[String]:
	if tower.is_empty(): return []
	var raw: Variant = data.get("upgrade_targets", {}).get(tower.template, UPGRADES.get(tower.template, ""))
	var result: Array[String] = []
	for target: String in ([raw] if raw is String else raw):
		if templates.has(target) and target not in result: result.append(target)
	return result

func upgrade_target(tower: Dictionary) -> String:
	var options := upgrade_options(tower)
	return options[0] if options.size() == 1 else ""

func can_rally(tower: Dictionary) -> bool:
	return not tower.is_empty() and tower_template(tower).has("barrack") and (tower.type=="barrack" or int(tower.get("powers",{}).get("elemental",0))>0)

func _tower_period(tower: Dictionary) -> int:
	return frames(tower_template(tower).attacks.list[0].cooldown) + (1 if tower.type == "mage" else 0)

func _melee_period(template: Dictionary) -> int:
	var first: Dictionary = template.melee.attacks[0]
	if first.get("shared_cooldown", false) and template.melee.has("cooldown"):
		return frames(float(template.melee.cooldown))
	return frames(first.cooldown) + (1 if template.template_name in ["soldier_militia", "soldier_footmen", "soldier_knight"] else 0)

func _mode_override() -> Dictionary:
	var mode := int(data.get("level", {}).get("mode", 1))
	var overrides: Array = data.layout.get("level_mode_overrides", [])
	return overrides[mode - 1] if mode > 0 and mode <= overrides.size() and overrides[mode - 1] is Dictionary else {}

func tower_locked(template_name: String) -> bool:
	if template_name in data.layout.get("unlock_towers", []): return false
	return template_name in data.get("slot_locked_towers", []) or template_name in _mode_override().get("locked_towers", [])

func sell_refund(tower: Dictionary) -> int:
	if tower.type == "": return 0
	return int(tower.spent) if wave == 0 else roundi(float(tower.spent) * float(tower_template(tower).tower.refund_factor))

func power_price(tower: Dictionary, power: String) -> int:
	if tower.is_empty() or not tower.get("powers", {}).has(power): return -1
	var spec: Dictionary = tower_template(tower).powers[power]
	return -1 if int(tower.powers[power]) >= int(spec.max_level) else int(spec.price_base if int(tower.powers[power]) == 0 else spec.price_inc)

func command(kind: String, args: Dictionary = {}) -> bool:
	if kind == "pause":
		if result != "": return false
		paused = not paused; return true
	if kind == "speed":
		speed = 2 if speed == 1 else 1; return true
	if result != "": return false
	if kind.begins_with("dev_"):
		if not developer_enabled: return false
		match kind:
			"dev_add_gold": gold += 10000
			"dev_add_lives": lives += 100
			"dev_skip_wave":
				if wave == 0 or not notices.is_empty(): return false
				developer_used = true
				_skip_wave()
			_: return false
		developer_used = true
		return true
	if kind == "confirm":
		if notices.is_empty(): return false
		var notice: String = notices.pop_front()
		if notice == "POWER_REINFORCEMENT": unlocked.reinforcements = true
		if notice == "POWER_FIREBALL": unlocked.fire = true
		event.emit("notice_confirmed", {"notice": notice}); return true
	if paused or not notices.is_empty(): return false
	if kind=="unit_click":
		var unit:Dictionary=unit_by_id(int(args.get("id",0)))
		if unit.is_empty() or unit.hp<=0 or not templates[unit.template].get("ui",{}).get("can_click",false):return false
		unit.click_pending=true;return true
	if kind=="tower_click":
		var id:String=str(args.get("id",""))
		var consumed:bool=jt.tower_click(self,id)
		return veznan.tower_click(id) or consumed
	if kind=="move_hero":return Heroes.move_command(self,unit_by_id(int(args.get("id",0))),args.get("pos",Vector2.ZERO))
	match kind:
		"build":
			var tower := tower_by_id(str(args.get("id", "")))
			var type: String = str(args.get("type", ""))
			if tower.is_empty() or tower.type != "" or type not in TYPES: return false
			if tower_locked("tower_build_" + type) or tower_locked("tower_" + type + "_1"): return false
			var price := int(templates["tower_" + type + "_1"].tower.price)
			if gold < price: return false
			tower.template = "tower_" + type + "_1"; tower.spent = price
			gold -= price; tower.type = type; tower.built_at = tick; tower.ready = tick + frames(float(templates["tower_build_" + type].build_duration)); tower.attack_at = tower.ready
			event.emit("sound", {"id": "GUITowerBuilding"}); return true
		"upgrade":
			var tower := tower_by_id(str(args.get("id", "")))
			var target := str(args.get("upgrade_to", ""))
			if tower.is_empty() or tower.ready > tick or tower.get("blocked",false) or target == "" or target not in upgrade_options(tower) or tower_locked(target): return false
			var t: Dictionary = templates[target]
			var price := int(t.tower.price)
			if gold < price: return false
			var upgraded := _holder(tower)
			upgraded.merge({"type": tower.type, "template": target, "spent": int(tower.spent) + price,
				"ready": tick, "inserted": true}, true)
			behaviors.upgrade_tower(self, tower, upgraded)
			gold -= price
			towers[towers.find(tower)] = upgraded
			upgrades.refresh_mages(self)
			add_effect("fx_tower_buy_dust", tower.pos + Vector2(0, 10))
			event.emit("sound", {"id": t.sound_events.insert}); return true
		"upgrade_power":
			var tower := tower_by_id(str(args.get("id", "")))
			var power := str(args.get("power", ""))
			var price := power_price(tower, power)
			if tower.is_empty() or tower.ready > tick or tower.get("blocked",false) or price < 0 or gold < price: return false
			gold -= price; tower.spent += price; tower.powers[power] += 1
			behaviors.power_upgraded(self, tower, power)
			for item: Dictionary in data.ui.tower_menus.get(str(tower_template(tower).tower.type), []):
				if item.get("action_arg", "") == power:
					for sound: String in item.get("sounds", []): event.emit("sound", {"id":sound})
			return true
		"buy_soldier":
			var tower := tower_by_id(str(args.get("id","")))
			var price: int = behaviors.recruit_price(self,tower,str(args.get("type","")))
			if price < 0 or tower.ready > tick or gold < price: return false
			gold -= price; behaviors.hire(self,tower); return true
		"sell":
			var tower := tower_by_id(str(args.get("id", "")))
			if tower.is_empty() or tower.type == "" or tower.ready > tick or tower.get("blocked",false): return false
			if not tower_template(tower).tower.get("can_be_sold",true) or tower_template(tower).has("unfreeze_upgrade_to"): return false
			gold += sell_refund(tower)
			for s: Dictionary in soldiers.duplicate():
				if s.home != tower.id: continue
				# tower_barrack.remove queues removal, not the death coroutine.
				s.hp = 0; _unblock(s)
				_release_unit_modifiers(int(s.id))
				soldiers.erase(s)
			add_effect("fx_tower_sell_dust", tower.pos)
			towers[towers.find(tower)] = _holder(tower)
			upgrades.refresh_mages(self)
			event.emit("sound", {"id": "GUITowerSell"}); return true
		"rally":
			var tower := tower_by_id(str(args.get("id", "")))
			var point: Vector2 = args.get("pos", Vector2(-999, -999))
			if tower.is_empty() or tower.get("blocked",false) or not can_rally(tower) or tower.ready > tick: return false
			point = resolve_rally_point(tower, point)
			if not point.is_finite(): return false
			tower.rally = point
			var alive_count := 0
			for s: Dictionary in soldiers:
				if s.home == tower.id and s.hp > 0:
					alive_count += 1
					s.dest = _formation(point, s.slot, tower)
					s.rally_center = point
					if Behaviors.AdvancedBarrack.supports(s.template):
						Behaviors.AdvancedBarrack.rally_now(self, s)
					else:
						_unblock(s)
						s.rallying = true
						s.rally_pending = false
						s.pending = {}
						s.healing_cast = {}
						s.melee_end = 0
						s.ranged_until = 0
			if alive_count > 0:
				event.emit("sound", {"id": tower_template(tower).sound_events.get("change_rally_point","BarrackTaunt")})
			return true
		"decal_click":
			for decal: Dictionary in decals:
				if decal.id != int(args.get("id", -1)) or decal.removed: continue
				if decal.get("fredo", false):
					if decal.get("releasing", false): return false
					decal.clicks = int(decal.clicks) + 1
					if int(decal.clicks) >= 8:
						decal.releasing = true
						decal.state = "release"; decal.state_at = tick; decal.playback_loop = false
					else:
						decal.state = "clicked"; decal.state_at = tick; decal.playback_loop = false
					return true
				if decal.get("scrat", false):
					return Behaviors.TrollIce.click_scrat(self, decal)
				if decal.get("click_play", false):
					return Behaviors.TrollIce.click_play_decal(self, decal)
				var d: Dictionary = templates[decal.template].get("delayed_play", {})
				if not d.has("required_clicks"): return false
				decal.clicks += 1; decal.clicked_at = tick
				if decal.clicks >= int(d.required_clicks):
					decal.removed = true
					add_effect(d.required_clicks_fx_alt if decal.alternate else d.required_clicks_fx, decal.pos)
					event.emit("sound", {"id": d.clicked_sound_alt if decal.alternate else d.clicked_sound})
				else: event.emit("sound", {"id": d.click_sound})
				return true
			return false
		"wave":
			if not can_send_wave(): return false
			_start_wave(true); return true
		"cast":
			var power: String = str(args.get("power", ""))
			var point: Vector2 = args.get("pos", Vector2(-999, -999))
			if wave == 0 or not unlocked.get(power, false) or cooldowns.get(power, 0) > 0 or not valid_power_point(power, point): return false
			if power == "reinforcements":
				cooldowns[power] = frames(templates.power_reinforcements_control.cooldown)
				for slot in range(2):
					var s := _soldier(upgrades.reinforcement, "", slot, point + Vector2(-10 + slot * 20, 0), point)
					s.expires = tick + frames(templates.power_reinforcements_control.duration)
				event.emit("sound", {"id": "ReinforcementTaunt"})
			else:
				cooldowns[power] = frames(templates.power_fireball_control.cooldown)
				if not upgrades.get_tech("rain_blazing_skies").is_empty():
					upgrades.cast_fire(self, point)
					return true
				for i in range(int(templates.power_fireball_control.fireball_count)):
					var spread := float(templates.power_fireball_control.max_spread)
					var aim := point + Vector2(rng.randf_range(-spread, spread), rng.randf_range(-spread, spread) * 0.7)
					_projectile("power_fireball", 0, aim + Vector2(-190, 400), aim, 0.9 + i * 0.2)
			return true
	return false

func _release_unit_modifiers(unit_id: int) -> void:
	for modifier: Dictionary in modifiers.active.duplicate():
		if int(modifier.target) == unit_id:
			modifiers._release(self, modifier)
			modifiers.active.erase(modifier)

func _upgrade_garrison(old: Dictionary, upgraded: Dictionary) -> void:
	# tower_utils.upgrade_tower creates fresh, full-health entities, then the new
	# soldier coroutine follows nav_rally.new (which releases its inherited block).
	var type: String = tower_template(upgraded).barrack.soldier_type
	for s: Dictionary in soldiers.duplicate():
		if s.home != old.id: continue
		if s.hp > 0:
			var replacement := _soldier(type, old.id, s.slot, s.pos, old.rally)
			DamageFactors.inherit(self, replacement, upgraded)
			var started: int = s.get("attack_started_at", int(s.attack_at) - _melee_period(templates[s.template]))
			for key in ["dest", "flip", "state", "state_at", "target"]: replacement[key] = s[key]
			replacement.attack_started_at = started
			replacement.attack_at = started + _melee_period(templates[type])
			if Behaviors.AdvancedBarrack.supports(type):
				Behaviors.AdvancedBarrack.insert(self, replacement, upgraded)
				replacement.melee_ts = [started, started]
				if replacement.state == "attack":
					replacement.state = "idle"
					replacement.state_at = tick
			replacement.rally_pending = true
			replacement.dest = _formation(old.rally, s.slot, upgraded)
			upgraded.slots[s.slot] = replacement.id
			for enemy: Dictionary in enemies:
				var index: int = enemy.blockers.find(s.id)
				if index >= 0: enemy.blockers[index] = replacement.id
				if enemy.blocker == s.id: enemy.blocker = replacement.id
		else: _unblock(s)
		_release_unit_modifiers(int(s.id))
		soldiers.erase(s)

func _terrain_flags(point: Vector2) -> int:
	var terrain: Dictionary = data.terrain
	# grid_db:get_coords clamps ceil-based, one-indexed cells to the grid edges.
	var x := clampi(ceili((point.x - float(terrain.ox)) / 16.0) - 1, 0, terrain.grid.size() - 1)
	var y := clampi(ceili((point.y - float(terrain.oy)) / 16.0) - 1, 0, terrain.grid[x].size() - 1)
	return int(terrain.grid[x][y])

func _valid_node_nearby(point: Vector2, width_factor: float, flags: int) -> bool:
	var radius_squared := pow(PATH_WIDTH * width_factor, 2)
	var active: Array = data.paths.get("active", [])
	for pi in range(data.paths.paths.size()):
		if pi < active.size() and active[pi] == false: continue
		# Dove searches the main subpath's nodes, using Euclidean distance (not
		# the combat ellipse or a distance to the interpolated road segments).
		var nodes: Array = data.paths.paths[pi][0]
		for ni in range(nodes.size()):
			if point.distance_squared_to(vec(nodes[ni])) >= radius_squared: continue
			var valid := true
			for invalid in data.layout.get("invalid_path_ranges", []):
				if int(invalid.path_id) == pi + 1 and ni + 1 >= int(invalid.get("from", 1)) and ni + 1 <= int(invalid.get("to", nodes.size())) and (flags & ~int(invalid.get("flags", 0xffffffff))) == 0:
					valid = false; break
			if valid: return true
	return false

func _path_node_valid(path: int, node: int, flags: int) -> bool:
	var nodes: Array = data.paths.paths[path][0]
	if node < 0 or node >= nodes.size() or not data.paths.active[path]: return false
	for invalid: Dictionary in data.layout.get("invalid_path_ranges", []):
		if int(invalid.path_id) == path + 1 and node + 1 >= int(invalid.get("from", 1)) and node + 1 <= int(invalid.get("to", nodes.size())) and (flags & ~int(invalid.get("flags", 0xffffffff))) == 0: return false
	return true

func valid_ground(point: Vector2, terrains: int = RALLY_TERRAINS) -> bool:
	return point.is_finite() and (_terrain_flags(point) & ~terrains) == 0 and _valid_node_nearby(point, 1.0, NF_RALLY)

func _inside_rally_range(center: Vector2, point: Vector2, radius: float) -> bool:
	# U.is_inside_ellipse uses the range-offset center and this source Y factor.
	var delta := point - center
	var y: float = delta.y * 1.42857142857
	return delta.x * delta.x + y * y <= radius * radius

func _valid_rally_point(barrack: Dictionary, center: Vector2, point: Vector2) -> bool:
	return _inside_rally_range(center, point, float(barrack.rally_range)) and (barrack.get("rally_anywhere", false) or valid_ground(point, int(barrack.rally_terrains)))

func resolve_rally_point(tower: Dictionary, point: Vector2) -> Vector2:
	if not point.is_finite() or tower.is_empty() or not can_rally(tower): return Vector2.INF
	var template := tower_template(tower)
	var barrack: Dictionary = template.barrack
	var center: Vector2 = tower.pos + vec(template.tower.range_offset)
	if _valid_rally_point(barrack, center, point): return point
	var direction := point - center
	# PickView:on_down first caps the Euclidean direction at rally_range, then
	# scans 99% down to 1%. Each candidate must pass the ellipse AND road filter.
	if not _inside_rally_range(center, point, float(barrack.rally_range)): direction = direction.normalized() * float(barrack.rally_range)
	for i in range(99, 0, -1):
		var candidate := center + direction * (i / 100.0)
		if _valid_rally_point(barrack, center, candidate): return candidate
	return Vector2.INF

func valid_power_point(power: String, point: Vector2) -> bool:
	if not point.is_finite(): return false
	if power == "reinforcements": return valid_ground(point)
	if power != "fire": return false
	var terrain := _terrain_flags(point)
	# The first four levels have no fn_can_power override. Fire additionally
	# accepts water, and uses a wider path radius than troop deployment.
	return (terrain & FIRE_EXCLUDED_TERRAINS) == 0 and ((terrain & 2) != 0 or _valid_node_nearby(point, FIRE_PATH_WIDTH_FACTOR, NF_POWER_1) or Behaviors.Sasquash.extra_fire_point(self,point) or (controller.has_method("extra_fire_point") and controller.extra_fire_point(point)))

func can_send_wave() -> bool:
	return wave < data.waves.groups.size() and spawn_queue.is_empty() and (wave == 0 or next_wave_tick >= 0)

func advance(delta: float) -> void:
	if paused or not notices.is_empty() or result != "": return
	accumulator += delta * speed
	while accumulator + 0.0000001 >= STEP:
		accumulator -= STEP
		step()
		if result != "" or not notices.is_empty():
			accumulator = 0.0
			render_alpha = 1.0
			return
	render_alpha = clampf(accumulator / STEP, 0.0, 1.0)

func _start_wave(manual: bool) -> void:
	if manual and wave > 0:
		var remaining := maxi(0, roundi(float(next_wave_tick - tick) / 30.0))
		var reward := ceili(remaining * float(data.rules.early_wave_reward_per_second))
		gold += reward
		var cooling_powers: Array[String] = []
		for power: String in cooldowns:
			# Capture the pre-bonus state: a power that becomes ready still gets its FX.
			if unlocked.get(power, false) and cooldowns[power] > 0: cooling_powers.append(power)
			cooldowns[power] = maxi(0, cooldowns[power] - remaining * 30)
		event.emit("reward", {"gold": reward, "seconds": remaining, "powers": cooling_powers})
	wave += 1; next_wave_tick = -1
	if wave == 1:
		var locks: Variant = _mode_override().get("locked_powers", [])
		unlocked.reinforcements = locks.is_empty() or not locks[0]
		unlocked.fire = locks.is_empty() or not locks[1]
	var group: Dictionary = data.waves.groups[wave - 1]
	var end_tick := tick
	for w: Dictionary in group.waves:
		var spawn_tick := tick + int(w.delay)
		for i in range(w.spawns.size()):
			var spawn: Dictionary = w.spawns[i]
			for j in range(int(spawn.max)):
				spawn_tick += int(spawn.interval)
				var type: String = spawn.creep
				if spawn.get("max_same", 0) > 0 and spawn.has("creep_aux") and (j / int(spawn.max_same)) % 2 == 1: type = spawn.creep_aux
				spawn_queue.append({"tick": spawn_tick, "type": type, "path": int(w.path_index) - 1, "subpath": int(spawn.path) - 1 if int(spawn.fixed_sub_path) == 1 else -1, "order": spawn_queue.size()})
			if int(spawn.max) == 0: spawn_tick += int(spawn.interval)
			if i + 1 < w.spawns.size(): spawn_tick += int(spawn.interval_next)
		end_tick = maxi(end_tick, spawn_tick)
		controller.wave_notification(self, w)
		if w.has("notification_second_level"): event.emit("tip", {"id": w.notification_second_level})
	spawn_queue.sort_custom(func(a, b): return a.tick < b.tick if a.tick != b.tick else a.order < b.order)
	wave_end_tick = end_tick
	controller.wave_started(self, group)
	event.emit("wave", {"number": wave})
	event.emit("sound", {"id": "GUINextWaveIncoming"})

func step() -> void:
	if paused or not notices.is_empty() or result != "": return
	render_alpha = 1.0
	for enemy: Dictionary in enemies: enemy.prev_pos = enemy.pos
	for soldier: Dictionary in soldiers: soldier.prev_pos = soldier.pos
	for bullet: Dictionary in projectiles:
		bullet.prev_pos = bullet.pos
		bullet.prev_rotation = float(bullet.get("rotation", 0.0))
	tick += 1
	modifiers.step(self)
	Behaviors.Spawner.flush(self)
	for power: String in cooldowns: cooldowns[power] = maxi(0, cooldowns[power] - 1)
	while not spawn_queue.is_empty() and spawn_queue[0].tick <= tick:
		var spawn: Dictionary = spawn_queue.pop_front()
		_spawn_enemy(spawn.type, spawn.subpath, spawn.path)
	if wave > 0 and spawn_queue.is_empty() and next_wave_tick < 0 and wave < data.waves.groups.size():
		next_wave_tick = wave_end_tick + int(data.waves.groups[wave].interval)
		event.emit("sound", {"id": "GUINextWaveReady"})
	if next_wave_tick >= 0 and tick >= next_wave_tick: _start_wave(false)
	if not notices.is_empty(): return
	controller.step(self)
	jt.step_freezes(self)
	veznan.step(self)
	snow.step(self)
	wasteland.step(self)
	_decals_step()
	behaviors.step_spawners(self)
	heroes.step_auras(self)
	upgrades.refresh_mages(self)
	upgrades.step(self)
	_sync_enemy_cells()
	for tower: Dictionary in towers: _tower_step(tower)
	for soldier: Dictionary in soldiers: _soldier_step(soldier)
	for enemy: Dictionary in enemies: _enemy_step(enemy)
	for bullet: Dictionary in projectiles.duplicate(): _bullet_step(bullet)
	projectiles = projectiles.filter(func(p): return not p.done)
	enemies = enemies.filter(func(e): return not e.get("remove_now",false) and (e.hp > 0 or tick - e.dead_at < frames(templates[e.template].health.dead_lifetime)))
	soldiers = soldiers.filter(func(s): return s.has("hero") or s.hp > 0 or tick - s.dead_at < (60 if templates[s.template].has("reinforcement") else frames(templates[s.template].health.dead_lifetime)))
	effects = effects.filter(func(e): return tick - e.at < e.duration)
	if lives <= 0: _finish("defeat")
	elif controller.can_finish(self):
		# Dove game_gui delays the victory panel by two seconds while play continues.
		if victory_ready_at < 0: victory_ready_at = tick + 60
		if tick >= maxi(victory_ready_at, victory_animation_end): _finish("victory")
	else: victory_ready_at = -1

func _finish(value: String) -> void:
	if result != "": return
	result = value; event.emit("finished", {"result": result})
	if result == "defeat": event.emit("sound", {"id": "GUILooseLife"})

func _skip_wave() -> void:
	spawn_queue.clear()
	for enemy: Dictionary in enemies:
		if enemy.hp > 0: damage(enemy, enemy.hp, 1)
	for soldier: Dictionary in soldiers: _unblock(soldier)
	for tower: Dictionary in towers: tower.pending = {}
	projectiles.clear()
	next_wave_tick = -1; wave_end_tick = tick
	if wave == data.waves.groups.size(): _finish("victory")
	else: _start_wave(false)

func _spawn_enemy(type: String, subpath: int = -1, path: int = 0, origin: String = "wave") -> Dictionary:
	var t: Dictionary = templates[type]
	if subpath < 0: subpath = rng.randi_range(0, data.paths.paths[path].size() - 1)
	var raw_hp: Variant = t.health.hp_max
	var hp_factor: float = 1.0 if raw_hp is Array else float(data.rules.enemy_hp_factor)
	var base_hp: Variant = Difficulty.resolve_table(raw_hp, int(data.level.get("difficulty", 2)))
	var hp := floori(float(base_hp) * hp_factor)
	var spawn_pos := vec(data.paths.paths[path][subpath][0])
	var e := {"id": next_id, "template": type, "hp": float(hp), "max_hp": float(hp), "pos": spawn_pos, "prev_pos": spawn_pos, "path": path, "subpath": subpath, "node": 0, "progress": 0.0, "blocker": 0, "blockers": [], "attack_at": tick, "pending": {}, "state": "walkingDown", "state_at": tick, "dead_at": -1, "flip": false, "last_dir": Vector2.ZERO, "heal_at": tick, "casting": {}}
	next_id += 1; enemies.append(e)
	spawn_log.append({"tick": tick, "type": type, "path": path, "subpath": subpath, "wave": wave, "origin":origin})
	behaviors.enemy_inserted(self,e)
	var ignore_seen: bool = bool(t.get("ignore_seen_tracker", false)) or bool(e.get("ignore_seen_tracker", false))
	var in_encyclopedia: bool = not str(t.get("info", {}).get("encyclopedia_portrait", "")).is_empty()
	if data.ui.notifications.has(type) and not seen_enemies.has(type):
		seen_enemies[type] = true; alerts.append(type)
	if in_encyclopedia and not ignore_seen and not seen_enemies.has(type):
		seen_enemies[type] = true
	return e

func _tower_step(tower: Dictionary) -> void:
	if tower.type in ["","holder_elf"] or tower.ready > tick: return
	if behaviors.tower_step(self, tower): return
	var t: Dictionary = tower_template(tower)
	if tower.ready == tick and not tower.get("inserted", false):
		tower.inserted = true
		event.emit("sound", {"id": t.sound_events.insert})
		add_effect("fx_tower_buy_dust", tower.pos)
	if tower.type == "barrack":
		_barrack_step(tower, t, tower.get("blocked", false))
		return
	var attack: Dictionary = t.attacks.list[0]
	if not tower.pending.is_empty() and tick >= tower.pending.at:
		var target := unit_by_id(tower.pending.target)
		if tower.type == "engineer": target = _target(tower.pos+vec(t.tower.range_offset),float(t.attacks.range),false,attack,true)
		if tower.type in ["archer", "mage"]:
			# Source firing selects flying targets first; ground-only encounters
			# keep the existing target and their deterministic combat baseline.
			var flying := {}
			var nodes_left := INF
			for candidate: Dictionary in enemies:
				if not Targets.matches(self, candidate, attack) or (int(candidate.get("vis", templates[candidate.template].vis).flags) & 128) == 0: continue
				var left: float = data.paths.paths[candidate.path][candidate.subpath].size() - candidate.progress
				if distance(tower.pos + vec(t.tower.range_offset), candidate.pos) <= float(t.attacks.range) and left < nodes_left: flying = candidate; nodes_left = left
			if not flying.is_empty(): target = flying
		if tower.type in ["engineer", "mage"] or (not target.is_empty() and target.hp > 0):
			var offset := vec(tower.pending.offset)
			var bullet: Dictionary = templates[attack.bullet].bullet
			var flight := float(bullet.get("flight_time", 1))
			var aim: Vector2 = tower.pending.aim
			var target_id: int = target.get("id", 0)
			if tower.type == "mage":
				if not target.is_empty() and distance(tower.pos + vec(t.tower.range_offset), target.pos) <= float(t.attacks.range) * 1.1:
					aim = target.pos + vec(unit_template(target).unit.hit_offset)
				else: target_id = 0
			elif not target.is_empty() and target.hp > 0:
				if not bullet.has("flight_time"): flight = distance(tower.pos, target.pos) / float(bullet.get("max_speed", 300))
				if tower.type == "engineer": aim = source_prediction(target,attack.get("node_prediction",false))
				else:
					aim = target.pos + vec(unit_template(target).unit.hit_offset)
					if bullet.get("predict_target_pos", false) and target.blocker == 0: aim += target.last_dir * 30.0 * flight
			_projectile(attack.bullet, target_id, tower.pos + offset, aim, flight, tower)
		tower.pending = {}
	if tower.get("blocked",false): return
	if tick < tower.attack_at or not tower.pending.is_empty(): return
	var target := _target(tower.pos + vec(t.tower.range_offset), float(t.attacks.range), false, attack,tower.type=="engineer")
	if target.is_empty(): return
	var offsets = attack.bullet_start_offset
	var shooter := 0
	if offsets is Array:
		tower.shot_count = int(tower.get("shot_count", 0)) + 1
		shooter = int(tower.shot_count) % offsets.size() if tower.type == "archer" else (0 if target.pos.y > tower.pos.y + float(offsets[0].y) else mini(1, offsets.size() - 1))
	var offset: Dictionary = offsets[shooter] if offsets is Array else offsets
	tower.pending = {"at": tick + frames(attack.shoot_time), "target": target.id, "offset": offset, "aim": _predict(target, float(templates[attack.bullet].bullet.get("flight_time", 1)))}
	if tower.type == "engineer":
		tower.pending.aim = source_prediction(target,attack.get("node_prediction",false))
		tower.pending.at = tick+source_wait_ticks(tick,float(attack.shoot_time))
	if tower.type == "mage": tower.pending.aim = target.pos
	tower.shot_at = tick; tower.shot_up = target.pos.y > tower.pos.y + float(offset.y)
	tower.attack_at = tick + _tower_period(tower)
	if not tower.has("layers"): tower.layers = {}
	for sid in range(1, t.render.sprites.size() + 1):
		var sprite: Dictionary = t.render.sprites[sid - 1]
		if not sprite.get("animated", false): continue
		if tower.type == "archer" and sid != shooter + 3: continue
		var state := "shoot"
		if sprite.has("angles"): state = "shootingUp" if tower.shot_up else "shootingDown"
		var idle := "idleUp" if tower.shot_up else "idleDown"
		tower.layers[sid] = {"state": state, "at": tick, "loop": false, "flip": tower.type == "archer" and target.pos.x < tower.pos.x + float(offset.x), "idle": idle if sprite.has("angles") else "idle"}

func _target(point: Vector2, radius: float, unblocked: bool = false, rule: Dictionary = {}, source_nodes: bool=false) -> Dictionary:
	var best := {}; var remaining := INF
	for e: Dictionary in enemies:
		if not Targets.matches(self, e, rule) or (unblocked and e.blockers.size() >= 3): continue
		var nodes_left: float = data.paths.paths[e.get("path", 0)][e.subpath].size() - (int(e.node) if source_nodes else float(e.progress))
		var mocking: bool=source_nodes and (int(e.get("vis",templates[e.template].vis).flags)&64)!=0
		var previous_mocking: bool=source_nodes and not best.is_empty() and (int(best.get("vis",templates[best.template].vis).flags)&64)!=0
		if distance(point, e.pos) <= radius and (best.is_empty() or mocking and not previous_mocking or mocking==previous_mocking and nodes_left < remaining):
			best = e; remaining = nodes_left
	return best

func _barrack_step(tower: Dictionary, template: Dictionary, blocked: bool = false) -> void:
	var b: Dictionary = template.barrack
	var door: Dictionary = template.render.sprites[2]
	if not tower.has("door_state"):
		tower.door_state = "closed"; tower.door_at = tick
		tower.layers = {3: {"state": "close", "at": tick - SpriteAnimation.duration(animations, SpriteAnimation.key(door, "close")), "loop": false}}
	var missing: Array[int] = []
	if not blocked:
		for slot in range(int(tower.get("hired",b.max_soldiers))):
			if int(tower.slots[slot]) <= 0 and -int(tower.slots[slot]) <= tick: missing.append(slot)
	match tower.door_state:
		"closed":
			if not missing.is_empty():
				tower.door_state = "opening"; tower.door_at = tick
				tower.layers[3] = {"state": "open", "at": tick, "loop": false}
				event.emit("sound", {"id": "GUITowerOpenDoor"})
		"opening":
			if tick - tower.door_at >= SpriteAnimation.duration(animations, SpriteAnimation.key(door, "open")):
				tower.door_state = "open"; tower.door_at = tick
		"closing":
			if tick - tower.door_at >= SpriteAnimation.duration(animations, SpriteAnimation.key(door, "close")): tower.door_state = "closed"
	if tower.door_state == "open":
		for slot in missing:
			var s := _soldier(b.soldier_type, tower.id, slot, tower.pos + vec(b.respawn_offset), tower.rally)
			behaviors.soldier_inserted(self,s,tower)
			tower.slots[slot] = s.id
		if tick - tower.door_at > frames(b.door_hold_time):
			tower.door_state = "closing"; tower.door_at = tick
			tower.layers[3] = {"state": "close", "at": tick, "loop": false}

func _decals_step() -> void:
	for decal: Dictionary in decals:
		if decal.removed: continue
		if decal.get("fredo", false):
			if decal.get("releasing", false):
				var sprite: Dictionary = templates[decal.template].render.sprites[0]
				if tick - int(decal.state_at) >= SpriteAnimation.duration(animations, SpriteAnimation.key(sprite, "release")):
					decal.removed = true
			continue
		if decal.get("barricade", false):
			if not decal.get("destroyed", false):
				var boss_name: String = str(decal.get("boss_name", "eb_kingpin"))
				for e: Dictionary in enemies:
					if e.template == boss_name and e.hp > 0 and int(e.node) + 1 >= int(decal.destroy_node):
						decal.destroyed = true; decal.state = "destroy"; decal.state_at = tick; decal.playback_loop = false
						break
			continue
		if decal.get("scrat", false):
			Behaviors.TrollIce.step_scrat(self, decal)
			continue
		if decal.get("click_play", false):
			continue
		if decal.get("demon_portal", false):
			Behaviors.Rotten.step_demon_portal(self, decal)
			continue
		var d: Dictionary = templates[decal.template].get("delayed_play", {"min_delay": 5, "max_delay": 10, "play_animation": "jump"})
		if not decal.hidden and decal.state == d.play_animation:
			var sprite: Dictionary = templates[decal.template].render.sprites[0]
			if tick - decal.state_at >= SpriteAnimation.duration(animations, SpriteAnimation.key(sprite, d.play_animation)):
				decal.state = d.get("idle_animation", ""); decal.hidden = not d.has("idle_animation"); decal.state_at = tick
				decal.next_play = tick + frames(rng.randf_range(d.min_delay, d.max_delay))
		elif tick >= decal.next_play:
			decal.state = d.play_animation; decal.state_at = tick; decal.hidden = false
			if rng.randf() < float(d.get("flip_chance", 0)): decal.flip = not decal.flip

func add_effect(template_name: String, point: Vector2, extra: Dictionary = {}) -> void:
	if not templates.has(template_name): return
	var lifetime := 1
	var template: Dictionary = templates[template_name]
	for sprite: Dictionary in template.get("render", {}).get("sprites", []):
		lifetime = maxi(lifetime, SpriteAnimation.duration(animations, SpriteAnimation.key(sprite)))
	for property: Dictionary in template.get("tween", {}).get("props", []):
		if property.has("keys"): lifetime = maxi(lifetime, frames(float(property.keys[-1][0])))
	var effect := {"template": template_name, "pos": point, "at": tick, "duration": lifetime}
	effect.merge(extra, true); effects.append(effect)

func source_prediction(e: Dictionary, prediction: Variant) -> Vector2:
	if not prediction: return e.pos
	var seconds := 1.0 if prediction is bool else float(prediction)
	var speed_value: float = e.last_dir.length()*30 if e.blocker == 0 and int(e.get("stun_count",0)) == 0 else 0.0
	var points: Array = data.paths.paths[e.path][e.subpath]
	var node := mini(points.size()-1,int(e.node)+ceili(seconds*speed_value/8.0))
	return vec(points[node])

func _predict(e: Dictionary, seconds: float) -> Vector2:
	if e.blocker != 0: return e.pos
	var points: Array = data.paths.paths[e.get("path", 0)][e.subpath]
	var remaining := seconds * float(templates[e.template].motion.max_speed) * float(data.rules.enemy_speed_factor) * modifiers.speed(e.id, self)
	if int(e.get("stun_count",0)) > 0: return e.pos
	var point: Vector2 = e.pos
	for node in range(int(e.node) + 1, points.size()):
		var dest := vec(points[node]); var length := point.distance_to(dest)
		if length >= remaining: return point.move_toward(dest, remaining)
		remaining -= length; point = dest
	return point

func _soldier(type: String, home: String, slot: int, point: Vector2, rally: Vector2) -> Dictionary:
	var t: Dictionary = templates[type]
	var hp_max := float(t.health.get("hp_max", 1))
	var s := {"id": next_id, "template": type, "home": home, "slot": slot, "pos": point, "prev_pos": point, "dest": _formation(rally, slot, tower_by_id(home)), "hp": hp_max, "max_hp": hp_max, "target": 0, "attack_at": tick, "pending": {}, "state": "idle", "state_at": tick, "dead_at": -1, "last_hit": tick, "regen_at": tick, "born_at": tick, "expires": -1, "flip": false, "variant": rng.randi_range(1, 3)}
	s.rally_center = rally
	s.attack_started_at = 0
	s.attack_at = maxi(tick, _melee_period(t))
	s.rallying = true
	var names: Array = data.ui.unit_names.get(type, [])
	if not names.is_empty(): s.display_name = names[rng.randi_range(0, names.size() - 1)]
	if t.has("reinforcement") and t.info.has("portrait_idxs"): s.portrait = "info_portraits_soldiers_%04d" % int(t.info.portrait_idxs[s.variant - 1])
	if t.has("reinforcement") and t.has("ranged"): s.ranged_at = tick; s.ranged_until = tick
	next_id += 1; soldiers.append(s)
	if Behaviors.AdvancedBarrack.supports(type): Behaviors.AdvancedBarrack.insert(self,s,tower_by_id(home))
	return s

func _formation(point: Vector2, slot: int, tower: Dictionary = {}) -> Vector2:
	var count := int(tower.get("hired",tower_template(tower).get("barrack",{}).get("max_soldiers",3) if not tower.is_empty() else 3))
	if count == 1: return point
	var angle := slot * TAU / maxi(1,count) - PI / 2.0
	var radius: float = tower_template(tower).barrack.rally_radius if not tower.is_empty() and tower.type == "barrack" else 25.0
	return point + Vector2(cos(angle), sin(angle) * 0.7) * radius

func _soldier_target(s: Dictionary, only_free: bool = false) -> Dictionary:
	# Dove searches around nav_rally.center, not the soldier's formation slot.
	var target := {}
	var remaining := INF
	for e: Dictionary in enemies:
		if e.hp <= 0 or (only_free and not e.blockers.is_empty()): continue
		if not Targets.matches(self, e, {"vis_flags":1,"vis_bans":256}) or (_terrain_flags(e.pos)&256) != 0: continue
		if templates[e.template].enemy.has("max_blockers") and not e.blockers.is_empty(): continue
		var nodes_left: float = data.paths.paths[e.path][e.subpath].size() - int(e.node)
		var mocking: bool = (int(e.get("vis",templates[e.template].vis).flags)&64) != 0
		var previous_mocking: bool = not target.is_empty() and (int(target.get("vis",templates[target.template].vis).flags)&64) != 0
		if distance(s.rally_center, e.pos) <= float(templates[s.template].melee.range) and (target.is_empty() or mocking and not previous_mocking or mocking == previous_mocking and nodes_left < remaining):
			target = e; remaining = nodes_left
	return target

func melee_slot(s: Dictionary, e: Dictionary) -> Vector2:
	# U.melee_slot_position: ranks repeat in threes and use the enemy's path heading.
	var rank: int = e.blockers.find(s.id) % 3
	var offset := Vector2.ZERO if rank == 0 else Vector2(-3, -6 if rank == 1 else 6)
	var forward: Vector2 = e.last_dir
	if forward == Vector2.ZERO:
		var route: Array = data.paths.paths[e.path][e.subpath]
		forward = vec(route[mini(e.node + 1, route.size() - 1)]) - e.pos
	var slot:Vector2 = e.get("melee_slot_override",vec(templates[e.template].enemy.melee_slot)) + offset + vec(unit_template(s).soldier.melee_slot_offset)
	slot.x *= 1 if forward.x > 0 else -1
	return e.pos + slot

func _soldier_move(s: Dictionary, point: Vector2, speed_value: float) -> bool:
	if not s.pos.is_equal_approx(point):
		var delta: Vector2 = point - s.pos
		if absf(delta.x) > maxf(0.25, absf(delta.y) * 0.35):
			s.flip = delta.x < 0.0
		s.pos = s.pos.move_toward(point, speed_value * STEP * modifiers.speed(s.id, self))
	if s.pos.is_equal_approx(point):
		s.pos = point
		if s.state == "running": _state(s, "idle")
		return false
	_state(s, "running")
	return true

func _step_soldier_idle_flip(s: Dictionary, t: Dictionary) -> void:
	if int(s.get("stun_count", 0)) > 0: return
	var spec: Dictionary = t.get("idle_flip", {})
	var cooldown: float = float(spec.get("cooldown", 5.0))
	var chance: float = float(spec.get("chance", 0.4))
	var last_ts: int = int(s.get("idle_flip_ts", -1000))
	if tick - last_ts > 2 or tick < last_ts:
		s.idle_flip_counter = 0.0
	s.idle_flip_ts = tick
	s.idle_flip_counter = float(s.get("idle_flip_counter", 0.0)) + STEP
	if float(s.idle_flip_counter) > cooldown:
		s.idle_flip_counter = 0.0
		if soldier_idle_rng.randf() < chance:
			s.flip = not bool(s.flip)

func _soldier_step(s: Dictionary) -> void:
	if s.has("hero"):heroes.step(self,s);return
	if s.template == "soldier_alleria_wildcat": heroes.step_wildcat(self, s); return
	if Behaviors.AdvancedBarrack.supports(s.template): Behaviors.AdvancedBarrack.step(self,s); return
	if s.hp <= 0: return
	if s.expires >= 0 and tick >= s.expires: _retire(s); return
	if tick < int(s.get("raise_until", 0)): return
	var t: Dictionary = templates[s.template]
	if int(s.get("stun_count", 0)) > 0:
		s.pending = {}; s.healing_cast = {}; s.melee_end = 0; s.ranged_until = 0
		s.rallying = false; s.rally_protected = false
		_state(s, "idle"); return
	if s.get("rally_pending", false):
		s.healing_cast = {}; s.melee_end = 0; s.ranged_until = 0
		_unblock(s); s.rally_pending = false; s.rallying = true
	# y_soldier_new_rally moves directly, grants move immunity/F_ALL ban and suppresses interception until arrival.
	if s.rallying:
		s.rally_protected = true
		if not _soldier_move(s, s.dest, t.motion.max_speed):
			s.rallying = false; s.rally_protected = false; _state(s, "idle")
		return
	s.rally_protected = false
	if behaviors.soldier_step(self,s,t): return
	if upgrades.reinforcement_step(self,s,t): return
	if t.melee.attacks.size() > 1 and tick < int(s.get("melee_end",0)):
		# A running source attack coroutine survives its original target's death.
		# In particular holystrike still hits other enemies in its area.
		_melee(s,unit_by_id(int(s.get("melee_target",0))),t); return
	var target := unit_by_id(s.target)
	if target.is_empty() or target.hp <= 0 or not s.id in target.blockers or (int(target.get("vis",templates[target.template].vis).bans)&1) != 0:
		_unblock(s)
		target = _soldier_target(s)
	elif target.blockers.find(s.id) > 0 and s.pending.is_empty():
		var alternate := _soldier_target(s, true)
		if not alternate.is_empty(): _unblock(s); target = alternate
	if not target.is_empty() and s.target == 0:
		s.target = target.id; target.blockers.append(s.id); target.blocker = target.blockers[0]
	if not target.is_empty() and s.target != 0:
		var slot:=melee_slot(s,target)
		var was_at_slot: bool=s.pos.is_equal_approx(slot)
		if _soldier_move(s, slot, t.motion.max_speed): return
		# The barrack coroutine yields on the step that reaches the melee slot.
		# Its timed multi-attack flow can start an attack on the following step.
		if t.melee.attacks.size()>1 and not was_at_slot:
			s.flip = target.pos.x < s.pos.x
			return
		s.flip = target.pos.x < s.pos.x
		_melee(s, target, t)
	else:
		if not _soldier_move(s, s.dest, t.motion.max_speed):
			_state(s, "idle")
			_step_soldier_idle_flip(s, t)
			if tick - s.last_hit >= frames(float(t.regen.last_hit_standoff_time)) and tick >= s.regen_at:
				# Source soldier_regen only heals below the cap; it preserves overflow.
				if s.hp < s.max_hp: s.hp = minf(s.max_hp, s.hp + s.max_hp * float(data.rules.soldier_regen_factor))
				s.regen_at = tick + frames(t.regen.cooldown)

func _enemy_step(e: Dictionary) -> void:
	if e.has("jt") and e.jt.phase=="done" and not e.boss.death_handled:
		Behaviors.Jt.step(self,e,templates[e.template]);return
	if e.hp <= 0:
		if e.has("boss") or e.has("necromancer"): behaviors.enemy_step(self, e, templates[e.template])
		return
	var t: Dictionary = templates[e.template]
	# These source coroutines own the interrupt/animation waits of active attacks.
	var coroutine_owned: bool = e.has("rage_job") or e.has("mixed_melee_job") or e.has("jt") or e.has("necromancer") or e.has("kingpin") or e.has("ulgukhai") or e.has("greenmuck") or e.has("myconid")
	if coroutine_owned and behaviors.enemy_step(self,e,t): return
	if int(e.get("stun_count",0)) > 0:
		# SU.y_enemy_stun switches to idle, including enemies stunned while walking.
		e.last_dir = Vector2.ZERO; _state(e, "idle"); return
	if not coroutine_owned and behaviors.enemy_step(self,e,t): return
	if e.blocker != 0:
		var s := unit_by_id(e.blocker)
		if s.is_empty() or s.hp <= 0 or s.target != e.id: e.blocker = 0; e.pending = {}
		else:
			e.flip = s.pos.x < e.pos.x
			if s.pos.is_equal_approx(melee_slot(s, e)): _melee(e, s, t)
			else: _state(e, "idle")
			return
	var points: Array = data.paths.paths[e.get("path", 0)][e.subpath]
	var remaining := float(e.get("speed_override",t.motion.max_speed)) * float(data.rules.enemy_speed_factor) * STEP * modifiers.speed(e.id, self)
	var previous: Vector2 = e.pos
	while remaining > 0 and e.node + 1 < points.size():
		var dest := vec(points[e.node + 1]); var length: float = e.pos.distance_to(dest)
		if length > remaining:
			e.pos = e.pos.move_toward(dest, remaining); remaining = 0
		else:
			e.pos = dest; remaining -= length; e.node += 1
	e.progress = float(e.node) + 1.0 - e.pos.distance_to(vec(points[mini(e.node + 1, points.size() - 1)])) / 8.0
	var direction: Vector2 = e.pos - previous
	e.last_dir = direction
	e.flip = direction.x < 0
	_state(e, e.get("walk_angles",["walkingRightLeft","walkingUp","walkingDown"])[0 if absf(direction.x)>absf(direction.y)*1.4 else (1 if direction.y>0 else 2)])
	# all/systems/enemy.lua removes at the original path end node.
	if e.node >= points.size() - 1:
		lives = maxi(0, lives - int(e.get("lives_cost",t.enemy.lives_cost))); leaks += 1
		gold += int(unit_gold(e) * float(data.rules.enemy_gold_factor))
		e.hp = 0.0; e.dead_at = tick - 300; _unblock(e)
		event.emit("sound", {"id": "GUILooseLife"})

func _melee(attacker: Dictionary, target: Dictionary, template: Dictionary) -> void:
	if attacker.has("veznan"):
		veznan.melee(self,attacker,target);return
	if attacker.has("mixed_melee_job"):
		Behaviors.EnemyMelee.melee(self,attacker,target,template); return
	if template.has("soldier") and template.melee.attacks.size() > 1:
		Behaviors.Paladin.melee(self, attacker, target, template); return
	var attack: Dictionary = template.melee.attacks[0]
	# Arriving during the attack cooldown must stop the walk animation immediately.
	if attacker.state == "running": _state(attacker, "idle")
	if not attacker.pending.is_empty() and attacker.pending.has("dodge_at") and tick >= attacker.pending.dodge_at and not attacker.pending.has("dodged"):
		attacker.pending.dodged = Heroes.try_dodge(self, target, attacker, attack, false)
	if not attacker.pending.is_empty() and tick >= attacker.pending.at:
		if target.hp > 0 and not attacker.pending.get("dodged", false):
			if attack.get("type", "") == "area":
				var point: Vector2 = attacker.pos + vec(attack.get("hit_offset", {"x":0,"y":0})) * Vector2(-1 if attacker.flip else 1, 1)
				var victims := Targets.soldiers(self, point, {"max_range":attack.damage_radius,"vis_flags":attack.get("damage_flags",0),"vis_bans":attack.get("damage_bans",0)})
				for victim: Dictionary in victims.slice(0, int(attack.get("count", victims.size()))): damage(victim, float(rng.randi_range(int(attack.damage_min)+int(attacker.get("melee_damage_min_bonus",0)), int(attack.damage_max)+int(attacker.get("melee_damage_max_bonus",0)))) * attack_factor(attacker), int(attack.damage_type), attacker.id)
				add_effect(str(attack.get("hit_fx", "")), point)
			else: damage(target, float(rng.randi_range(int(attack.damage_min)+int(attacker.get("melee_damage_min_bonus",0)), int(attack.damage_max)+int(attacker.get("melee_damage_max_bonus",0)))) * attack_factor(attacker), int(attack.damage_type), attacker.id)
			if attack.get("side_effect","")=="kr1.enemies.enemy_slayer.side_effect" and int(attacker.get("silence_count",0))==0:attacker.hp=minf(attacker.max_hp,attacker.hp+(attacker.max_hp-attacker.hp)*0.04)
			var melee_mod: String = str(attacker.get("melee_mod_override", attack.get("mod", "")))
			if melee_mod != "" and target.hp > 0: modifiers.apply(self, melee_mod, target, 1, str(attacker.id), -1, attack_factor(attacker))
			if attacker.template == "soldier_elf" and target.hp > 0: modifiers.apply(self,"mod_elf_bleed",target,int(attacker.powers.bleed),str(attacker.id),-1,attack_factor(attacker))
		attacker.pending = {}
	if tick >= attacker.attack_at:
		attacker.attack_started_at = tick
		attacker.attack_at = tick + _melee_period(template)
		attacker.pending = {"at": tick + frames(attack.hit_time)}
		if attacker.has("boss"): attacker.melee_end = tick + SpriteAnimation.duration(animations, SpriteAnimation.key(template.render.sprites[0], attack.animation))
		if templates[target.template].has("dodge") and (attack.has("dodge_time") or templates[target.template].dodge.has("time_before_hit")) and (int(attack.damage_type) & 33554432) == 0:
			var dodge_sec: float = float(attack.hit_time) - float(templates[target.template].dodge.time_before_hit) if templates[target.template].dodge.has("time_before_hit") else float(attack.dodge_time)
			attacker.pending.dodge_at = tick + maxi(0, frames(dodge_sec))
		_state(attacker, "attack", true)
		if attack.has("sound"): event.emit("sound", {"id": attack.sound})
	elif tick - attacker.state_at > frames(attack.cooldown) - 1: _state(attacker, "idle")

func _healing_targets(source: Dictionary, attack: Dictionary) -> Array:
	_sync_enemy_cells()
	var targets: Array = []
	var cells: Array = enemy_cells.keys()
	cells.sort_custom(func(a, b): return a.y < b.y if a.y != b.y else a.x < b.x)
	# seek.filter_on visits source spatial cells in row/column order; it does not
	# prioritize nearest or most wounded enemies. Preserve swap-removal ordering.
	for cell: Vector2i in cells:
		for id: int in enemy_cells[cell]:
			var e := unit_by_id(id)
			var flags: Dictionary = templates[e.template].get("vis", {})
			if e.hp > 0 and e.hp < e.max_hp and int(e.get("silence_count", 0)) == 0 and distance(source.pos, e.pos) <= float(attack.max_range) and (int(flags.get("bans", 0)) & int(attack.vis_flags)) == 0 and (int(flags.get("flags", 0)) & int(attack.vis_bans)) == 0:
				targets.append(e)
	return targets

func _sync_enemy_cells() -> void:
	if spatial_tick == tick: return
	spatial_tick = tick
	var active := {}
	for e: Dictionary in enemies:
		active[e.id] = true
		var origin := vec(data.constants.get("spatial_origin", {"x": -400, "y": -250}))
		var cell_size := float(data.constants.get("spatial_cell_size", 50))
		var cell := Vector2i(floori((e.pos.x - origin.x) / cell_size), floori((e.pos.y - origin.y) / cell_size))
		if cell_for_enemy.has(e.id) and cell_for_enemy[e.id] == cell: continue
		_remove_enemy_cell(e.id)
		if not enemy_cells.has(cell): enemy_cells[cell] = []
		enemy_cells[cell].append(e.id); cell_for_enemy[e.id] = cell
	for id: int in cell_for_enemy.keys():
		if not active.has(id): _remove_enemy_cell(id)

func _remove_enemy_cell(id: int) -> void:
	if not cell_for_enemy.has(id): return
	var cell: Vector2i = cell_for_enemy[id]
	var ids: Array = enemy_cells[cell]
	var index := ids.find(id)
	ids[index] = ids[-1]; ids.pop_back()
	if ids.is_empty(): enemy_cells.erase(cell)
	cell_for_enemy.erase(id)

func _healer_step(e: Dictionary, template: Dictionary) -> bool:
	if int(e.get("silence_count", 0)) > 0: e.casting = {}; return false
	var attack: Dictionary = template.timed_attacks.list[0]
	if not e.casting.is_empty():
		if not e.casting.applied and tick >= e.casting.hit_at:
			e.casting.applied = true
			var targets := _healing_targets(e, attack)
			var modifier: Dictionary = templates[attack.mod]
			for target: Dictionary in targets.slice(0, int(attack.max_count)):
				var amount := float(rng.randi_range(int(modifier.hps.heal_min), int(modifier.hps.heal_max)))
				target.hp = minf(target.max_hp, target.hp + amount)
				add_effect(attack.mod, target.pos, {"target": target.id, "duration": frames(modifier.modifier.duration), "state": modifier.render.sprites[0].size_names[int(unit_template(target).unit.size) - 1]})
				event.emit("healed", {"source": e.id, "target": target.id, "amount": amount})
		if tick < e.casting.ends_at: return true
		e.casting = {}
	if tick - int(e.heal_at) <= frames(attack.cooldown): return false
	if _healing_targets(e, attack).is_empty():
		e.heal_at = tick - frames(attack.cooldown) + frames(0.5) - 1; return false
	e.heal_at = tick
	e.pending = {}
	e.last_dir = Vector2.ZERO
	_state(e, attack.animation, true)
	e.casting = {"hit_at": tick + frames(attack.cast_time), "ends_at": tick + SpriteAnimation.duration(animations, SpriteAnimation.key(template.render.sprites[0], attack.animation)), "applied": false}
	event.emit("sound", {"id": attack.sound})
	return true

func _state(unit: Dictionary, state: String, restart: bool = false) -> void:
	if unit.get("source_corpse",false) or unit.has("rage_job") or unit.has("mixed_melee_job"): unit.playback_loop = state in ["idle","idle2","running","running2","walkingRightLeft","walkingUp","walkingDown","skateRightLeft","skateUp","skateDown"]
	if unit.state != state or restart: unit.state = state; unit.state_at = tick
	if unit.has("hero") or unit.template == "soldier_alleria_wildcat": unit.playback_loop = state in ["idle","running"]

func _unblock(unit: Dictionary) -> void:
	if unit.has("target") and unit.target != 0:
		var enemy := unit_by_id(unit.target)
		if not enemy.is_empty():
			var old_blocker: int = enemy.blocker
			enemy.blockers.erase(unit.id)
			if enemy.blockers.size() > 1: enemy.blockers.push_front(enemy.blockers.pop_back())
			enemy.blocker = 0 if enemy.blockers.is_empty() else enemy.blockers[0]
			if enemy.blocker != old_blocker: enemy.pending = {}
		unit.target = 0
		unit.pending = {}
	if unit.has("blockers"):
		for id: int in unit.blockers:
			var soldier := unit_by_id(id)
			if not soldier.is_empty():
				soldier.target = 0
				if templates[soldier.template].melee.attacks.size() == 1: soldier.pending = {}
		unit.blocker = 0; unit.blockers.clear()

func _retire(s: Dictionary) -> void:
	s.hp = 0; s.dead_at = tick; s.hp_before_timeout = true; _unblock(s); _state(s, "death", true)

func unit_gold(unit: Dictionary) -> float:
	return float(unit.get("gold_override",templates[unit.template].enemy.gold))

func attack_factor(actor: Dictionary) -> float:
	return 1.0 if actor.is_empty() else DamageFactors.value(actor, templates[actor.template])

func predict_damage(unit:Dictionary,amount:float,type:int) -> float:
	var t:Dictionary=templates[unit.template]
	if (type&(4096|16384))!=0:return float(unit.max_hp)*(1-float(t.health.get("instakill_resistance",0)))*maxf(1,DamageFactors.value(unit,t,true))
	var armor:float=0.0
	if (type&65536)!=0:armor=float(t.health.get("poison_armor",0))
	elif (type&1)!=0:armor=0
	elif (type&2)!=0:armor=clampf(float(unit.get("armor",t.health.armor)),0,1)
	elif (type&4)!=0:armor=clampf(float(unit.get("magic_armor",t.health.magic_armor)),0,1)
	elif (type&32)!=0:armor=float(unit.get("magic_armor",t.health.magic_armor));armor=clampf(armor*(0.2*armor+0.4),0,1)
	elif (type&(8|128))!=0:armor=float(unit.get("armor",t.health.armor));armor=clampf(armor*(0.2*armor+0.4),0,1)
	if (type&(4|32))!=0:amount*=float(t.health.get("damage_factor_magical",1))
	return amount*DamageFactors.value(unit,t,true)*(1-armor)

func damage(unit: Dictionary, amount: float, type: int, source_id: int = 0, reduce_armor: float = 0.0) -> float:
	if unit.is_empty() or unit.hp <= 0: return 0
	var t: Dictionary = templates[unit.template]
	var rally_immune: int = RALLY_MOVE_IMMUNE if bool(unit.get("rally_protected", false)) and bool(unit.get("rallying", false)) else 0
	if unit.get("ignore_damage",false) or (type & (rally_immune | int(unit.get("move_immune",0)) | int(unit.get("immune_to", int(t.health.get("immune_to", 0)))))) != 0: return 0
	if unit.has("veznan") and Behaviors.Veznan.lethal(self,unit,amount,type):return 0
	if unit.has("jt") and unit.jt.phase!="done" and Behaviors.Jt.lethal(self,unit,amount,type):return 0
	if unit.template=="enemy_rocketeer" and not unit.get("already_speed_up",false) and not modifiers.active.any(func(m):return m.target==unit.id and templates[m.template].modifier.get("type","")=="freeze"):
		modifiers.apply(self,"mod_rocketeer_speed_buff",unit,1,str(unit.id))
	if unit.has("hero"):
		unit.last_damage_types=(int(unit.get("last_damage_types",0)) if int(unit.get("last_damage_tick",-1))==tick else 0)|type
		unit.last_damage_tick=tick
	if (type & 1024) != 0:
		unit.armor = maxf(0, float(unit.get("armor", t.health.armor)) - amount); return 0
	if Behaviors.Wasteland.shield_damage(self,unit,type,source_id):return 0
	var armor := 0.0
	if (type & 65536) != 0: armor = float(t.health.get("poison_armor",0))
	elif (type & 1) != 0: armor = 0.0
	elif (type & 2) != 0: armor = clampf(float(unit.get("armor", t.health.armor)) - reduce_armor, 0, 1)
	elif (type & 4) != 0: armor = clampf(float(unit.get("magic_armor", t.health.magic_armor))-reduce_armor,0,1)
	elif (type & 32) != 0:
		armor = clampf(float(unit.get("magic_armor", t.health.magic_armor))-reduce_armor,0,1); armor *= 0.2 * armor + 0.4
	elif (type & (8 | 128)) != 0: armor = clampf(float(unit.get("armor", t.health.armor)) - reduce_armor, 0, 1)
	elif (type & 16) != 0: armor = clampf((float(unit.get("armor",t.health.armor))-reduce_armor)*0.5,0,1)
	elif (type & 64) != 0: armor = clampf(float(unit.get("armor",t.health.armor))-reduce_armor,0,1)*0.7
	# Frozen Dove all/utils.lua U.calc_protection, including its explosion/rude curve.
	if (type & (8 | 128)) != 0 and (type & (65536 | 1 | 2 | 4 | 32)) == 0: armor *= 0.2 * armor + 0.4
	if (type & (4 | 32)) != 0: amount *= float(t.health.get("damage_factor_magical", 1))
	if (type&16)!=0:amount*=float(t.health.get("damage_factor_electrical",1))
	var actual := amount * DamageFactors.value(unit, t, true) * (1.0 - armor)
	if (type & 16384) != 0: actual = maxf(0.0, float(unit.hp))
	elif (type & 4096) != 0: actual = float(unit.max_hp)*(1-float(t.health.get("instakill_resistance",0)))*maxf(1,DamageFactors.value(unit,t,true))
	unit.hp = maxf(0, unit.hp - actual)
	var on_dmg: String = str(t.health.get("on_damage", ""))
	if unit.hp > 0 and not on_dmg.is_empty():
		if on_dmg == "kr1.enemies.enemy_orc_armored.on_damage" and unit.hp <= float(unit.max_hp) * 0.5 and not unit.get("accelerated", false):
			unit.speed_bonus = float(unit.get("speed_bonus", 0.0)) + 0.2 * 30.0
			unit.melee_mod_override = "mod_orc_blood"
			unit.accelerated = true
		elif on_dmg == "game_scripts.enemy_orc_armored_mad.on_damage" and unit.hp <= float(unit.max_hp) * 0.5 and not unit.get("strengthened", false):
			unit.speed_bonus = float(unit.get("speed_bonus", 0.0)) - 0.5 * 30.0
			DamageFactors.change(unit, t, 0.3, true)
			unit.strengthened = true
	var reflection := float(t.health.get("spiked_armor", 0))
	if reflection > 0 and source_id > 0:
		var source := unit_by_id(source_id)
		if not source.is_empty() and source.hp > 0: upgrades.reflected.append({"source":unit.id, "target":source_id, "amount":reflection * amount})
	if unit.has("last_hit"): unit.last_hit = tick
	if unit.hp <= 0:
		unit.dead_at = tick; _unblock(unit)
		if unit.has("rallying"): unit.rallying = false
		unit.rally_protected = false
		if not (unit.template == "hero_ingvar" and unit.get("is_bear", false)): _state(unit, "death", true)
		unit.pending = {}
		if (type & 16384) != 0: unit.hidden = true
		if unit.get("source_corpse",false):
			unit.playback_loop=false
			if (type&16384)!=0:unit.hidden=true
		if unit.has("jt"):unit.state="death_end";unit.state_at=unit.jt.at
		if t.has("enemy"):
			wasteland.died(self,unit,type)
			for sprite: Dictionary in t.render.sprites:
				victory_animation_end = maxi(victory_animation_end, int(unit.state_at) + SpriteAnimation.duration(animations, SpriteAnimation.key(sprite, unit.state)))
			gold += int(unit_gold(unit) * float(data.rules.enemy_gold_factor)); kills += 1
			if t.sound_events.has("death") and (not unit.has("boss") or unit.boss.get("death_handled", false)): event.emit("sound", {"id": t.sound_events.death})
		elif unit.template == "soldier_alleria_wildcat":
			heroes.wildcat_died(self, unit, type)
		elif unit.home != "":
			var tower := tower_by_id(unit.home)
			if not tower.is_empty():
				if tower.has("sorcerer"):tower.sorcerer.elemental_pos=unit.pos
				tower.slots[unit.slot] = -(tick + frames(float(t.health.dead_lifetime)))
	return actual

func _projectile(type: String, target: int, from: Vector2, to: Vector2, flight: float, attacker: Dictionary = {}) -> Dictionary:
	var bullet: Dictionary = templates[type].bullet
	var duration := frames(flight)
	var b := {"template": type, "target": target, "from": from, "to": to, "pos": from, "prev_pos": from, "at": tick, "duration": duration, "done": false,
		"velocity": Projectile.launch(from, to, duration / 30.0, bullet), "initial_rotation": rng.randf_range(-PI / 2, PI / 2) if bullet.has("rotation_speed") else 0.0,
		"rotation": 0.0, "hidden": float(bullet.get("hide_radius", 0)) > 0 and int(bullet.get("target_num", 1)) <= 1}
	b.source = attacker.get("id", 0)
	if behaviors.projectile_role(templates[type]) == "bomb":
		# Musketeer shrapnel retains its independent 30 Hz coroutine adapter.
		b.merge(Projectile.bomb_timing(flight,tick/30.0,30 if type == "bomb_musketeer" else Projectile.BOMB_FPS),true)
		b.velocity=Projectile.launch(from,to,flight,bullet)
	b.damage_factor = attack_factor(attacker) * float(bullet.get("damage_factor", 1.0))
	if upgrades.effective.values().any(func(value): return value > 0):
		b.damage_min = float(bullet.damage_min); b.damage_max = float(bullet.damage_max)
		if behaviors.projectile_role(templates[type]) != "shotgun" and type != "arrow_hero_alleria":
			upgrades.apply_arrow_precision(self, b)
	if behaviors.projectile_role(templates[type]) == "enemy_bolt":
		b.speed=float(bullet.min_speed);b.start_at=tick+1;b.tracked_target=0;b.playback_state="flying"
	if behaviors.projectile_role(templates[type]) == "bolt":
		b.speed = float(bullet.min_speed); b.last_step = tick; b.target_invalid = false
	elif behaviors.projectile_role(templates[type]) == "shotgun":
		b.last_step=tick; b.target_invalid=false; b.damage_min=float(bullet.damage_min); b.damage_max=float(bullet.damage_max)
		add_effect(str(bullet.get("start_fx","")),from,{"rotation":(to-from).angle()})
	elif behaviors.projectile_role(templates[type]) == "arrow_missile":
		b.last_step = tick; b.seeking = false; b.hit_distance = float(bullet.hit_distance)
		b.target_num = int(bullet.get("target_num", 1))
		b.hitted_targets = {}
		if target != 0: b.hitted_targets[target] = true
	elif behaviors.projectile_role(templates[type]) == "cluster":
		Behaviors.Bfg.cluster_insert(self,b,bullet)
	elif behaviors.projectile_role(templates[type]) == "missile": b.playback_state = "flying"
	projectiles.append(b)
	var sounds: Dictionary = templates[type].get("sound_events", {})
	if sounds.has("insert"): event.emit("sound", {"id": sounds.insert})
	return b

func _bullet_step(p: Dictionary) -> void:
	var b: Dictionary = templates[p.template].bullet
	var target := unit_by_id(p.target)
	var behavior: String = behaviors.projectile_role(templates[p.template])
	if behavior == "enemy_bolt": EnemyProjectiles.bolt(self,p,b);return
	if behavior == "tesla_ray": Behaviors.Tesla.projectile(self,p,b);return
	if behavior == "thor_ray": heroes.Thor.step_ray(self,p,b);return
	if behavior == "missile": Behaviors.Missile.step(self,p,b); return
	if behavior == "cluster": Behaviors.Bfg.cluster_step(self,p,b); return
	if p.template == "bomb_musketeer": Behaviors.Musketeer.shrapnel_projectile(self,p,b); return
	if behavior == "shotgun": Behaviors.Musketeer.projectile(self,p,b); return
	if p.template in ["ray_sunray","ray_sorcerer_polymorph"]:Behaviors.Sunray.projectile(self,p,b);return
	if behavior == "ray": Behaviors.Arcane.projectile(self, p, b); return
	if EnemyProjectiles.step(self, p, b, behavior): return
	var ratio := clampf(float(tick - p.at) / p.duration, 0, 1)
	if behavior == "bolt":
		if not _bolt_step(p, b, target):
			if b.has("particles_name"): snow.emit_trail(self,p,b.particles_name)
			return
		if p.target_invalid or not p.get("has_tracked", false): target = {}
	elif behavior == "arrow_missile":
		if not ArrowMissile.step(self,p,b): return
		target = unit_by_id(p.target)
	elif behavior == "fireball":
		p.pos = p.from.lerp(p.to, ratio)
		p.rotation = (p.to - p.from).angle()
	elif behavior == "bomb":
		p.merge(Projectile.sample_bomb(p,b,(tick-p.at)/30.0),true)
	else:
		p.merge(Projectile.sample(p, b, (tick - p.at) / 30.0), true)
		if b.has("particles_name"): ArrowMissile.trail(self, p, b)
	if behavior not in ["bolt","arrow_missile"] and ratio < 1: return
	p.done = true
	var did_hit := false
	if float(b.damage_radius) > 0:
		var center: Vector2 = p.pos if behavior == "bomb" else p.to
		var fire_damage := -1.0
		for e: Dictionary in enemies:
			if Targets.matches(self, e, b, true) and distance(center, e.pos) <= float(b.damage_radius):
				if fire_damage < 0 and behavior == "fireball" and not upgrades.get_tech("rain_blazing_skies").is_empty(): fire_damage = rng.randi_range(int(b.damage_min), int(b.damage_max))
				var amount: float = fire_damage if fire_damage >= 0 else rng.randi_range(int(b.damage_min), int(b.damage_max))
				if behavior == "bomb":
					var delta: Vector2 = e.pos - center
					var angle := delta.angle()
					var ellipse_radius := Vector2(cos(angle), 0.7 * sin(angle)).length() * float(b.damage_radius)
					amount = lerpf(float(b.damage_max), float(b.damage_min), clampf(delta.length() / ellipse_radius, 0, 1))
					if not upgrades.get_tech("engineer_efficiency").is_empty(): amount = float(b.damage_max)
				damage(e, amount * float(p.damage_factor), int(b.damage_type))
				for modifier_name: String in b.get("mods",[b.mod] if b.has("mod") else []):
					modifiers.apply(self,modifier_name,e,maxi(1,int(p.get("level",1))),str(p.source),-1,float(p.damage_factor))
		var water: bool = (behavior == "bomb" or behavior == "fireball" and not upgrades.get_tech("rain_blazing_skies").is_empty()) and (_terrain_flags(center) & 2) != 0
		var water_fx: String = "fx_explosion_water" if behavior == "fireball" else str(b.get("hit_fx_water", ""))
		water = water and templates.has(water_fx)
		add_effect(water_fx if water else str(b.get("hit_fx", "")), center)
		if not water: add_effect(str(b.get("hit_decal", "")), center)
		if behavior == "fireball": upgrades.scorched(self, p.to)
	elif not target.is_empty() and target.hp > 0:
		var hit: Vector2 = target.pos + vec(unit_template(target).unit.hit_offset)
		if b.get("reset_to_target_pos",false) and behavior != "arrow_missile": p.to = hit
		var missile_hit: bool = behavior == "arrow_missile" and p.pos.distance_to(hit) < float(p.hit_distance)
		if behavior == "bolt" or missile_hit or (behavior != "arrow_missile" and p.to.distance_to(hit) < float(b.get("hit_distance", 22)) * 1.2):
			did_hit = true
			var raw: float = (rng.randi_range(int(p.get("damage_min", b.damage_min)), int(p.get("damage_max", b.damage_max))) + float(b.get("damage_inc",0)) * int(p.get("level",p.get("elf_level",0)))) * float(p.get("damage_factor",1.0))
			# Ranged damage originates from a projectile, which has no health to reflect into.
			var applied: float = damage(target, raw, int(b.damage_type), 0, float(b.get("reduce_armor", 0)))
			if int(p.get("xp_dest_id", 0)) != 0 and float(b.get("xp_gain_factor", 0)) > 0:
				var xp_owner := unit_by_id(int(p.xp_dest_id))
				if not xp_owner.is_empty() and xp_owner.has("hero"): xp_owner.hero.xp_queued += applied * float(b.xp_gain_factor)
			if p.get("critical", false): add_effect("pop_crit", target.pos + Vector2(0, float(templates.pop_crit.pop_y_offset)))
			if target.hp > 0 and p.has("elf_level"):
				if b.has("mod"): modifiers.apply(self,b.mod,target,int(p.elf_level),str(p.source),-1,float(p.damage_factor))
				if int(p.get("bleed_level",0)) > 0: modifiers.apply(self,"mod_elf_bleed",target,int(p.bleed_level),str(p.source),-1,float(p.damage_factor))
			if int(p.get("poison_level",0)) > 0 and target.hp > 0:
				modifiers.apply(self,"mod_ranger_poison",target,int(p.poison_level),str(p.source),-1,float(p.damage_factor))
			if not p.has("elf_level"):
				for modifier_name: String in b.get("mods", [b.mod] if b.has("mod") else []):
					modifiers.apply(self,modifier_name,target,maxi(1,int(p.get("level",b.get("level",0)))),str(p.source),-1,float(p.damage_factor), {"value":raw,"type":int(b.damage_type),"reduce_armor":float(b.get("reduce_armor",0))})
			if behavior != "bolt": add_effect(str(b.get("hit_fx", "")), hit)
			add_effect(str(b.get("hit_blood_fx", "")), hit, {"rotation": p.rotation})
	if behavior == "arrow_missile":
		if did_hit:
			p.target_num = int(p.get("target_num", 1)) - 1
			if int(p.target_num) > 0 and ArrowMissile.retarget_next(self, p, b):
				p.done = false
				p.last_step = tick - 1
				_bullet_step(p)
				return
		elif not target.is_empty() and target.hp > 0 and int(p.get("target_num", 1)) > 1:
			if ArrowMissile.retarget_miss(self, p, b):
				p.done = false
				p.last_step = tick - 1
				_bullet_step(p)
				return
	if p.template == "spear_legionnaire" and not did_hit:
		if (_terrain_flags(p.to) & 2) != 0: add_effect(b.miss_fx_water, p.to)
		else: effects.append({"raw_frame":b.miss_decal,"pos":p.to,"at":tick,"duration":63,"rotation":-PI*0.5*(1+(0.5-rng.randf())*0.35)+float(b.get("miss_decal_rotation",0.0)),"anchor":vec(b.get("miss_decal_anchor",{"x":0.5,"y":0.5}))})
	elif not did_hit and str(b.get("miss_decal", "")) != "":
		effects.append({"raw_frame":str(b.miss_decal),"pos":p.to,"at":tick,"duration":60,"rotation":float(b.get("miss_decal_rotation",0.0)),"anchor":vec(b.get("miss_decal_anchor",{"x":0.5,"y":0.5}))})
	if behavior == "bolt": add_effect(str(b.get("hit_fx", "")), p.to)
	var sounds: Dictionary = templates[p.template].get("sound_events", {})
	var water_impact: bool = behavior == "bomb" and (_terrain_flags(p.to) & 2) != 0 and templates.has(b.get("hit_fx_water", ""))
	if water_impact and sounds.has("hit_water"): event.emit("sound", {"id": sounds.hit_water})
	elif sounds.has("hit"): event.emit("sound", {"id": sounds.hit})

func _bolt_step(p: Dictionary, bullet: Dictionary, target: Dictionary) -> bool:
	# all/scripts.lua bolt.update: test arrival before yielding, then accelerate
	# with the source's quantized speed and stop tracking abrupt target movement.
	if p.pos.distance_to(p.to) <= float(p.speed) * STEP:
		p.pos = p.to; return true
	if tick <= int(p.last_step): return false
	p.last_step = tick
	p.has_tracked = true
	if not p.target_invalid and not target.is_empty():
		var hit: Vector2 = target.pos + vec(unit_template(target).unit.hit_offset)
		var delta: Vector2 = hit - p.to
		if maxf(absf(delta.x), absf(delta.y)) > float(bullet.max_track_distance): p.target_invalid = true
		elif target.hp > 0: p.to = hit
	p.speed = clampf(float(p.speed) + 30.0 * float(p.speed) * ceilf(float(bullet.acceleration_factor) / 30.0), float(bullet.min_speed), float(bullet.max_speed))
	p.pos += p.pos.direction_to(p.to) * float(p.speed) * STEP
	p.rotation = (p.to - p.pos).angle()
	if p.pos.distance_to(p.to) <= float(p.speed) * STEP:
		p.pos = p.to; return true
	return false
