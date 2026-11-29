extends RefCounted
## Campaign battle compositions transcribed from Dove game_gui.lua. Shared layout
## mechanics (image, text fitting, transforms and hit regions) live in one place.
const Layout = preload("res://scripts/battle/dove_ui_layout.gd")
const WaveFlags = preload("res://scripts/battle/battle_wave_flags.gd")
const Victory = preload("res://scripts/battle/battle_victory.gd")
var view: Control
var paint: RefCounted
var data: Dictionary
var strings: Dictionary
var selection_id := ""
var selection_at := 0.0
var selection_type := ""
var selection_template := ""
var closing_id := ""
var closing_type := ""
var closing_template := ""
var closing_at := 0.0
var panel_id := ""
var panel_at := 0.0
var power_mode := {}
var power_at := {}
var power_animation := {}
var power_hint := ""
var power_hint_hidden := false
var wave_flags: RefCounted
var reward_fx: Array[Dictionary] = []
var range_previews: Array[Dictionary] = []
var victory: RefCounted
var feedback_time := 0.0
var power_fx := {}

func _init(battle: Control) -> void:
	view = battle; paint = Layout.new(view, view.fonts)
	data = view.sim.data.ui; strings = data.strings
	wave_flags = WaveFlags.new(view, paint)
	victory = Victory.new(view, paint)

func advance_feedback(delta: float) -> void:
	feedback_time += delta
	var tower: Dictionary = view.sim.tower_by_id(view.selected)
	if tower.is_empty() or power_fx.get("id", "") != view.selected or power_fx.get("template", "") != tower.template:
		power_fx.clear()
	elif power_fx.has("powers"):
		for power: String in power_fx.powers.keys():
			if feedback_time - float(power_fx.powers[power]) >= 23.0 / 30.0: power_fx.powers.erase(power)

func power_bought(id: String, power: String) -> void:
	var tower: Dictionary = view.sim.tower_by_id(id)
	if tower.is_empty() or view.selected != id: return
	if power_fx.get("id", "") != id or power_fx.get("template", "") != tower.template:
		power_fx = {"id":id, "template":tower.template, "powers":{}}
	power_fx.powers[power] = feedback_time

func clock() -> float: return Time.get_ticks_msec() / 1000.0
func begin() -> void:
	paint.begin(); range_previews.clear()

func _range_circle(frame: String, center: Vector2, radius: float) -> void:
	# game_gui.RangeCircle mirrors one source quadrant four ways. The artwork
	# carries its own color and alpha; the 0.15 inset prevents center seams.
	var size: Vector2 = paint.image_size(frame)
	var anchor := Vector2.ONE - Vector2(0.15, 0.15) / size
	var scale := Vector2(radius, radius * 0.7) / size
	for mirror in [Vector2(1,1), Vector2(-1,1), Vector2(1,-1), Vector2(-1,-1)]:
		paint.image(frame, center, anchor, Color.WHITE, scale * mirror)
	range_previews.append({"frame":frame,"center":center,"radius":radius,"quadrants":4,"tint":Color.WHITE})
func text(key: String) -> String: return strings.get(key, key)
func _number(value: float) -> String: return ("%.2f" % value).trim_suffix("0").trim_suffix("0").trim_suffix(".")
func _size(id: String) -> Vector2: return paint.image_size(id)

func power_frame(power: String, now: float) -> String:
	var sim: RefCounted = view.sim
	var mode := "locked" if not sim.unlocked[power] else ("cooldown" if sim.cooldowns[power] > 0 else ("selected" if view.targeting == power else "ready"))
	var previous: String = power_mode.get(power, "")
	if previous != mode:
		power_mode[power] = mode; power_at[power] = now; power_animation[power] = ""
		if mode == "ready" and previous == "cooldown":
			power_animation[power] = "ready"; view._sound("GUISpellRefresh")
		elif mode == "ready" and previous == "locked": power_animation[power] = "unlocked"
	var prefix := "fire" if power == "fire" else "reinforcements"
	var ready_prefix := "fire_ready" if power == "fire" else "reinforcement_ready"
	var elapsed := maxi(0, int((now - float(power_at[power])) * 30))
	if mode == "locked": return ready_prefix + "_0030"
	if mode == "selected": return ready_prefix + "_0029"
	# Dove reserves 30–44 for first unlock; cooldown refresh uses 1–28.
	if mode == "ready":
		if power_animation.get(power, "") == "ready" and elapsed < 28: return "%s_%04d" % [ready_prefix, 1 + elapsed]
		if power_animation.get(power, "") == "unlocked" and elapsed < 15: return "%s_%04d" % [ready_prefix, 30 + elapsed]
		if view.hovered == "target" + str({"power": power}): return prefix + "_0002"
	return prefix + "_0001"

func show_wave_reward(reward: Dictionary) -> void:
	# Dove WaveRewardFx / TimeRewardFx use sprite digits with 0.7 letter spacing.
	if int(reward.gold) > 0:
		_add_reward("+%d" % int(reward.gold), "")
		view._sound("GUICoins")
	if int(reward.seconds) > 1:
		for power: String in reward.powers: _add_reward("-%ds" % int(reward.seconds), power)

func _add_reward(value: String, power: String) -> void:
	var glyphs: Array[Dictionary] = []
	var offset := 0.0
	var height := 0.0
	for c in value:
		var index := 11 if c in ["+", "-"] else (12 if c == "s" else int(c))
		var frame := ("waveReward_" if power == "" else "waveRewardTimer_") + "%04d" % index
		var dimensions := _size(frame)
		glyphs.append({"frame": frame, "x": offset})
		offset += roundf(0.7 * dimensions.x); height = maxf(height, dimensions.y)
	var coin_width := _size("nextwave_coin_0001").x if power == "" else 0.0
	if power == "": height = maxf(height, _size("nextwave_coin_0001").y)
	var width := coin_width + offset if power == "" else offset + offset * 0.3 / value.length()
	reward_fx.append({"text": value, "power": power, "age": 0.0, "duration": 1.5 if power == "" else 1.0,
		"glyphs": glyphs, "coin_width": coin_width, "size": Vector2(width, height)})

func advance_rewards(delta: float) -> void:
	# HUD animation time, like Dove's UI tweens, is independent of simulation speed.
	for fx: Dictionary in reward_fx: fx.age += delta
	reward_fx = reward_fx.filter(func(fx): return fx.age < fx.duration)

func reward_bounds(fx: Dictionary) -> Rect2:
	if fx.power == "":
		# Anchor the source coin/digits below the gold counter as requested.
		return Rect2(Vector2(164 * 0.9 - fx.size.x / 2, 46), fx.size)
	var button_size := _size("fire_0001" if fx.power == "fire" else "reinforcements_0001")
	var center := Vector2(_powers_x() + 59.0 + (66 if fx.power == "reinforcements" else 0) + button_size.x / 2, 763 - button_size.y)
	var ease := 1 - pow(1 - clampf(fx.age, 0, 1), 2)
	return Rect2(center - Vector2(fx.size.x / 2, fx.size.y * (2 + ease) / 3), fx.size)

func _draw_wave_rewards() -> void:
	for fx: Dictionary in reward_fx:
		var alpha := pow(1 - clampf(fx.age / fx.duration, 0, 1), 2)
		paint.push(reward_bounds(fx).position, 1, alpha)
		if fx.power == "": paint.image("nextwave_coin_%04d" % mini(14, 1 + int(fx.age * 30)))
		for glyph: Dictionary in fx.glyphs: paint.image(glyph.frame, Vector2(fx.coin_width + glyph.x, 0))
		paint.pop()

func selection() -> void:
	if selection_id != view.selected:
		power_fx.clear()
		closing_id = selection_id; closing_type = selection_type; closing_at = clock()
		closing_template = selection_template
		selection_id = view.selected; selection_at = clock()
		var tower: Dictionary = view.sim.tower_by_id(selection_id)
		selection_type = tower.get("type", "")
		selection_template = tower.get("template", "")
	if selection_id != "": _selection(selection_id, false)
	elif closing_id != "" and clock() - closing_at < 0.12: _selection(closing_id, true)

func _selection(id: String, closing: bool) -> void:
	var sim: RefCounted = view.sim
	var tower: Dictionary = sim.tower_by_id(id)
	if tower.is_empty() or tower.get("blocked",false) or (tower.ready > sim.tick and not closing): return
	if closing: tower = tower.duplicate(); tower.type = closing_type; tower.template = closing_template
	var t: Dictionary = sim.tower_template(tower)
	var range_pos: Vector2 = view.world(tower.pos + view.Simulation.vec(t.tower.range_offset))
	if tower.type not in ["","holder_elf","holder_sasquash"] and not closing:
		var barrack: bool = t.has("barrack") and tower.type!="mage"
		var upgrade_preview: Dictionary = {}
		for target: String in sim.upgrade_options(tower):
			if view.hovered != "upgrade" + str({"id":id,"upgrade_to":target}) or sim.tower_locked(target): continue
			upgrade_preview = sim.templates[target]
		if barrack:
			_range_circle("rally_circle", range_pos, t.barrack.rally_range if upgrade_preview.is_empty() else upgrade_preview.barrack.rally_range)
		else:
			_range_circle("range_circle", range_pos, t.attacks.range)
			if not upgrade_preview.is_empty(): _range_circle("range_circle", range_pos, upgrade_preview.attacks.range)
	elif not closing:
		for type: String in view.Simulation.TYPES:
			if view.hovered != "build" + str({"id": id, "type": type}): continue
			var preview: Dictionary = sim.templates["tower_" + type + "_1"]
			var radius: float = preview.barrack.rally_range if type == "barrack" else preview.attacks.range
			_range_circle("rally_circle" if type == "barrack" else "range_circle", range_pos, radius)
	if view.targeting != "": return
	var center: Vector2 = view.world(tower.pos + view.Simulation.vec(t.tower.range_offset) + view.Simulation.vec(t.tower.menu_offset))
	center.x = clampf(center.x, 110, view.view_width - 110)
	center.y = clampf(center.y, 135, 650)
	var elapsed := clock() - (closing_at if closing else selection_at)
	var ease := 1 - pow(1 - clampf(elapsed / 0.12, 0, 1), 2)
	var fraction := 1 - ease if closing else ease
	paint.push(center, lerpf(0.6, 1.0, fraction), fraction)
	paint.push(-_size("gui_ring") / 2)
	paint.image("gui_ring")
	var enabled := not closing and elapsed >= 0.12
	if tower.type == "":
		for item: Dictionary in data.tower_menus.holder:
			var type: String = str(item.action_arg).trim_prefix("tower_build_")
			if sim.tower_locked("tower_build_" + type) or sim.tower_locked("tower_" + type + "_1"): continue
			var price: int = sim.templates["tower_" + type + "_1"].tower.price
			var pos := Vector2(data.tower_menu_button_places[int(item.place) - 1].x, data.tower_menu_button_places[int(item.place) - 1].y)
			_menu_icon(item.image, pos, "build", {"id": id, "type": type}, price, sim.gold >= price and enabled)
	elif tower.type == "holder_sasquash":
		for item:Dictionary in data.tower_menus.get("holder_sasquash",[]):
			# Dove's tw_none icon has neither click nor hover callbacks.
			_menu_icon(item.image,view.Simulation.vec(data.tower_menu_button_places[int(item.place)-1]),"frozen",{},-1,false)
	else:
		var options: Array = sim.upgrade_options(tower)
		for target: String in options:
			var item: Dictionary = data.get("upgrade_menus", {}).get(target, {})
			var price: int = sim.templates[target].tower.price
			var pos: Vector2 = view.Simulation.vec(data.tower_menu_button_places[int(item.place) - 1])
			if sim.tower_locked(target):
				_menu_icon("main_icons_0014", pos, "locked", {"upgrade_to":target} if options.size()>1 else {}, -1, false)
			else: _menu_icon(item.image, pos, "upgrade", {"id": id, "upgrade_to": target}, price, enabled and sim.gold >= price)
		if options.is_empty() and sim.tower_locked(view.Simulation.UPGRADES.get(tower.template, "")):
			_menu_icon("main_icons_0014", Vector2(74, 6), "locked", {}, -1, false)
		if tower.has("powers"):
			for item: Dictionary in data.tower_menus.get(str(t.tower.type), []):
				var power: String = item.get("action_arg", "")
				if not tower.powers.has(power): continue
				var pos: Vector2 = view.Simulation.vec(data.tower_menu_button_places[int(item.place) - 1])
				var price: int = sim.power_price(tower, power)
				_menu_icon(item.image, pos, "upgrade_power", {"id":id,"power":power}, price, enabled and price >= 0 and sim.gold >= price, price < 0, item.get("halo", "glow_ico_main"))
				var maximum: int = sim.tower_template(tower).powers[power].max_level
				for rank in range(0 if item.get("no_upgrade_lights",false) else maximum):
					paint.image("power_rank_0001" if rank < int(tower.powers[power]) else "power_rank_0002", pos + view.Simulation.vec(data.tower_menu_power_offset[rank]), Vector2.ONE)
				if power_fx.get("id", "") == id and power_fx.get("powers", {}).has(power):
					var age: float = feedback_time - power_fx.powers[power]
					if age < 23.0 / 30.0: paint.image("effect_powerbuy_%04d" % (1 + int(age * 30)), pos, Vector2(0.5, 0.5))
		if sim.can_rally(tower): _menu_icon("sub_icons_0001", Vector2(128, 118), "target", {"power": "rally"}, -1, enabled)
		for item:Dictionary in data.tower_menus.get(str(t.tower.type),[]):
			if item.get("action","")!="tw_buy_soldier":continue
			var type:String=item.action_arg
			var price:int=sim.behaviors.recruit_price(sim,tower,type)
			_menu_icon(item.image,view.Simulation.vec(data.tower_menu_button_places[int(item.place)-1]),"buy_soldier",{"id":id,"type":type},int(sim.templates[type].unit.price),enabled and price>=0 and sim.gold>=price)
		if t.tower.get("can_be_sold",true):_menu_icon("ico_sell_0001", Vector2(74, 140), "sell", {"id": id}, -1, enabled)
	paint.pop(); paint.pop()
	if not closing and enabled: _tower_tooltip(tower)

func _menu_icon(image: String, center: Vector2, action: String, args: Dictionary, price: int, enabled: bool, maxed: bool = false, halo: String = "") -> void:
	var border := "special_icons_0000" if action == "upgrade_power" else ("main_icons_0000" if image.begins_with("main_icons") else "")
	if action == "frozen": border = "" # Source tw_none has no purchase-button frame.
	var dimensions := _size(border) if border != "" else _size(image)
	var pos := center - dimensions / 2
	var over: bool = view.hovered == action + str(args)
	if over and enabled:
		var glow := halo if halo != "" else ("glow_ico_sell" if action == "sell" else ("glow_ico_sub" if action == "target" else "glow_ico_main"))
		paint.image(glow, center, Vector2(0.5, 0.5))
	paint.image(image, center, Vector2(0.5, 0.5), Color.WHITE if enabled or maxed or action == "locked" else Color(0.5, 0.5, 0.5))
	if border != "": paint.image(border, pos)
	if price >= 0:
		var tag := _size("price_tag")
		var at := pos + Vector2((dimensions.x - tag.x) / 2, dimensions.y - 11)
		paint.image("price_tag", at)
		paint.label(str(price), Rect2(at + Vector2(2, 2), tag - Vector2(4, 4)), 11, Color("ffe000"), "center", "middle", 1, 1, "", "numbers")
	paint.hit(Rect2(pos, dimensions), action, args, enabled)

func _tower_tooltip(tower: Dictionary) -> void:
	var title := ""
	var description := ""
	var runs: Array = []
	for item: Dictionary in data.tower_menus.holder:
		var type: String = str(item.action_arg).trim_prefix("tower_build_")
		if view.hovered == "build" + str({"id": tower.id, "type": type}):
			title = text(item.tt_title); description = text(item.tt_desc)
	if view.hovered == "locked" + str({}):
		title = "升级尚未解锁"
		description = "本关只能建造一级防御塔。" if int(view.sim.tower_template(tower).tower.level) == 1 else "本关防御塔最高可升至二级。"
	for target: String in view.sim.upgrade_options(tower):
		if view.hovered == "upgrade" + str({"id": tower.id, "upgrade_to": target}):
			var item: Dictionary = data.get("upgrade_menus", {}).get(target, {})
			title = text(item.tt_title); description = text(item.tt_desc)
		elif view.hovered == "locked" + str({"upgrade_to":target}):
			title = "升级尚未解锁"; description = "此防御塔尚未解锁。"
	if view.hovered == "sell" + str({"id": tower.id}):
		title = "出售防御塔"; description = "返还 %d 金币" % view.sim.sell_refund(tower)
	if view.hovered == "buy_soldier" + str({"id":tower.id,"type":"soldier_elf"}):
		title = text("TOWER_ELF_NAME"); description = text("TOWER_ELF_DESCRIPTION") + "\n已招募 %d/4 个兵位；阵亡后自动补员。" % int(tower.get("hired",0))
	if view.hovered=="buy_soldier"+str({"id":tower.id,"type":"soldier_sasquash"}):
		title=text("TOWER_SASQUASH_NAME");description=text("TOWER_SASQUASH_DESCRIPTION")
	for item: Dictionary in data.tower_menus.get(str(view.sim.tower_template(tower).tower.type), []):
		var power: String = item.get("action_arg", "")
		if not tower.get("powers",{}).has(power) or view.hovered != "upgrade_power" + str({"id":tower.id,"power":power}): continue
		var preview: Dictionary = view.sim.power_preview(tower,power)
		title = preview.title; description = preview.text; runs = preview.runs
	if title == "": return
	var shown_description:=description
	if not runs.is_empty():
		shown_description=""
		for run: Dictionary in runs:shown_description+=str(run.text)
	var small_dimensions:=_size("tooltip_bg_small")
	var background := "tooltip_bg_small" if paint.text_size(shown_description,small_dimensions.x-24,13).y <= small_dimensions.y-46 else "tooltip_bg_standard"
	var dimensions := _size(background)
	var bounds := Rect2(view.world(tower.pos) - Vector2(84,104),Vector2(168,184))
	for hit: Dictionary in view.hits:
		if str(hit.args.get("id", "")) == str(tower.id): bounds = bounds.merge(hit.rect)
	var spaces := [bounds.position.y - 8, 760-bounds.end.y, bounds.position.x-8, view.view_width-bounds.end.x-8]
	var candidates := [Vector2(bounds.get_center().x-dimensions.x/2,bounds.position.y-dimensions.y-12),Vector2(bounds.get_center().x-dimensions.x/2,bounds.end.y+12),Vector2(bounds.position.x-dimensions.x-12,bounds.get_center().y-dimensions.y/2),Vector2(bounds.end.x+12,bounds.get_center().y-dimensions.y/2)]
	var chosen := -1
	for i in 4:
		if float(spaces[i]) >= (dimensions.y if i<2 else dimensions.x)+12: chosen=i; break
	if chosen < 0: chosen=spaces.find(spaces.max())
	var point: Vector2 = candidates[chosen]
	point.x=clampf(point.x,8,view.view_width-dimensions.x-8);point.y=clampf(point.y,8,760-dimensions.y)
	paint.push(point)
	paint.image(background)
	paint.label(title, Rect2(12, 8, dimensions.x - 24, 25), 17, Color("ffe9b0"), "left", "middle", 1, 1, "", "body_bold")
	if runs.is_empty(): paint.label(description, Rect2(12, 32, dimensions.x - 24, dimensions.y - 46), 13, Color("f1e6c4"), "left", "top", 0, 1)
	else: paint.rich_label(runs,Rect2(12,32,dimensions.x-24,dimensions.y-46))
	paint.pop()

func hud() -> void:
	var sim: RefCounted = view.sim
	paint.push(Vector2(0, -22), 0.9)
	paint.image("top_left")
	paint.display_label(str(sim.lives), Rect2(78, 33, 31, 35), 18, Color.WHITE, "numbers_bold", "hud:lives", 1)
	paint.display_label(str(sim.gold), Rect2(135, 33, 58, 35), 18, Color.WHITE, "numbers_bold", "hud:gold", 1)
	paint.display_label("专项测试" if sim.data.get("arena",false) else "%d/%d 波" % [sim.wave, sim.data.waves.groups.size()], Rect2(234, 31, 82, 35), 16, Color.WHITE, "numbers_bold", "hud:wave", 1)
	paint.pop()
	paint.push(Vector2(view.view_width - 37, -21), 0.9)
	var base := _size("pause_base")
	paint.image("pause_base", Vector2(-base.x, 0))
	var button := _size("pause_btn_0001")
	var button_pos := Vector2(-base.x / 2 - button.x / 2, 25)
	paint.image("pause_btn_0002" if view.hovered == "pause{}" else "pause_btn_0001", button_pos)
	paint.hit(Rect2(button_pos, button), "pause")
	paint.pop()
	paint.push(Vector2(view.view_width - 190, 2), 0.60)
	paint.button("options_button_bg_0001", Vector2.ZERO, "%d×" % sim.speed, "speed", {}, true, "options", "numbers_bold")
	paint.pop()
	var bar_size := _size("bg_bottom_bar")
	paint.image("bg_bottom_bar", Vector2(0, 769), Vector2(0, 1), Color.WHITE, Vector2(maxf(1.0, view.view_width / maxf(1.0, bar_size.x)), 1.0))
	paint.push(Vector2(_powers_x(), 733))
	paint.image("bg_bottom_left", Vector2(0, 36), Vector2(0, 1))
	paint.image("base_powers_bg", Vector2(20.5, 36), Vector2(0, 1))
	for i in range(2):
		var power := "fire" if i == 0 else "reinforcements"
		var frame := power_frame(power, clock())
		var mode: String = power_mode[power]
		var pos := Vector2(59 + i * 66, 30)
		var dimensions := _size(frame)
		paint.image(frame, pos, Vector2(0, 1))
		var rect := Rect2(pos - Vector2(0, dimensions.y), dimensions)
		if mode == "cooldown":
			var duration: float = sim.templates.power_fireball_control.cooldown if i == 0 else sim.templates.power_reinforcements_control.cooldown
			var fraction: float = sim.cooldowns[power] / (duration * 30)
			paint._apply()
			view.draw_rect(Rect2(rect.position + Vector2(9, 10 + (dimensions.y - 19) * (1 - fraction)), Vector2(dimensions.x - 18, (dimensions.y - 19) * fraction)), Color(0, 0, 0, 0.59))
		paint.image("power_nbrs_000%d" % (i + 1), Vector2(pos.x + dimensions.x / 2, 36), Vector2(0.5, 1))
		paint.hit(rect, "target", {"power": power}, mode not in ["locked", "cooldown"])
	paint.pop()
	wave_flags.draw()
	_unit_info()
	_hero_portraits()
	for i in range(sim.alerts.size()):
		var id: String = sim.alerts[i]
		var icon: String = data.notifications[id].icon
		paint.push(Vector2(14, 135 + i * 49), 0.7)
		paint.image(icon)
		paint.hit(Rect2(Vector2.ZERO, _size(icon)), "enemy_notice", {"id": id})
		paint.pop()
	if view.tip != "":
		paint.push(Vector2(12, 79), 0.75)
		paint.button("options_button_bg_0001", Vector2.ZERO, "战斗提示", "tip")
		paint.pop()
	if sim.notices.is_empty() and not sim.paused and sim.result == "": _balloons()
	wave_flags.draw_tooltip()
	_draw_wave_rewards()

func _battle_heroes() -> Array:
	return view.sim.soldiers.filter(func(s): return s.has("hero"))

func _powers_x() -> float:
	return 175.0 if _battle_heroes().size() >= 2 else 105.0

func _hero_portraits() -> void:
	var heroes: Array = _battle_heroes()
	var dual: bool = heroes.size() >= 2
	for index in range(heroes.size()):
		var hero: Dictionary = heroes[index]
		var enabled: bool = hero.hp > 0 and hero.hero_phase != "respawn"
		var tint := Color.WHITE if enabled else Color(0.7843, 0.7843, 0.7843)
		var prefix := "heroPortrait_L" if (dual and index == 0) else ("heroPortrait_R" if (dual and index == 1) else "heroPortrait")
		var x := 8.0 + float(index) * 84.0 if dual else 15.0
		paint.push(Vector2(x, 668))
		paint.image(view.sim.templates[hero.template].info.hero_portrait, Vector2.ZERO, Vector2.ZERO, tint)
		paint.image("hero_portraits_0000", Vector2.ZERO, Vector2.ZERO, tint)
		if not enabled:
			var remaining: float = 1 - clampf(float(view.sim.tick - int(hero.get("hero_death_at", hero.dead_at))) / (float(view.sim.templates[hero.template].health.dead_lifetime) * 30), 0, 1)
			paint._apply()
			view.draw_rect(Rect2(19, 78 - 63 * remaining, 63, 63 * remaining), Color(0, 0, 0, 0.59))
		paint.image(prefix + "_0001", Vector2.ZERO, Vector2.ZERO, tint)
		paint.label(str(hero.hero.level), Rect2(66, 65, 16, 16), 14, Color.WHITE, "center", "middle", 1, 1, "hero_level", "numbers_bold")
		paint.image("hero_portrait_bars_0001", Vector2(23, 83.2), Vector2.ZERO, Color.WHITE, Vector2(clampf(float(hero.hp) / float(hero.max_hp), 0, 1), 1))
		var level: int = int(hero.hero.level)
		var thresholds: Array = view.sim.data.hero_rules.hero_xp_thresholds
		var base: float = float(thresholds[level - 2]) if level > 1 else 0.0
		var fraction: float = 1.0 if level >= 10 else clampf((float(hero.hero.xp) - base) / (float(thresholds[level - 1]) - base), 0, 1)
		paint.image("hero_portrait_bars_0002", Vector2(23, 88.9), Vector2.ZERO, Color.WHITE, Vector2(fraction, 1))
		if enabled and view.selected_unit == int(hero.id): paint.image("heroPortrait_selected")
		elif enabled and view.hovered == "hero_select" + str({"id": hero.id}): paint.image(prefix + "_0003")
		var hit_rect := Rect2(0, 0, 93, 101) if (dual and index == 0) else (Rect2(9, 0, 93, 101) if (dual and index == 1) else Rect2(0, 0, 102, 101))
		paint.hit(hit_rect, "hero_select", {"id": hero.id}, enabled and not view.sim.paused and view.sim.notices.is_empty() and view.sim.result == "")
		paint.pop()
	if dual:
		paint.image("heroPortrait_separator", Vector2(101, 671), Vector2(0.5, 0.0))

func _unit_info() -> void:
	var info: Dictionary = view.unit_info()
	if info.is_empty(): return
	# InfoBar source coordinates (all-desktop/game_gui.lua:2896-2988): portrait (56,32),
	# name (97,8), stats (100,33) at 0.8 scale with 6 columns (HP, melee, ranged, armor, magic, respawn/lives).
	var dimensions := _size("base")
	var left := 422.0 if _battle_heroes().size() >= 2 else 352.0
	var right: float = view.view_width - 178
	var factor := minf(1, (right - left) / dimensions.x)
	var position := Vector2((left + right - dimensions.x * factor) / 2, 769 - dimensions.y * factor)
	paint.push(position, factor)
	paint.image("base")
	if info.portrait != "":
		paint.push(Vector2(56, 32), 0.8)
		paint.image(info.portrait, Vector2.ZERO, Vector2(0.5, 0.5))
		paint.image("info_portraits_0000", Vector2.ZERO, Vector2(0.5, 0.5))
		paint.pop()
	paint.label(info.name, Rect2(97, 5, 320, 21), 12, Color.WHITE, "left", "bottom", 1, 1, "unit:name", "infobar_name")
	paint.push(Vector2(100, 33), 0.8)
	var s_12 := 500.0 / 12.0
	var hp_w := 3.3 * s_12
	var health_size := _size("base_info_bar_bg")
	var bar_x := (hp_w - health_size.x * 1.25) * 0.5
	paint.image("base_info_bar_bg", Vector2(bar_x, 0), Vector2.ZERO, Color.WHITE, Vector2(1.25, 1))
	var foreground := _size("base_info_bar")
	paint.image("base_info_bar", Vector2(bar_x + (health_size.x - foreground.x) * 0.5 * 1.25, (health_size.y - foreground.y) * 0.5), Vector2.ZERO, Color.WHITE, Vector2(1.25 * clampf(info.hp / info.hp_max, 0, 1), 1))
	paint.label("%d / %d" % [int(info.hp), int(info.hp_max)], Rect2(0, 0, hp_w, 17), 11, Color.WHITE, "center", "middle", 1, 2, "unit:hp", "infobar_stats", Vector2(1, 1))
	var melee_text := "%d–%d / %s秒" % [int(info.damage_min), int(info.damage_max), _number(info.cooldown)] if float(info.damage_max) > 0 else "-"
	var ranged_text := "%d–%d / %s秒" % [int(info.get("ranged_damage_min", 0)), int(info.get("ranged_damage_max", 0)), _number(float(info.get("ranged_cooldown", 0)))] if float(info.get("ranged_damage_max", 0)) > 0 else "-"
	var columns := [
		["base_info_icons_sword", melee_text, 2.55 * s_12],
		["base_info_icons_arrow", ranged_text, 2.55 * s_12],
		["base_info_icons_armor", view.UnitInfo.armor_text(info.armor, info.immune == 131546), 1.2 * s_12],
		["base_info_icons_magic_armor", view.UnitInfo.armor_text(info.magic_armor, info.immune == 262180), 1.2 * s_12],
		["base_info_icons_cost" if info.enemy else "base_info_icons_lifetime", str(info.lives) if info.enemy else "%s秒" % _number(info.respawn), 1.2 * s_12]]
	var x := hp_w
	for column: Array in columns:
		paint.image(column[0], Vector2(x, 0))
		paint.label(column[1], Rect2(x + 19, -2, float(column[2]) - 19, 20), 12, Color.WHITE, "left", "middle", 1, 1, "unit:" + column[0], "infobar_stats")
		x += float(column[2])
	paint.pop()
	# Consume clicks on the entire bar, including empty space around its labels.
	paint.hit(Rect2(Vector2.ZERO, dimensions), "unit_info")
	paint.pop()

func _balloons() -> void:
	var sim: RefCounted = view.sim
	if int(sim.data.get("level", {}).get("id", 1)) != 1 or int(sim.data.get("level", {}).get("mode", 1)) != 1: return
	if view.targeting == "" and view.selected != "": return
	var built := false
	for t: Dictionary in sim.towers:
		if t.type != "": built = true
	var id := "TB_BUILD" if not built and sim.wave == 0 else ("TB_START" if sim.wave == 0 else "")
	if power_hint != "" and not power_hint_hidden: id = power_hint
	if id == "": return
	if id == "TB_START" and not wave_flags.hovered_flag().is_empty(): return
	var d: Dictionary = data.tutorial_balloons[id]
	var pos := Vector2(d.offset.x, d.offset.y)
	if d.origin == "world": pos = view.world(pos)
	elif d.origin == "bottom-right": pos += Vector2(view.view_width, 768)
	else: pos += Vector2(0, 768)
	if id == "TB_START" and not wave_flags.active.is_empty():
		pos = wave_flags.position(wave_flags.active[0]) + Vector2(-24, 58)
	paint.push(pos - _size(d.image) / 2)
	if id == "TB_START": paint.image(d.image, Vector2(0, _size(d.image).y), Vector2.ZERO, Color.WHITE, Vector2(1, -1))
	else: paint.image(d.image)
	for definition: Dictionary in data.slides.get(id, []):
		if id == "TB_START":
			definition = definition.duplicate(true); definition.pos.y += 20
		paint.source_label(definition, strings)
	paint.pop()

func _panel(id: String, dimensions: Vector2, preferred: float = 1.3, duration: float = 0.4) -> void:
	if panel_id != id: panel_id = id; panel_at = clock()
	var elapsed := clampf((clock() - panel_at) / duration, 0, 1)
	var ease := 1 + 2.70158 * pow(elapsed - 1, 3) + 1.70158 * pow(elapsed - 1, 2)
	var scale_value := minf(preferred, minf((view.view_width - 64) / dimensions.x, 650 / dimensions.y))
	paint.push(Vector2(view.view_width / 2, 384), scale_value * lerpf(0.5, 1, ease), elapsed)
	paint.push(-dimensions / 2)

func _end_panel() -> void: paint.pop(); paint.pop()

func _title(image: String, caption: String, at: Vector2, center: bool = true) -> void:
	var dimensions := _size(image)
	var pos := at - Vector2(dimensions.x / 2 if center else 0, dimensions.y)
	paint.image(image, pos)
	paint.label(caption, Rect2(pos + Vector2((dimensions.x - 208) / 2, 16), Vector2(208, 38)), 24, Color("f7f4b9"), "center", "middle", 1, 1, "", "h_noti")

func _tower_notice_card(image: String, prefix: String, subtitle: String, y: float) -> void:
	# NotificationView.create_layout(N_TOWER), including the zh-Hans subtitle offset.
	paint.image("notifications_newenemy", Vector2(0, y))
	paint.label(text(subtitle), Rect2(257, 74 + y, 320, 20), 15, Color("181a0f"), "left", "top", 0, 0, "", "body_slides")
	paint.label(text(prefix + "_NAME"), Rect2(255, 90 + y, 320, 40), 28, Color("181a0f"), "left", "top", 1, 0, "", "body_slides")
	paint.label(text(prefix + "_EXTRA"), Rect2(255, 130 + y, 320, 100), 17, Color("181a0f"), "left", "top", 0, 0, "", "body_slides")
	# KView.draw rotates by -r; Godot canvas transforms use the opposite sign.
	paint.push(Vector2(134, 160 + y), 1, 1, -PI / 24)
	paint.image(image, Vector2.ZERO, Vector2(0.5, 0.5))
	paint.image("notifications_polaroid_overlay", Vector2.ZERO, Vector2(0.5, 0.5))
	paint.pop()

func _tower_notice(id: String, notification: Dictionary) -> void:
	var dimensions := _size("notifications_newenemy")
	var dual: bool = notification.layout == "N_TOWER_2"
	var height := dimensions.y * 2 - 30 if dual else dimensions.y
	var button_size := _size("notifications_but_dark_bg_0001")
	var button_center := Vector2(450, height - 40) if dual else Vector2(475, 254)
	# Fit the title and protruding button without moving either within the source layout.
	var top := maxf(0, _size("notifications_tit_towers_bg").y - 40)
	var bottom := maxf(height, button_center.y + button_size.y)
	_panel(id, Vector2(dimensions.x, top + bottom))
	paint.push(Vector2(0, top))
	# Source adds the title and button before the papers, which cover their edges.
	_title("notifications_tit_towers_bg", "新防御塔解锁", Vector2(80, 40), false)
	paint.button("notifications_but_dark_bg_0001", button_center - Vector2(button_size.x / 2, 0), "好的！", "confirm", {}, true, "notice", "body")
	if dual:
		for i in range(2):
			_tower_notice_card(notification.images[i], notification.prefixes[i], notification.subs[i], i * (dimensions.y - 30))
	else:
		_tower_notice_card(notification.image, notification.prefix, notification.sub, 0)
	paint.pop()
	_end_panel()

func notice(id: String) -> void:
	view._dim()
	var notification: Dictionary = data.notifications[id]
	if notification.get("layout", "") in ["N_TOWER", "N_TOWER_2"]:
		_tower_notice(id, notification)
		return
	var power := id.begins_with("POWER_")
	var enemy := id.begins_with("enemy_")
	var paper: String = "notifications_newenemy" if power or enemy else notification.get("paper","notifications_newenemy")
	var dimensions := _size(paper)
	_panel(id, dimensions + Vector2(0, 48))
	if notification.get("layout", "") == "upgrade":
		var tier: String = "三级" if int(notification.get("tier", 2)) == 3 else "二级"
		_title("notifications_tit_towers_bg", tier + "防御塔", Vector2(80, 40), false)
		paint.image(paper)
		paint.label("现在可以升级防御塔！", Rect2(70, 45, 480, 40), 27, Color("181a0f"), "center", "middle")
		paint.label("选中已建造的防御塔，点击升级图标。升级会增强防御塔；金币不足时按钮不可用。", Rect2(65, 100, 500, 85), 20, Color("181a0f"), "left", "top")
		paint.label("本关四类防御塔均可升至" + tier + "。", Rect2(65, 195, 500, 40), 19, Color("181a0f"), "center", "middle")
		paint.button("notifications_but_dark_bg_0001", Vector2(400, 254), "知道了", "confirm", {}, true, "notice")
	elif enemy:
		_title("notifications_tit_newenemy_bg", "新敌人", Vector2(80, 40), false)
		paint.image(paper)
		var prefix := id.to_upper()
		paint.push(Vector2(134, 160), 1, 1, PI / 24)
		var enc_portrait: String = str(notification.get("encyclopedia_portrait", ""))
		if enc_portrait.is_empty():
			var info: Dictionary = view.sim.templates[id].get("info", {})
			enc_portrait = str(info.get("encyclopedia_portrait", ""))
			if enc_portrait.is_empty() and info.has("enc_icon"):
				enc_portrait = "encyclopedia_creeps_%04d" % int(info.enc_icon)
		paint.image(enc_portrait, Vector2.ZERO, Vector2(0.5, 0.5))
		paint.image("notifications_polaroid_overlay", Vector2.ZERO, Vector2(0.5, 0.5))
		paint.pop()
		paint.label(text(prefix + "_NAME"), Rect2(255, 50, 320, 36), 28, Color("181a0f"), "left", "top", 1, 0, "", "body_slides")
		paint.label(text(prefix + "_DESCRIPTION"), Rect2(255, 86, 320, 100), 19, Color("181a0f"), "left", "top")
		paint.label(text(prefix + "_EXTRA").replace("- ", "* "), Rect2(255, 187, 320, 90), 13, Color("921900"), "left", "top")
		paint.button("notifications_but_dark_bg_0001", Vector2(400, 254), "知道了", "confirm", {}, true, "notice")
	elif power:
		_title("notifications_tit_newpower_bg", text("NEW SPECIAL POWER!"), Vector2(80, 40), false)
		paint.image(paper)
		var image: String = notification.image
		paint.push(Vector2(134, 160), 1, 1, PI / 24)
		paint.image(image, Vector2.ZERO, Vector2(0.5, 0.5))
		paint.image("notifications_polaroid_overlay", Vector2.ZERO, Vector2(0.5, 0.5))
		paint.pop()
		paint.label(text(notification.prefix + "_NAME"), Rect2(255, 50, 320, 35), 28, Color("181a0f"), "left", "middle", 1, 0, "", "h_noti")
		var copy := text(notification.prefix + "_LARGE_DESCRIPTION")
		copy = copy.replace("%$T('power_reinforcements_control').cooldown%$", str(int(view.sim.templates.power_reinforcements_control.cooldown)))
		paint.label(copy, Rect2(255, 85, 320, 130), 17, Color("181a0f"), "left", "top")
		paint.button("notifications_but_dark_bg_0001", Vector2(475, 254) - Vector2(_size("notifications_but_dark_bg_0001").x / 2, 0), "知道了", "confirm", {}, true, "notice")
	else:
		var tutorial := id.begins_with("TUTORIAL_")
		_title("tutorial_tit_instructions_bg" if tutorial else "notifications_tit_generics_bg_0001", text("INSTRUCTIONS" if tutorial else "HINT"), Vector2(dimensions.x / 2, 32))
		paint.image(paper)
		for definition: Dictionary in data.slides[id]: paint.source_label(definition, strings)
		if tutorial and notification.has("next"):
			var button_size := _size("notifications_but_lightblue_bg_0001")
			paint.button("notifications_but_lightblue_bg_0001", Vector2(dimensions.x / 2 - 20 - button_size.x, dimensions.y - 30), "跳过说明", "skip_tutorial", {}, true, "notice")
			paint.button("notifications_but_lightblue_bg_0001", Vector2(dimensions.x / 2 + 20, dimensions.y - 30), "下一页", "confirm", {}, true, "notice")
		elif tutorial:
			var button_size := _size("tutorial_but_gotcha_bg_long_0001")
			var pos := Vector2((dimensions.x - button_size.x) / 2, dimensions.y - 24)
			paint.button("tutorial_but_gotcha_bg_long_0001", pos, "知道了！", "confirm", {}, true, "gotcha")
			paint.label(text("I'm ready. Now bring it on!"), Rect2(pos + Vector2(15, 26), Vector2(button_size.x - 30, 20)), 12, Color("fffec8"), "center", "middle", 1, 1)
		else: paint.button("notifications_but_lightblue_bg_0001", Vector2(300, 360), "知道了", "confirm", {}, true, "notice")
	_end_panel()

func pause() -> void:
	view._dim()
	var dimensions := _size("options_bg_notxt")
	_panel("pause", dimensions, 1.15, 0.25)
	paint.image("options_bg_notxt")
	paint.label("游戏暂停", Rect2(172, 28, 170, 32), 24, Color("fafafa"), "center", "middle", 1, 2, "", "h_popup")
	var settings: Node = view.get_parent().settings
	_volume("音效", 100, "sfx", settings.sfx_volume, 4)
	_volume("音乐", 184, "music", settings.music_volume, 1)
	var button_size := _size("options_button_bg_0001")
	for item in [[view.return_label, "map", 45 + button_size.x / 2], ["重新开始", "restart", ceil(dimensions.x / 2)], ["继续战斗", "pause", dimensions.x - 45 - button_size.x / 2]]:
		paint.button("options_button_bg_0001", Vector2(item[2] - button_size.x / 2, 338 - button_size.y / 2), item[0], item[1])
	_end_panel()

func _volume(caption: String, y: float, bus: String, value: float, index: int) -> void:
	var panel_w := _size("options_bg_notxt").x
	var track := _size("options_barBg")
	var at := Vector2((panel_w - track.x) * 0.5, y + 34.0)
	var fill := _size("options_bar")
	var offset := Vector2(track.x * 0.0266666667, track.y / 3.0)
	var hit_args := {"bus": bus, "track": paint.region(Rect2(at + offset, fill))}
	var dragging: bool = view.volume_drag.get("bus", "") == bus
	var over: bool = dragging or (view.hovered.begins_with("volume") and ('"bus": "%s"' % bus) in view.hovered)
	paint.label(caption, Rect2(0, y, panel_w, 28), 20, Color("e9e9b2"), "center", "middle", 1, 1, "pause_%s_label" % bus, "h_noti")
	paint.label("%d%%" % roundi(value * 100.0), Rect2(at.x + track.x - 64.0, y + 2.0, 64.0, 24.0), 14, Color("f6e484") if over else Color("cbb789"), "right", "middle", 1, 1, "pause_%s_pct" % bus, "body_bold")
	paint.image("options_barBg", at)
	if value > 0.001:
		paint.image_clip("options_bar", at + offset, Rect2(at + offset, Vector2(fill.x * value, fill.y)))
	var icon_index := index + (2 if dragging else (1 if over else 0))
	var knob_tint := Color(0.75, 0.75, 0.75, 1.0) if (value <= 0.001 and not over) else Color.WHITE
	paint.image("options_sounds_%04d" % icon_index, at + Vector2(offset.x + fill.x * value, track.y * 0.5), Vector2(0.5, 0.5), knob_tint)
	paint.hit(Rect2(at.x - 16.0, at.y - 12.0, track.x + 32.0, track.y + 24.0), "volume", hit_args)

func result() -> void:
	view._dim()
	if view.sim.result == "victory":
		victory.draw()
		return
	else:
		_panel("defeat", Vector2(455, 384), 1.25)
		paint.image("defeat_bg_notxt")
		paint.label("防线失守", Rect2(160, 81, 140, 32), 24, Color.WHITE, "center", "middle", 1, 2, "", "h_popup")
		paint.label("生命已经耗尽\n调整防御塔搭配，再试一次。", Rect2(104, 155, 246, 90), 15, Color.WHITE, "center", "middle", 3, 1)
		var dimensions := _size("options_button_bg_0001")
		paint.button("options_button_bg_0001", Vector2(84, 266), "重新开始", "restart")
		paint.button("options_button_bg_0001", Vector2(455 - 84 - dimensions.x, 266), view.return_label, "map")
	_end_panel()

func confirmed(id: String) -> void:
	panel_id = ""
	if id == "POWER_REINFORCEMENT" or id == "POWER_FIREBALL":
		power_hint = "TB_POWER2" if id == "POWER_REINFORCEMENT" else "TB_POWER1"; power_hint_hidden = false

func reset() -> void:
	selection_id = ""; closing_id = ""; panel_id = ""; power_mode.clear(); power_at.clear(); power_animation.clear(); power_hint = ""
	wave_flags.reset()
	power_fx.clear(); victory.reset()
	reward_fx.clear()
