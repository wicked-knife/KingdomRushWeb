extends Control
## Source hero_room_view.lua coordinates. All child controls share the panel transform.
const Layout = preload("res://scripts/battle/dove_ui_layout.gd")
const Loader = preload("res://scripts/services/hero_loader.gd")
const GOLD := Color("e7e1b5")
const SKILL_TAB_X := -176.0
const SKILL_TAB_BOTTOM_Y := 648.0
const SKILL_PANEL_RECT := Rect2(91.0, 436.0, 742.0, 213.0)
const DETAIL_SCROLL_POS := Vector2(114.0, 496.0)
const DETAIL_SCROLL_SIZE := Vector2(700.0, 128.0)
var map: Control
var progress: RefCounted
var fonts: RefCounted
var paint: RefCounted
var loader: Node
var catalog: RefCounted
var frames := {}
var zoom := 1.0
var view_size := Vector2(1920, 1080)
var panel_at := Vector2.ZERO
var panel_scale := 1.35
var hits: Array = []
var hovered := ""
var shown := ""
var details_mode := false
var skill := 0
var scroll: ScrollContainer
var grid: Control
var detail_scroll: ScrollContainer
var detail_text: RichTextLabel
var voice: AudioStreamPlayer
var click_sound: AudioStreamPlayer
var streams := {}
var load_fraction := 0.0
var display_fraction := 0.0
var stats_time := 0.0

class ThumbGrid extends Control:
	var room: Control
	var paint: RefCounted
	var zoom := 1.0
	var hits: Array = []
	var hovered := ""
	func _frame(id: String) -> Dictionary: return room._frame(id)
	func _draw() -> void:
		if paint == null or not room.loader.loaded: return
		hits.clear(); paint.begin()
		var rows: Array = room.progress.hero_definition.heroes
		for i in rows.size():
			var row: Dictionary = rows[i]
			var at := Vector2((i % 7) * 46, (i / 7) as int * 50)
			paint.push(at, 0.625)
			paint.image(row.thumbnail)
			paint.image("hero_room_thumbs_0000")
			if not room.progress.is_hero_unlocked(row.name): paint.image("hero_room_portraits_lock")
			if room.shown == row.name: paint.image("hero_room_thumbs_select_0000")
			if hovered == row.name: paint.image("hero_room_thumbs_select_0003")
			var slot: int = room.progress.heroes.selected.find(row.name)
			if slot >= 0:
				var thumb_size: Vector2 = paint.image_size("hero_room_thumbs_0000")
				paint.image("hero_room_thumbs_select_0000", thumb_size * 0.5, Vector2(0.5, 0.5), Color.WHITE, Vector2(1.1, 1.1))
				paint.display_label(str(slot + 1), Rect2(thumb_size * 0.45, thumb_size * 0.5), 32, Color.WHITE, "h", "slot", 3, Color.BLACK)
			paint.hit(Rect2(0, 0, 74, 74), "hero", {"id": row.name})
			paint.pop()
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			hovered = ""
			for hit: Dictionary in hits:
				if hit.rect.has_point(event.position): hovered = hit.args.id
			mouse_default_cursor_shape = CURSOR_POINTING_HAND if hovered != "" else CURSOR_ARROW
			queue_redraw()
		elif event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_LEFT:
				for hit: Dictionary in hits:
					if hit.rect.has_point(event.position): room.show_hero(hit.args.id); room.play_sound("GUIQuickMenuOpen"); accept_event(); break
			elif event.button_index == MOUSE_BUTTON_RIGHT: room.map.close_overlay(); accept_event()
	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT: hovered = ""; queue_redraw()

func initialize(owner_map: Control) -> void:
	map = owner_map; progress = map.progress; fonts = map.fonts
	name = "HeroRoom"; set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); mouse_filter = MOUSE_FILTER_STOP
	paint = Layout.new(self, fonts, 1080)
	loader = Loader.new(); add_child(loader)
	loader.progress_changed.connect(func(done: int, total: int): load_fraction = float(done) / maxf(1, total); queue_redraw())
	voice = AudioStreamPlayer.new(); voice.playback_type = AudioServer.PLAYBACK_TYPE_STREAM; voice.bus = "SFX"; add_child(voice)
	click_sound = AudioStreamPlayer.new(); click_sound.playback_type = AudioServer.PLAYBACK_TYPE_STREAM; click_sound.bus = "SFX"; add_child(click_sound)
	scroll = ScrollContainer.new(); scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	scroll.size = Vector2(355, 244); add_child(scroll)
	grid = ThumbGrid.new(); grid.room = self; grid.custom_minimum_size = Vector2(330, ceil(progress.hero_rows.size() / 7.0) * 50 + 3)
	grid.mouse_filter = MOUSE_FILTER_PASS; grid.paint = Layout.new(grid, fonts, 1080); scroll.add_child(grid)
	detail_scroll = ScrollContainer.new(); detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	detail_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO; detail_scroll.size = DETAIL_SCROLL_SIZE; add_child(detail_scroll)
	detail_text = RichTextLabel.new(); detail_text.fit_content = true; detail_text.scroll_active = false; detail_text.custom_minimum_size = Vector2(DETAIL_SCROLL_SIZE.x - 24.0, 0)
	detail_text.add_theme_font_override("normal_font", fonts.font_for("body")); detail_text.add_theme_font_size_override("normal_font_size", fonts.size_for("body", 16))
	detail_text.add_theme_constant_override("line_separation", 5)
	detail_text.add_theme_color_override("default_color", Color("ebe4be")); detail_text.mouse_filter = MOUSE_FILTER_PASS; detail_scroll.add_child(detail_text)
	for container: ScrollContainer in [scroll, detail_scroll]:
		var bar := container.get_v_scroll_bar()
		var track := StyleBoxFlat.new(); track.bg_color = Color("18120cc8"); track.set_corner_radius_all(5); track.content_margin_left = 6; track.content_margin_right = 6
		var thumb := StyleBoxFlat.new(); thumb.bg_color = Color("997944dc"); thumb.set_corner_radius_all(5)
		var thumb_hi := StyleBoxFlat.new(); thumb_hi.bg_color = Color("cfa85bf0"); thumb_hi.set_corner_radius_all(5)
		var thumb_press := StyleBoxFlat.new(); thumb_press.bg_color = Color("e5c16eff"); thumb_press.set_corner_radius_all(5)
		bar.add_theme_stylebox_override("scroll", track)
		bar.add_theme_stylebox_override("grabber", thumb)
		bar.add_theme_stylebox_override("grabber_highlight", thumb_hi)
		bar.add_theme_stylebox_override("grabber_pressed", thumb_press)
		bar.focus_mode = Control.FOCUS_NONE
		container.gui_input.connect(_scroll_input)
		bar.gui_input.connect(_scroll_input)
	hide()

func _scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		map.close_overlay(); get_viewport().set_input_as_handled()

func open() -> void:
	show()
	if shown == "": shown = progress.heroes.selected[0] if not progress.heroes.selected.is_empty() else "hero_gerald"
	if loader.loaded: show_hero(shown); return
	_load.call_deferred()

func _load() -> void:
	if loader.loading: return
	load_fraction = 0.0; display_fraction = 0.0
	scroll.hide(); detail_scroll.hide()
	frames.clear(); streams.clear(); catalog = null
	if await loader.initialize():
		catalog = loader.catalog; show_hero(shown)
	queue_redraw()

func _layout_panel() -> void:
	zoom = size.y / 1080.0; view_size = size / maxf(0.001, zoom)
	panel_scale = minf(1.35, minf((view_size.x - 60.0) / 920.0, (1080.0 - 40.0) / 752.0))
	panel_at = (view_size - Vector2(920.0, 752.0) * panel_scale) * 0.5
	if details_mode and panel_at.x + SKILL_TAB_X * panel_scale < 16.0:
		var total_w := 920.0 - SKILL_TAB_X
		panel_scale = minf(1.35, minf((view_size.x - 32.0) / total_w, (1080.0 - 40.0) / 752.0))
		var left_edge := (view_size.x - total_w * panel_scale) * 0.5
		panel_at = Vector2(left_edge - SKILL_TAB_X * panel_scale, (1080.0 - 752.0 * panel_scale) * 0.5)
	for item: Array in [[scroll, Vector2(128, 146)], [detail_scroll, DETAIL_SCROLL_POS]]:
		item[0].position = (panel_at + item[1] * panel_scale) * zoom
		item[0].scale = Vector2.ONE * panel_scale * zoom
	scroll.visible = loader.loaded
	detail_scroll.visible = loader.loaded and details_mode

func _process(delta: float) -> void:
	if not visible: return
	stats_time += delta
	if not loader.loaded:
		display_fraction = move_toward(display_fraction, load_fraction, maxf(0.35, absf(load_fraction - display_fraction) * 8.0) * delta)
	_layout_panel()
	queue_redraw()

func _frame(id: String) -> Dictionary:
	if not frames.has(id):
		if catalog != null:
			var atlas: Dictionary = catalog.load_group("heroes")
			frames[id] = catalog.get_frame("heroes", id) if atlas.lookup.has(id) else map._frame(id)
		else:
			frames[id] = map._frame(id)
	return frames[id]

func _draw() -> void:
	if paint == null: return
	hits.clear(); paint.begin()
	if not loader.loaded:
		_draw_loading()
		return
	_layout_panel()
	paint.push(panel_at, panel_scale)
	paint.image("heroroom_bg")
	var row: Dictionary = progress.hero(shown)
	var strings: Dictionary = progress.hero_definition.strings
	paint.label(strings["HERO ROOM"], Rect2(335, 26, 260, 45), 34, GOLD, "center", "middle", 1, 2, "hero_room_title", "h")
	paint.label(strings["Select hero"], Rect2(157, 108, 300, 30), 19, GOLD, "center", "middle", 1, 1, "hero_select_title", "h")
	if row.portrait_fallback:
		paint.push(Vector2(602, 140), 2.0); paint.image(row.portrait); paint.pop()
	else: paint.image(row.portrait, Vector2(585, 112), Vector2.ZERO, Color.WHITE, Vector2(0.77, 0.76))
	paint.display_label(row.title, Rect2(562, 329, 255, 54), 30, Color("f5d98a"), "h", "hero_name", 2, Color("582600"))
	if details_mode:
		_draw_skill_details(row)
	else:
		paint.image("heroroom_descriptionBox", Vector2(89, 432))
		paint.label(strings.MAP_HEROROOM_BIO, Rect2(136, 442, 330, 24), 17, Color("9b4e1d"), "left", "bottom", 1, 0, "hero_bio_title", "body_bold")
		paint.label(row.bio, Rect2(136, 468, 330, 85), 15, GOLD, "left", "top", 0, 0, "hero_bio")
		paint.label(strings["Special abilities"], Rect2(136, 556, 330, 24), 17, Color("9b4e1d"), "left", "bottom", 1, 0, "hero_special_title", "body_bold")
		paint.label(row.special, Rect2(136, 582, 330, 65), 15, GOLD, "left", "top", 0, 0, "hero_special")
		for stat in range(4):
			for dot in mini(8, mini(int(row.stats[stat]), int(stats_time * 20))):
				paint.image("heroroom_buttons", Vector2(610 + dot * 20, 483 + stat * 35))
	# The source select group is above the description plate in sibling order.
	if not progress.is_hero_unlocked(shown):
		paint.image("heroroom_unlock", Vector2(567, 396))
		var avail: Dictionary = row.get("available", {})
		var unlock_arg: String = "%s %d" % [str(avail.get("gen", "kr1")).to_upper(), int(avail.get("level", row.get("available_level", 1)))]
		paint.label(strings.MAP_HERO_ROOM_UNLOCK % unlock_arg, Rect2(644, 417, 138, 36), 12, Color.WHITE, "center", "middle", 2, 1, "hero_unlock", "sans_bold")
	else:
		var selected: bool = shown in progress.heroes.selected
		_button("heroroom_selectBtn_0001" if selected else "heroroom_selectBtn_0003", Vector2(612, 400), strings.MAP_HERO_ROOM_DESELECT if selected else strings.MAP_HERO_ROOM_SELECT, "deselect" if selected else "select")
	_button("heroroom_btnDone_large_0001", Vector2(665.5, 662.5), strings.BUTTON_DONE, "close")
	_button("heroroom_btnDone_large_0001", Vector2(151.5, 662.5), "英雄资料" if details_mode else "技能详情", "toggle")
	paint.image("levelSelect_closeBtn_0002" if hovered == "close_icon" + str({}) else "levelSelect_closeBtn_0001", Vector2(869, 23))
	paint.hit(Rect2(869, 23, 40, 38), "close_icon")
	if progress.notice != "": paint.label(progress.notice, Rect2(90, 728, 740, 24), 12, GOLD, "center", "middle", 1)
	paint.pop()

func _draw_skill_details(row: Dictionary) -> void:
	var entries: Array = row.get("details", [])
	var active_index := clampi(skill, 0, maxi(0, entries.size() - 1))
	# Recessed steel-framed slate box matching heroroom_descriptionBox geometry and palette.
	var box := SKILL_PANEL_RECT
	paint._apply()
	_draw_round_box(Rect2(box.position + Vector2(0.0, 5.0), box.size), 10.0, Color(0.0, 0.0, 0.0, 0.42))
	_draw_round_box(box.grow(1.5), 11.0, Color("100c08"))
	_draw_round_box(box, 10.0, Color("6c6e70"))
	_draw_round_stroke(box.grow(-0.8), 9.2, Color("b4b5b4", 0.85), 1.4)
	_draw_round_box(box.grow(-4.0), 7.5, Color("292018"))
	_draw_round_box(box.grow(-6.0), 6.5, Color("2c241b"))
	var body_band := Rect2(box.position.x + 6.5, box.position.y + 50.0, box.size.x - 13.0, box.size.y - 56.5)
	_draw_round_box(body_band, 5.0, Color("221c15"))
	_draw_round_stroke(box.grow(-6.5), 6.0, Color("5a4c38", 0.55), 1.0)
	# Skill header title + thin antique-gold divider rule below the select/unlock overlap zone.
	if not entries.is_empty():
		var cx := box.position.x + 28.0
		var cy := box.position.y + 27.0
		var diamond := PackedVector2Array([Vector2(cx, cy - 5.5), Vector2(cx + 5.5, cy), Vector2(cx, cy + 5.5), Vector2(cx - 5.5, cy)])
		draw_colored_polygon(diamond, Color("d8a948"))
		draw_polyline(PackedVector2Array([diamond[0], diamond[1], diamond[2], diamond[3], diamond[0]]), Color("38240c"), 1.0, true)
		var rule_y := box.position.y + 49.0
		draw_line(Vector2(box.position.x + 20.0, rule_y), Vector2(box.end.x - 20.0, rule_y), Color("8d7142", 0.45), 1.2, true)
		paint.label(str(entries[active_index].title), Rect2(box.position.x + 42.0, box.position.y + 10.0, 424.0, 34.0), 22, Color("f6df8c"), "left", "middle", 1, 1, "skill_detail_title", "h")
	# Dove-style vertical GGOptionsButton skill stack along the left side of heroroom_bg.
	var count := entries.size()
	var y_step := minf(78.0, 560.0 / maxf(1.0, float(count - 1)))
	for i in count:
		var btn_at := Vector2(SKILL_TAB_X, SKILL_TAB_BOTTOM_Y - float(count - 1 - i) * y_step)
		var is_selected := (i == active_index)
		var is_hovered := hovered == "skill" + str({"index": i})
		var sprite_id := "options_button_bg_0002" if (is_selected or is_hovered) else "options_button_bg_0001"
		var tint := Color.WHITE if (is_selected or not is_hovered) else Color(0.96, 0.94, 0.90, 1.0)
		paint.image(sprite_id, btn_at, Vector2.ZERO, tint)
		if is_selected:
			paint._apply()
			var tip_x := btn_at.x + 192.0
			var mid_y := btn_at.y + 38.0
			var arrow := PackedVector2Array([Vector2(tip_x - 7.5, mid_y - 7.5), Vector2(tip_x + 1.5, mid_y), Vector2(tip_x - 7.5, mid_y + 7.5)])
			draw_colored_polygon(arrow, Color("f3cb5b"))
			draw_polyline(PackedVector2Array([arrow[0], arrow[1], arrow[2], arrow[0]]), Color("281a08"), 1.4, true)
		var ink := Color("fff4bc") if is_selected else (Color("f6e484") if is_hovered else GOLD)
		paint.label(str(entries[i].title), Rect2(btn_at + Vector2(20.0, 13.0), Vector2(154.0, 48.0)), 20, ink, "center", "middle", 1, 1, "skill_title_%d" % i, "h")
		paint.hit(Rect2(btn_at + Vector2(8.0, 6.0), Vector2(178.0, 64.0)), "skill", {"index": i})

func _draw_loading() -> void:
	var is_error: bool = not loader.loading
	var card_size := Vector2(488.0, 234.0) if is_error else Vector2(448.0, 168.0)
	var card_pos := (view_size - card_size) * 0.5
	var card_rect := Rect2(card_pos, card_size)
	var radius := 12.0
	paint._apply()
	# Minimalist floating dark-walnut card with soft drop shadow and antique-gold hairline border.
	_draw_round_box(Rect2(card_pos + Vector2(0, 8), card_size), radius + 2.0, Color(0.0, 0.0, 0.0, 0.36))
	_draw_round_box(card_rect.grow(2.0), radius + 2.0, Color("110d0a", 0.96))
	_draw_round_box(card_rect, radius, Color("201a15", 0.96))
	_draw_round_stroke(card_rect.grow(-1.0), radius - 1.0, Color("9a7d4a", 0.72), 1.6)
	_draw_round_stroke(card_rect.grow(-5.0), radius - 4.0, Color("473826", 0.55), 1.0)
	# Subtle top-right close icon so loading can always be dismissed cleanly.
	var close_at := Vector2(card_rect.end.x - 46.0, card_rect.position.y + 14.0)
	var close_over := hovered == "close" + str({})
	paint.image("levelSelect_closeBtn_0002" if close_over else "levelSelect_closeBtn_0001", close_at)
	paint.hit(Rect2(close_at - Vector2(4, 4), Vector2(42, 40)), "close")
	if not is_error:
		var ratio := clampf(maxf(display_fraction, load_fraction if load_fraction >= 1.0 else display_fraction), 0.0, 1.0)
		var pct := int(round(clampf(load_fraction, 0.0, 1.0) * 100.0))
		paint.label("英雄殿堂", Rect2(card_pos.x + 36.0, card_pos.y + 24.0, card_size.x - 72.0, 34.0), 25, Color("f4dfa2"), "center", "middle", 1, 1, "hero_loading_title", "h")
		# Thin decorative gold divider rule centered beneath the title.
		paint._apply()
		var rule_y := card_pos.y + 66.0
		var rule_w := 160.0
		var rule_x := card_pos.x + (card_size.x - rule_w) * 0.5
		draw_line(Vector2(rule_x, rule_y), Vector2(rule_x + rule_w, rule_y), Color("8d7142", 0.42), 1.2, true)
		# Sleek pill progress track + warm-gold fill + gentle sheen sweep.
		var bar_rect := Rect2(card_pos.x + 42.0, card_pos.y + 92.0, card_size.x - 84.0, 12.0)
		var bar_r := bar_rect.size.y * 0.5
		_draw_round_box(bar_rect.grow(1.5), bar_r + 1.5, Color("100c09"))
		_draw_round_box(bar_rect, bar_r, Color("1a1410"))
		_draw_round_stroke(bar_rect, bar_r, Color("6b5435", 0.78), 1.1)
		var fill_w := bar_rect.size.x * ratio
		if fill_w > 1.0:
			var fill_rect := Rect2(bar_rect.position + Vector2(1.0, 1.0), Vector2(maxf(bar_rect.size.y - 2.0, fill_w - 2.0), bar_rect.size.y - 2.0))
			fill_rect.size.x = minf(fill_rect.size.x, bar_rect.size.x - 2.0)
			var fr := fill_rect.size.y * 0.5
			_draw_round_box(fill_rect, fr, Color("d49b3b"))
			# Subtle top specular band along the filled progress capsule.
			var hi_rect := Rect2(fill_rect.position + Vector2(2.0, 1.0), Vector2(maxf(0.0, fill_rect.size.x - 4.0), fill_rect.size.y * 0.42))
			if hi_rect.size.x > 2.0:
				_draw_round_box(hi_rect, hi_rect.size.y * 0.5, Color("fae29a", 0.52))
			# Gentle animated sheen gliding across the gold bar.
			var sweep := fmod(stats_time * 0.85, 1.35) - 0.15
			var sheen_x := bar_rect.position.x + bar_rect.size.x * sweep
			var sheen_left := maxf(fill_rect.position.x + 2.0, sheen_x - 26.0)
			var sheen_right := minf(fill_rect.end.x - 2.0, sheen_x + 26.0)
			if sheen_right > sheen_left + 2.0:
				_draw_round_box(Rect2(sheen_left, fill_rect.position.y + 1.0, sheen_right - sheen_left, fill_rect.size.y - 2.0), (fill_rect.size.y - 2.0) * 0.5, Color("fff6cf", 0.28))
		# Clean bottom status row: quiet subtitle left, crisp percentage right.
		paint.label("正在加载英雄资源…", Rect2(bar_rect.position.x, bar_rect.end.y + 14.0, bar_rect.size.x - 76.0, 24.0), 15, Color("b9a88a"), "left", "middle", 1, 0, "hero_loading_status")
		paint.label("%d%%" % pct, Rect2(bar_rect.end.x - 72.0, bar_rect.end.y + 14.0, 72.0, 24.0), 16, Color("ecd084"), "right", "middle", 1, 0, "hero_loading_percent", "numbers_bold")
	else:
		paint.label("英雄殿堂加载失败", Rect2(card_pos.x + 48.0, card_pos.y + 24.0, card_size.x - 96.0, 34.0), 24, Color("f0b796"), "center", "middle", 1, 1, "hero_loading_error_title", "h")
		var err_msg: String = str(loader.error_message)
		var reason: String = err_msg if not err_msg.is_empty() else "资源读取中断，请重试"
		paint.label(reason, Rect2(card_pos.x + 36.0, card_pos.y + 70.0, card_size.x - 72.0, 68.0), 16, Color("cbbba0"), "center", "middle", 3, 0, "hero_loading_error_msg")
		var btn_w := 124.0; var btn_h := 42.0; var gap := 22.0
		var start_x := card_pos.x + (card_size.x - (btn_w * 2.0 + gap)) * 0.5
		var btn_y := card_pos.y + card_size.y - 66.0
		_draw_loading_btn(Rect2(start_x, btn_y, btn_w, btn_h), "重试", "retry", true)
		_draw_loading_btn(Rect2(start_x + btn_w + gap, btn_y, btn_w, btn_h), "返回", "close", false)

func _draw_loading_btn(rect: Rect2, caption: String, action: String, primary: bool) -> void:
	var over := hovered == action + str({})
	var r := 8.0
	paint._apply()
	var bg := (Color("5a4122") if over else Color("433019")) if primary else (Color("352d25") if over else Color("28211b"))
	var border := (Color("f0ce78") if over else Color("b48f4e")) if primary else (Color("99866a") if over else Color("685947"))
	var ink := Color("fff2c6") if over else (Color("f4dfa2") if primary else Color("d7c7aa"))
	_draw_round_box(rect, r, bg)
	_draw_round_stroke(rect, r, border, 1.5)
	paint.label(caption, rect, 18, ink, "center", "middle", 1, 1, "hero_loading_" + action, "button")
	paint.hit(rect, action)

func _round_rect_points(rect: Rect2, radius: float, corner_steps: int = 6) -> PackedVector2Array:
	var r := clampf(radius, 0.0, minf(rect.size.x, rect.size.y) * 0.5)
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(rect.end.x - r, rect.position.y + r), -PI * 0.5, 0.0],
		[Vector2(rect.end.x - r, rect.end.y - r), 0.0, PI * 0.5],
		[Vector2(rect.position.x + r, rect.end.y - r), PI * 0.5, PI],
		[Vector2(rect.position.x + r, rect.position.y + r), PI, PI * 1.5],
	]
	for corner: Array in corners:
		var c: Vector2 = corner[0]; var a0: float = corner[1]; var a1: float = corner[2]
		for s in range(corner_steps + 1):
			var a := lerpf(a0, a1, float(s) / float(corner_steps))
			var pt := c + Vector2(cos(a), sin(a)) * r
			if pts.is_empty() or pt.distance_squared_to(pts[pts.size() - 1]) > 0.01:
				pts.append(pt)
	while pts.size() > 1 and pts[pts.size() - 1].distance_squared_to(pts[0]) <= 0.01:
		pts.resize(pts.size() - 1)
	return pts

func _draw_round_box(rect: Rect2, radius: float, color: Color) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5: return
	var pts := _round_rect_points(rect, radius)
	if pts.size() >= 3:
		draw_colored_polygon(pts, color)

func _draw_round_stroke(rect: Rect2, radius: float, color: Color, width: float) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5: return
	var pts := _round_rect_points(rect, radius)
	if pts.size() < 3: return
	pts.append(pts[0])
	draw_polyline(pts, color, width, true)

func _button(image: String, at: Vector2, text: String, action: String) -> void:
	var over := hovered == action + str({})
	paint.image(image.replace("_0001", "_0002").replace("_0003", "_0004") if over else image, at)
	var dimensions: Vector2 = paint.image_size(image)
	paint.display_label(text, Rect2(at + Vector2(16, 5), dimensions - Vector2(32, 16)), 24, GOLD, "button", action, 1)
	paint.hit(Rect2(at, dimensions), action)

func show_hero(id: String) -> void:
	if progress.hero(id).is_empty(): return
	shown = id; skill = 0; stats_time = 0; _update_detail()
	grid.queue_redraw(); queue_redraw()

func _update_detail() -> void:
	var entries: Array = progress.hero(shown).get("details", [])
	if entries.is_empty(): return
	skill = clampi(skill, 0, entries.size() - 1)
	detail_text.text = entries[skill].text
	detail_scroll.scroll_vertical = 0

func tab_focus() -> void:
	var selected: Array = progress.heroes.selected
	if selected.is_empty(): return
	var index: int = selected.find(shown)
	show_hero(selected[(index + 1) % selected.size()])
	var rows: Array = progress.hero_definition.heroes
	for i in rows.size():
		if rows[i].name == shown:
			var top := (i / 7) as int * 50
			if top < scroll.scroll_vertical: scroll.scroll_vertical = top
			elif top + 53 > scroll.scroll_vertical + 244: scroll.scroll_vertical = top + 53 - 244

func _action(action: String, args: Dictionary = {}) -> void:
	hits.clear(); hovered = ""
	match action:
		"close", "close_icon": map.close_overlay(); return
		"retry": _load(); return
		"toggle": details_mode = not details_mode; _update_detail(); _layout_panel()
		"skill": skill = int(args.index); _update_detail()
		"select":
			if progress.select_hero(shown): play_sound(progress.hero(shown).get("sound", ""), true)
		"deselect": progress.deselect_hero(shown)
	play_sound("GUIBuyUpgrade" if action in ["select", "deselect"] else "GUIButtonCommon")
	map.queue_redraw(); grid.queue_redraw(); queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		hovered = ""
		for hit: Dictionary in hits:
			if hit.rect.has_point(event.position / zoom): hovered = hit.action + str(hit.args)
		mouse_default_cursor_shape = CURSOR_POINTING_HAND if hovered != "" else CURSOR_ARROW
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT: map.close_overlay()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			for hit: Dictionary in hits:
				if hit.rect.has_point(event.position / zoom): _action(hit.action, hit.args); break
	accept_event(); queue_redraw()

func play_sound(id: String, is_voice: bool = false) -> void:
	if id == "" or catalog == null or DisplayServer.get_name() == "headless": return
	var sound: Dictionary = catalog.get_sound(id)
	if sound.is_empty(): return
	var path: String = sound.paths[randi_range(0, sound.paths.size() - 1)]
	if not streams.has(path): streams[path] = load(path)
	var player: AudioStreamPlayer = voice if is_voice else click_sound
	player.stop(); player.stream = streams[path]; player.volume_db = linear_to_db(float(sound.get("gain", 1))); player.play()

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not visible and voice != null: voice.stop(); click_sound.stop()

func _exit_tree() -> void:
	voice.stop(); voice.stream = null; click_sound.stop(); click_sound.stream = null
	frames.clear(); streams.clear(); catalog = null
