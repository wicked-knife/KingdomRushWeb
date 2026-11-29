extends RefCounted
## Source-sized map HUD and popup compositions. Fixed artwork is never resized to fit text.
var view: Control
var paint: RefCounted
const Difficulty = preload("res://scripts/battle/dove_difficulty.gd")
const PAPER_INK := Color("403924")
const GOLD := Color("f7eaba")
var flow_cache := {}

func _init(owner_view: Control) -> void: view = owner_view; paint = view.paint

func draw() -> void:
	var sw: float = view.view_size.x
	_button("map_configBtn_0001", "map_configBtn_0002", Vector2(15, 5), "options")
	paint.image("mapStarsContainerEmpty", Vector2(sw - 347, 30))
	paint.image("mapStarsContainerIcons_0001", Vector2(sw - 287, 30))
	# map_counters_view.lua uses numbers_bold (TOONISH), a 110 x 36 box,
	# capital-height centering and a 2 px shadow, rather than italic numbers.
	paint.label("%d/%d" % [view.progress.total_stars(), view.progress.generation_max_stars()], Rect2(sw - 232, 40, 110, 36), 30, Color("e4bc72"), "left", "middle-caps", 1, 0, "map_stars", "numbers_bold", Vector2(2, 2), Color("25241e"))
	var buttons := [["mapButtons_notxt_0001", "mapButtons_notxt_0002", "英雄", 95.0], ["mapButtons_notxt_0010", "mapButtons_notxt_0011", "科技", sw - 440], ["mapButtons_notxt_0007", "mapButtons_notxt_0008", "图鉴", sw - 270], ["mapButtons_notxt_0004", "mapButtons_notxt_0005", "成就", sw - 100]]
	for item: Array in buttons:
		var at := Vector2(float(item[3]) - 113, 898)
		var hero_button: bool = item[2] == "英雄"
		var enc_button: bool = item[2] == "图鉴"
		var available: bool = hero_button or item[2] == "科技" or enc_button
		var action: String = "heroes" if hero_button else ("encyclopedia" if enc_button else "upgrades")
		var hovered_btn: bool = available and view.hovered == action + str({})
		var dual_hero: bool = hero_button and view.progress.heroes.selected.size() >= 2
		if dual_hero:
			_dual_hero_button(at, hovered_btn)
		else:
			paint.image(item[1] if hovered_btn else item[0], at, Vector2.ZERO, Color.WHITE if available else Color(0.65, 0.65, 0.65))
			if hero_button: _hero_icon(at)
		if item[2] == "科技":
			var points: int = view.progress.upgrade_summary().hint_available
			if points > 0:
				var star_size: Vector2 = paint.image_size("mapUpgradePointsAvailable")
				paint.push(at+Vector2(133,42)-star_size*0.85/2,0.85)
				paint.image("mapUpgradePointsAvailable")
				paint.display_label(str(points),Rect2(0,19,star_size.x,24),22,Color("4e2b07"),"numbers_bold","upgrade_points")
				paint.pop()
		paint.label(item[2], Rect2(at + Vector2(50, 121), Vector2(126, 30)), 18, Color("e4bc72"), "center", "middle", 1, 1, "", "h_map")
		if not available: paint.label("暂未开放", Rect2(at + Vector2(50, 151), Vector2(126, 24)), 15, Color("ccb58b"), "center", "middle", 1, 1)
		var hit_box := Rect2(at + Vector2(30, 16), Vector2(166, 156)) if dual_hero else Rect2(at + Vector2(40, 20), Vector2(146, 152))
		if view.overlay == "": paint.hit(hit_box, action if available else "unavailable")
	if view.overlay != "":
		paint._apply(); view.draw_rect(Rect2(Vector2.ZERO, view.view_size), Color(0, 0, 0, 0.58))
		# Underlying HUD is also inert while a modal is open.
		view.hits.clear()
		if view.overlay == "level": _level()
		elif view.overlay == "options": _options()
	if view.message_until > view.animation_player.time:
		paint.label(view.message, Rect2(sw / 2 - 360, 1002, 720, 42), 23, GOLD, "center", "middle", 2, 2)
	elif view.progress.notice != "":
		paint.label(view.progress.notice, Rect2(180, 1010, sw - 360, 50), 18, GOLD, "center", "middle", 2, 1)

func _hero_icon(at: Vector2) -> void:
	var selected: Array = view.progress.heroes.selected
	if selected.is_empty(): paint.image("mapButtons_portrait_hero_0000", at); return
	paint.image(view.progress.hero(selected[0]).map_icon, at)

func _dual_hero_button(at: Vector2, hovered: bool) -> void:
	# Twin-medallion crest redesigned for dual heroes: expands the original silver
	# wings symmetrically around two full brushed-steel hero medallions so neither
	# face is sliced, while keeping the original crown, nameplate, and hover glow.
	var selected: Array = view.progress.heroes.selected
	var frame: Dictionary = view._frame("mapButtons_notxt_0002" if hovered else "mapButtons_notxt_0001")
	if frame.is_empty(): return
	paint._apply()
	# 1. Expanded left & right silver wings from the source crest artwork (stop above plaque top at y=109).
	_draw_clipped_frame(frame, at, PackedVector2Array([Vector2(0, 34), Vector2(77, 34), Vector2(77, 109), Vector2(0, 109)]), Vector2(-11, 0))
	_draw_clipped_frame(frame, at, PackedVector2Array([Vector2(150, 34), Vector2(226, 34), Vector2(226, 109), Vector2(150, 109)]), Vector2(11, 0))
	# 2. Recessed dark-iron backing strictly tucked behind the central junction between crown, medallions, and plaque.
	var backing := PackedVector2Array([Vector2(113.5, 40), Vector2(132, 54), Vector2(136, 112), Vector2(91, 112), Vector2(95, 54)])
	var backing_pts := PackedVector2Array()
	for p: Vector2 in backing: backing_pts.append(p + at)
	view.draw_colored_polygon(backing_pts, Color("1d2126"))
	# 3. Top center crown diamond (clipped tightly so unshifted wing tips never appear).
	_draw_clipped_frame(frame, at, PackedVector2Array([Vector2(113.5, 8), Vector2(138, 36), Vector2(126, 51), Vector2(101, 51), Vector2(89, 36)]))
	# 4. Symmetrical twin brushed-steel medallions (Hero 1 left, Hero 2 right).
	var centers := [at + Vector2(83.5, 80.5), at + Vector2(143.5, 80.5)]
	var outer_r := 31.0
	if hovered:
		for c: Vector2 in centers:
			view.draw_circle(c, outer_r + 3.8, Color("ffcf33", 0.34))
			view.draw_circle(c, outer_r + 2.0, Color("ffea70", 0.92))
	_draw_hero_medallion(centers[1], outer_r, view.progress.hero(selected[1]).map_icon, hovered)
	_draw_hero_medallion(centers[0], outer_r, view.progress.hero(selected[0]).map_icon, hovered)
	# 5. Original wooden nameplate + bottom center diamond clasp on top so rims tuck cleanly.
	_draw_clipped_frame(frame, at, PackedVector2Array([Vector2(0, 110), Vector2(226, 110), Vector2(226, 184), Vector2(0, 184)]))
	_draw_clipped_frame(frame, at, PackedVector2Array([Vector2(113.5, 98), Vector2(125.5, 111), Vector2(113.5, 124), Vector2(101.5, 111)]))

func _draw_clipped_frame(frame: Dictionary, at: Vector2, clip_poly: PackedVector2Array, offset: Vector2 = Vector2.ZERO) -> void:
	var texture: AtlasTexture = frame.texture
	var trim: Vector2 = frame.trim * frame.ref_scale
	var dims: Vector2 = frame.logical_size * frame.ref_scale
	var bounds := PackedVector2Array([trim, trim + Vector2(dims.x, 0), trim + dims, trim + Vector2(0, dims.y)])
	var atlas_size: Vector2 = texture.atlas.get_size()
	for polygon: PackedVector2Array in Geometry2D.intersect_polygons(clip_poly, bounds):
		var points := PackedVector2Array(); var uv := PackedVector2Array()
		for point: Vector2 in polygon:
			points.append(point + offset + at)
			uv.append((texture.region.position + (point - trim) / dims * texture.region.size) / atlas_size)
		view.draw_polygon(points, PackedColorArray([Color.WHITE]), uv, texture.atlas)

func _draw_hero_medallion(center: Vector2, outer_r: float, icon_id: String, hovered: bool) -> void:
	var bevel_out := outer_r - 2.1
	var bevel_in := outer_r - 5.4
	var mid_r := (bevel_out + bevel_in) * 0.52
	var portrait_r := outer_r - 6.5
	var segments := 48
	# Subtle drop shadow & thick dark KR ink border.
	view.draw_circle(center + Vector2(1.0, 2.8), outer_r, Color(0.03, 0.04, 0.05, 0.42))
	view.draw_circle(center, outer_r, Color("161719"))
	# Directional brushed-steel metallic bevel ring (top-left bright silver -> bottom-right deep steel).
	var boost := 1.12 if hovered else 1.0
	for i in range(segments):
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var d0 := Vector2(cos(a0), sin(a0)); var d1 := Vector2(cos(a1), sin(a1))
		var c0_edge := _steel_color(a0, 0.0, boost); var c1_edge := _steel_color(a1, 0.0, boost)
		var c0_mid := _steel_color(a0, 1.0, boost); var c1_mid := _steel_color(a1, 1.0, boost)
		view.draw_polygon(
			PackedVector2Array([center + d0 * bevel_in, center + d0 * mid_r, center + d1 * mid_r, center + d1 * bevel_in]),
			PackedColorArray([c0_edge, c0_mid, c1_mid, c1_edge])
		)
		view.draw_polygon(
			PackedVector2Array([center + d0 * mid_r, center + d0 * bevel_out, center + d1 * bevel_out, center + d1 * mid_r]),
			PackedColorArray([c0_mid, c0_edge, c1_edge, c1_mid])
		)
	# Inner dark ink recess & warm dark backdrop.
	view.draw_circle(center, bevel_in, Color("161719"))
	view.draw_circle(center, portrait_r, Color("1c1712"))
	# Complete hero portrait mapped from its 226x184 circle center (113.5, 80.0) into portrait_r.
	var frame: Dictionary = view._frame(icon_id)
	if not frame.is_empty():
		var texture: AtlasTexture = frame.texture
		var trim: Vector2 = frame.trim * frame.ref_scale
		var dims: Vector2 = frame.logical_size * frame.ref_scale
		var atlas_size: Vector2 = texture.atlas.get_size()
		var src_center := Vector2(113.5, 80.0)
		var src_r := 32.8
		var min_uv := (texture.region.position + Vector2(0.5, 0.5)) / atlas_size
		var max_uv := (texture.region.position + texture.region.size - Vector2(0.5, 0.5)) / atlas_size
		var pts := PackedVector2Array(); var uvs := PackedVector2Array()
		for i in range(segments):
			var a := TAU * float(i) / float(segments)
			var dir := Vector2(cos(a), sin(a))
			pts.append(center + dir * portrait_r)
			var src_pt := src_center + dir * src_r
			var uv := (texture.region.position + (src_pt - trim) / dims * texture.region.size) / atlas_size
			uvs.append(Vector2(clampf(uv.x, min_uv.x, max_uv.x), clampf(uv.y, min_uv.y, max_uv.y)))
		view.draw_polygon(pts, PackedColorArray([Color.WHITE]), uvs, texture.atlas)
	# Subtle recessed inner vignette border.
	view.draw_arc(center, portrait_r - 0.6, 0.0, TAU, segments, Color(0.0, 0.0, 0.0, 0.32), 1.6, true)

func _steel_color(angle: float, ridge: float, boost: float) -> Color:
	var t := 0.5 + 0.5 * cos(angle + 2.15)
	var v := clampf((0.18 + 0.56 * t + 0.24 * ridge) * boost, 0.0, 1.0)
	return Color((60.0 + 162.0 * v) / 255.0, (66.0 + 165.0 * v) / 255.0, (72.0 + 166.0 * v) / 255.0, 1.0)

func _button(normal: String, over: String, at: Vector2, action: String, args: Dictionary = {}, enabled: bool = true, caption: String = "") -> void:
	var dimensions: Vector2 = paint.image_size(normal)
	paint.image(over if enabled and view.hovered == action + str(args) else normal, at, Vector2.ZERO, Color.WHITE if enabled else Color(0.55, 0.55, 0.55))
	if caption != "": paint.label(caption, Rect2(at + Vector2(8, 8), dimensions - Vector2(16, 16)), 22, GOLD, "center", "middle", 2, 1, "button:" + action, "button")
	paint.hit(Rect2(at, dimensions), action, args, enabled)

func _popup(frame: String) -> void:
	var dimensions: Vector2 = paint.image_size(frame)
	var factor := minf(1.0, minf((view.view_size.x - 60) / dimensions.x, 980.0 / dimensions.y))
	var at: Vector2 = (view.view_size - dimensions * factor) / 2 - Vector2(0, 50)
	paint.push(at, factor); paint.image(frame)

func _level() -> void:
	var stage: Dictionary = {}
	for item: Dictionary in view.definition.levels:
		if int(item.id) == view.selected_level: stage = item; break
	if stage.is_empty(): return
	var record: Dictionary = view.progress.record(view.selected_level)
	var stars := int(record.get("stars", 0))
	_popup("levelSelect_background")
	_button("levelSelect_closeBtn_0001", "levelSelect_closeBtn_0002", Vector2(1152, 30), "close")
	_title("%d %s" % [view.selected_level, stage.title], Vector2(214, 86), 360, 36, 2)
	paint.image(stage.thumbnail, Vector2(215, 190))
	paint.image("levelSelect_thumbFrame", Vector2(202, 175))
	for i in range(5):
		var badge := (1 if i < stars else 2) if i < 3 else ((3 if record.has(2) else 4) if i == 3 else (5 if record.has(3) else 6))
		paint.push(Vector2(310 + i * 35, 490), 0.8)
		paint.image("levelSelect_badges_%04d" % badge); paint.pop()
	var titles := [view.definition.strings.Campaign, view.definition.strings.Heroic, view.definition.strings.Iron]
	for index in range(3):
		var mode := index + 1
		var enabled: bool = mode == 1 or stars >= 3
		var base: int = [1, 5, 9][index] if enabled else [1, 4, 8][index]
		if mode == view.mode: base = [3, 7, 11][index]
		var at := Vector2(1105, 175 + index * 85)
		var args := {"mode": mode, "reason": "战役获得三星后开放挑战"}
		var over: bool = enabled and mode != view.mode and view.hovered == "mode" + str(args)
		# Locked tabs already have their own artwork; do not gray-tint them again.
		paint.image("levelSelect_Mode_notxt_%04d" % (base + 1 if over else base), at)
		paint.hit(Rect2(at, paint.image_size("levelSelect_Mode_notxt_%04d" % base)), "mode", args, enabled)
		var center_x := 53 if mode == view.mode else 40
		var ink := Color("8ed5f6") if mode == view.mode else (Color("5f3b26") if over else Color("c6865f"))
		paint.display_label(titles[index], Rect2(at + Vector2(center_x - 34, 47 if mode == 1 else 45), Vector2(68, 22)), 13, ink, "body", "mode_tab")
	_title(titles[view.mode - 1], Vector2(690, 84), 360, 32)
	if view.mode == 1:
		_description(str(stage.history))
	else:
		_description(view.definition.strings["LEVEL_MODE_HEROIC_DESCRIPTION" if view.mode == 2 else "LEVEL_MODE_IRON_DESCRIPTION"], 278)
		paint.image("levelSelect_modebg_notxt_0001", Vector2(682, 310))
		_title("挑战规则", Vector2(690, 270), 360, 26, 1, Color("8e835b"))
		var level: int = int(stage.rules.get("upgrades", {}).get("level", 0))
		var heroes: bool = stage.rules.get("upgrades", {}).get("heroe", false)
		paint.image("levelSelect_modeRules_0010", Vector2(710, 328))
		paint.label("科技等级上限\n%d" % level, Rect2(756, 328, 90, 46), 11, PAPER_INK, "center", "middle", 2)
		paint.image("levelSelect_modeRules_%04d" % (11 if heroes else 9), Vector2(890, 328))
		paint.label("允许英雄" if heroes else "无英雄", Rect2(936, 328, 90, 46), 11, PAPER_INK, "center", "middle", 2)
		if view.mode == 3:
			paint.image("levelSelect_modebg_notxt_0002", Vector2(682, 380))
			for index in range(4):
				var locked: Array = stage.rules.get("iron", [])
				var value: int = 2 * index + (2 if ["archers", "barracks", "mages", "artillery"][index] in locked else 1)
				paint.image("levelSelect_modeRules_%04d" % value, Vector2(770 + index * 50, 400))
	var diff: int = view.progress.difficulty()
	_button("levelSelect_difficulty_%04d" % (2 * diff - 1), "levelSelect_difficulty_%04d" % (2 * diff), Vector2(982, 522), "cycle_difficulty")
	if record.has(view.mode): paint.image("levelSelect_difficultyCompleted_%04d" % int(record[view.mode]), Vector2(690, 520))
	var playable: bool = view.progress.is_playable(view.selected_level, view.mode, diff)
	var battle_args := {"reason": "战役获得三星后开放挑战" if view.mode != 1 and stars < 3 else "此关卡玩法暂未开放"}
	var tech_error: String = view.progress.upgrade_summary().error
	if not tech_error.is_empty(): battle_args.reason = tech_error
	_button("levelSelect_startMode_notxt_%04d" % (2 * view.mode - 1), "levelSelect_startMode_notxt_%04d" % (2 * view.mode), Vector2(805, 470), "battle", battle_args, playable)
	var over: bool = playable and view.hovered == "battle" + str(battle_args)
	var ink := Color.WHITE if over else Color("f3c698")
	var edge := Color("ce2316") if over else Color("5f060d")
	if not playable: ink = Color("a38b72")
	paint.display_label("进入", Rect2(805, 537, 122, 26), 15, ink, "h_noti", "battle_caption_top", 3, edge)
	paint.display_label("战斗", Rect2(805, 557, 122, 36), 22, ink, "h_noti", "battle_caption_bottom", 3, edge)
	if not playable:
		paint.label("科技方案暂不支持" if not tech_error.is_empty() else ("需要战役三星" if view.mode != 1 and stars < 3 else "暂未开放"), Rect2(784, 593, 164, 30), 20, Color("a04423"), "center", "middle", 1, 0, "", "button")
	paint.pop()

func _title(value: String, at: Vector2, width: float, font_size: int, lines: int = 1, ink: Color = Color("645934")) -> void:
	var rect := Rect2(at + Vector2(60, 0), Vector2(width - 120, 80 if lines == 2 else 40))
	paint.label(value, rect, font_size, ink, "center", "middle", lines, 0, "level_title", "h_book")
	# Decorative curls follow the measured title width, as in the source.
	var half: float = paint.audit[-1].extent.x / 2
	paint.image("levelSelect_volutas_0001", at + Vector2(width / 2 - half - 8, rect.size.y / 2 + 3), Vector2(0, 0.5), Color.WHITE, Vector2(-1, 1))
	paint.image("levelSelect_volutas_0001", at + Vector2(width / 2 + half + 10, rect.size.y / 2 + 3), Vector2(0, 0.5))

func _description(value: String, bottom: float = 468) -> void:
	paint.image("levelSelect_capitular_bg", Vector2(690, 124))
	# Exclude the crown ornament and the font's internal line leading.
	paint.display_label(value.substr(0, 1), Rect2(694, 155, 80, 70), 56, GOLD, "capitals", "history_capital")
	_history(value.substr(1), Rect2(700, 154, 350, bottom - 154))

func _history(value: String, rect: Rect2) -> void:
	# Keep mandatory breaks beside the capital, then join the remaining CJK
	# lines as add_level_description does, without translation-file paragraph gaps.
	value = value.replace("\r", "")
	var face: Font = view.fonts.font_for("body")
	var key := str([value, rect.size, face.get_instance_id()])
	if not flow_cache.has(key):
		for half_size in range(35, 11, -1):
			var nominal := half_size / 2.0
			var actual: int = view.fonts.size_for("body", nominal)
			var paragraph := TextParagraph.new(); paragraph.width = 272
			paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			paragraph.add_string(value, face, actual, "zh_CN")
			var count := 0; var height := 0.0
			var beside_lines := maxi(1, ceili(71.0 / paragraph.get_line_size(0).y))
			while count < mini(paragraph.get_line_count(), beside_lines):
				height += paragraph.get_line_size(count).y; count += 1
			var end := paragraph.get_line_range(maxi(0, count - 1)).y
			var remainder := value.substr(end).replace("\n", "")
			var rest := TextParagraph.new(); rest.width = rect.size.x; rest.break_flags = paragraph.break_flags
			rest.add_string(remainder, face, actual, "zh_CN")
			flow_cache[key] = {"first": value.left(end).strip_edges(), "rest": remainder, "height": height, "size": nominal}
			if height + rest.get_size().y <= rect.size.y: break
	var flow: Dictionary = flow_cache[key]
	paint.label(flow.first, Rect2(rect.position + Vector2(76, 0), Vector2(272, flow.height)), flow.size, PAPER_INK, "left", "top", 0, 0, "level_history")
	paint.label(flow.rest, Rect2(rect.position + Vector2(0, flow.height), Vector2(rect.size.x, rect.size.y - flow.height)), flow.size, PAPER_INK, "left", "top", 0, 0, "level_history")

func _options() -> void:
	_popup("options_bg_notxt")
	paint.label("选 项", Rect2(200, 34, 320, 48), 34, Color.WHITE, "center", "middle", 1, 2, "", "h_popup")
	_volume("音效", 130, "sfx", view.settings.sfx_volume, 4)
	_volume("音乐", 235, "music", view.settings.music_volume, 1)
	paint.label("%s难度" % Difficulty.label_for(view.progress.difficulty()), Rect2(200, 358, 320, 40), 26, GOLD, "center", "middle", 1, 1)
	_button("options_button_bg_0001", "options_button_bg_0002", Vector2(78, 445), "menu", {}, true, "返回主菜单")
	_button("options_button_bg_0001", "options_button_bg_0002", Vector2(420, 445), "close", {}, true, "继续")
	paint.pop()

func _volume(caption: String, y: float, bus: String, value: float, index: int) -> void:
	var track: Vector2 = paint.image_size("options_barBg")
	var at := Vector2((720.0 - track.x) * 0.5, y + 42.0)
	var fill: Vector2 = paint.image_size("options_bar")
	var offset := Vector2(track.x * 0.0266666667, track.y / 3.0)
	var hit_args := {"bus": bus, "track": paint.region(Rect2(at + offset, fill))}
	var dragging: bool = view.volume_drag.get("bus", "") == bus
	var over: bool = dragging or (view.hovered.begins_with("volume") and ('"bus": "%s"' % bus) in view.hovered)
	paint.label(caption, Rect2(240, y, 240, 30), 25, GOLD, "center", "middle", 1, 1, "options_%s_label" % bus)
	paint.label("%d%%" % roundi(value * 100.0), Rect2(at.x + track.x - 84.0, y + 2.0, 84.0, 28.0), 18, Color("f6e484") if over else Color("cbb789"), "right", "middle", 1, 1, "options_%s_pct" % bus, "body_bold")
	paint.image("options_barBg", at)
	if value > 0.001:
		paint.image_clip("options_bar", at + offset, Rect2(at + offset, Vector2(fill.x * value, fill.y)))
	var icon_index := index + (2 if dragging else (1 if over else 0))
	var knob_tint := Color(0.75, 0.75, 0.75, 1.0) if (value <= 0.001 and not over) else Color.WHITE
	paint.image("options_sounds_%04d" % icon_index, at + Vector2(offset.x + fill.x * value, track.y * 0.5), Vector2(0.5, 0.5), knob_tint)
	paint.hit(Rect2(at.x - 22.0, at.y - 16.0, track.x + 44.0, track.y + 32.0), "volume", hit_args)
