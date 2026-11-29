extends Control
## Source Dove EncyclopediaView (all-desktop/screen_map.lua:4847-6502) in 1080-reference units.
## All artwork, text fitting, uniform thumbnail borders, and hit regions share one parent transform.
const Layout = preload("res://scripts/battle/dove_ui_layout.gd")
const Loader = preload("res://scripts/services/encyclopedia_loader.gd")

const BG_SIZE := Vector2(1200.0, 716.0)
const TOP_EXTRA := 92.0
const TOTAL_SIZE := Vector2(1200.0, 808.0)
const LEFT_ORIGIN := Vector2(210.0, 18.0)
const RIGHT_ORIGIN := Vector2(570.0, 18.0)
const PAGE_MAX_SLOTS := 11
const PAGE_SLOT_STEP := 40.0

const TAB_INK_SELECTED := Color("e0f2fd")
const TAB_OUTLINE_SELECTED := Color(8.0 / 255.0, 32.0 / 255.0, 46.0 / 255.0, 1.0)
const TAB_INK_NORMAL := Color("c6865f")
const TAB_OUTLINE_NORMAL := Color(75.0 / 255.0, 35.0 / 255.0, 17.0 / 255.0, 1.0)

const PAGE_TITLE_INK := Color(100.0 / 255.0, 89.0 / 255.0, 51.0 / 255.0, 1.0)
const DETAIL_TITLE_INK := Color(148.0 / 255.0, 94.0 / 255.0, 58.0 / 255.0, 1.0)
const SPECIAL_TITLE_INK := Color(116.0 / 255.0, 105.0 / 255.0, 66.0 / 255.0, 1.0)

const THUMB_COLORS := {
	"normal": Color(255.0 / 255.0, 251.0 / 255.0, 222.0 / 255.0, 1.0),
	"hover": Color(247.0 / 255.0, 243.0 / 255.0, 181.0 / 255.0, 1.0),
	"select": Color(255.0 / 255.0, 219.0 / 255.0, 51.0 / 255.0, 1.0),
}
const THUMB_OUTLINE := Color(140.0 / 255.0, 125.0 / 255.0, 90.0 / 255.0, 1.0)

const PAGE_FILL := {
	"over": Color(255.0 / 255.0, 255.0 / 255.0, 0.0 / 255.0, 1.0),
	"selected": Color(99.0 / 255.0, 89.0 / 255.0, 49.0 / 255.0, 1.0),
	"disabled": Color(45.0 / 255.0, 40.0 / 255.0, 30.0 / 255.0, 160.0 / 255.0),
}
const PAGE_FONT := {
	"normal": Color(99.0 / 255.0, 81.0 / 255.0, 49.0 / 255.0, 1.0),
	"over": Color(165.0 / 255.0, 136.0 / 255.0, 16.0 / 255.0, 1.0),
	"selected": Color(247.0 / 255.0, 231.0 / 255.0, 0.0 / 255.0, 1.0),
	"disabled": Color(160.0 / 255.0, 145.0 / 255.0, 115.0 / 255.0, 180.0 / 255.0),
}

var map: Control
var progress: RefCounted
var fonts: RefCounted
var paint: RefCounted
var loader: Node
var catalog: RefCounted
var definition := {}
var frames := {}
var streams := {}
var sfx_player: AudioStreamPlayer

var zoom := 1.0
var view_size := Vector2(1920.0, 1080.0)
var panel_at := Vector2.ZERO
var panel_scale := 1.2
var hits: Array = []
var hovered := ""

var active_tab := "towers" # "towers" | "creeps"
var tower_page := 1
var creep_page := 1
var selected_tower_index := -1
var selected_creep_index := -1
var detail_tower_level := 1 # 1: base stats + special, 2: skill level diffs
var selected_skill_index := 0

var load_fraction := 0.0
var display_fraction := 0.0
var anim_time := 0.0


static func compute_page_slots(total_pages: int, current_page: int, max_slots: int = PAGE_MAX_SLOTS) -> Array:
	var slots: Array = []
	if total_pages < 1:
		return slots
	var clamped_current := clampi(current_page, 1, total_pages)
	var visible_slots := mini(total_pages, max_slots)
	var needs_arrows := total_pages > max_slots
	var number_slots := visible_slots - 2 if needs_arrows else visible_slots
	var first_number := 1
	if needs_arrows:
		first_number = clamped_current - int(floor(float(number_slots - 1) / 2.0))
		first_number = clampi(first_number, 1, total_pages - number_slots + 1)
	if needs_arrows:
		slots.append({
			"text": "<",
			"arrow": true,
			"enabled": clamped_current > 1,
			"selected": false,
			"page": maxi(1, clamped_current - number_slots),
		})
	for page in range(first_number, first_number + number_slots):
		slots.append({
			"text": str(page),
			"arrow": false,
			"enabled": true,
			"selected": page == clamped_current,
			"page": page,
		})
	if needs_arrows:
		slots.append({
			"text": ">",
			"arrow": true,
			"enabled": clamped_current < total_pages,
			"selected": false,
			"page": mini(total_pages, clamped_current + number_slots),
		})
	return slots


func initialize(owner_map: Control) -> void:
	map = owner_map
	progress = map.progress
	fonts = map.fonts
	name = "EncyclopediaRoom"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP
	paint = Layout.new(self, fonts, 1080)
	loader = Loader.new()
	add_child(loader)
	loader.progress_changed.connect(func(done: int, total: int):
		load_fraction = float(done) / maxf(1.0, float(total))
		queue_redraw()
	)
	sfx_player = AudioStreamPlayer.new()
	sfx_player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	sfx_player.bus = "SFX"
	add_child(sfx_player)
	hide()


func open() -> void:
	show()
	hits.clear()
	hovered = ""
	active_tab = "towers"
	tower_page = 1
	creep_page = 1
	detail_tower_level = 1
	selected_skill_index = 0
	if loader.loaded:
		definition = loader.definition
		_select_first_unlocked_on_page("towers", tower_page)
		queue_redraw()
		return
	_load.call_deferred()


func _load() -> void:
	if loader.loading:
		return
	load_fraction = 0.0
	display_fraction = 0.0
	frames.clear()
	streams.clear()
	catalog = null
	definition = {}
	if await loader.initialize():
		catalog = loader.catalog
		definition = loader.definition
		_select_first_unlocked_on_page(active_tab, tower_page if active_tab == "towers" else creep_page)
	queue_redraw()


func _towers_per_page() -> int:
	return maxi(1, int(definition.get("towers_per_page", 20)))


func _creeps_per_page() -> int:
	return maxi(1, int(definition.get("creeps_per_page", 64)))


func total_pages_for(tab: String) -> int:
	if definition.is_empty():
		return 0
	var count: int = definition.towers.size() if tab == "towers" else definition.creeps.size()
	var per_page: int = _towers_per_page() if tab == "towers" else _creeps_per_page()
	return maxi(1, ceili(float(count) / float(per_page)))


func _select_first_unlocked_on_page(tab: String, page: int) -> void:
	if definition.is_empty():
		selected_tower_index = -1
		selected_creep_index = -1
		return
	if tab == "towers":
		var per_page := _towers_per_page()
		var start := (page - 1) * per_page
		var stop := mini(definition.towers.size(), start + per_page)
		selected_tower_index = -1
		selected_skill_index = 0
		for idx in range(start, stop):
			if progress.is_tower_unlocked(str(definition.towers[idx].name)):
				selected_tower_index = idx
				return
	else:
		var per_page := _creeps_per_page()
		var start := (page - 1) * per_page
		var stop := mini(definition.creeps.size(), start + per_page)
		selected_creep_index = -1
		for idx in range(start, stop):
			if progress.is_enemy_seen(str(definition.creeps[idx].template_name)):
				selected_creep_index = idx
				return


func _active_tower_variant(row: Dictionary) -> Dictionary:
	var diff: int = progress.difficulty()
	var branch := str(row.get("upgrade_class", "archers"))
	var up_levels: Dictionary = progress.current_upgrade_levels()
	var lvl: int = clampi(int(up_levels.get(branch, 0)), 0, 6)
	var vmap: Dictionary = row.get("variant_map", {})
	var vidx := int(vmap.get("%d:%d" % [diff, lvl], vmap.get("2:0", 0)))
	var variants: Array = row.get("variants", [])
	if vidx < 0 or vidx >= variants.size():
		return {}
	return variants[vidx]


func _active_creep_variant(row: Dictionary) -> Dictionary:
	var diff := str(progress.difficulty())
	var variants: Dictionary = row.get("variants", {})
	return variants.get(diff, variants.get("2", {}))


func _layout_panel() -> void:
	if size.y <= 0.0:
		return
	zoom = size.y / 1080.0
	view_size = size / maxf(0.001, zoom)
	panel_scale = minf(1.2, minf((view_size.x - 48.0) / TOTAL_SIZE.x, (1080.0 - 48.0) / TOTAL_SIZE.y))
	panel_at = Vector2(
		(view_size.x - BG_SIZE.x * panel_scale) * 0.5,
		(1080.0 - TOTAL_SIZE.y * panel_scale) * 0.5 + TOP_EXTRA * panel_scale
	)


func _process(delta: float) -> void:
	if not visible:
		return
	anim_time += delta
	if not loader.loaded:
		display_fraction = move_toward(display_fraction, load_fraction, maxf(0.35, absf(load_fraction - display_fraction) * 8.0) * delta)
		queue_redraw()


func _frame(id: String) -> Dictionary:
	if not frames.has(id):
		if catalog != null:
			var atlas: Dictionary = catalog.load_group("encyclopedia")
			if atlas.get("lookup", {}).has(id):
				frames[id] = catalog.get_frame("encyclopedia", id)
			else:
				frames[id] = map._frame(id)
		else:
			frames[id] = map._frame(id)
	return frames[id]


func _str(key: String, fallback: String = "") -> String:
	return str(definition.get("strings", {}).get(key, fallback if not fallback.is_empty() else key))


func _draw() -> void:
	if paint == null or not visible or size.y <= 0.0:
		return
	_layout_panel()
	hits.clear()
	paint.begin()
	if not loader.loaded:
		_draw_loading()
		return
	paint.push(panel_at, panel_scale)
	# Source draws bookmarks behind encyclopedia_bg so the book covers their lower edges.
	_draw_tabs()
	paint.image("encyclopedia_bg")
	_draw_close_button()
	if active_tab == "towers":
		_draw_towers_left()
		_draw_tower_right()
	else:
		_draw_creeps_left()
		_draw_creep_right()
	paint.pop()


func _draw_tabs() -> void:
	var towers_active := active_tab == "towers"
	# Towers bookmark at (200, -82) relative to encyclopedia_bg top-left.
	var t_at := Vector2(200.0, -82.0)
	var t_hover := not towers_active and hovered == "tab" + str({"tab": "towers"})
	var t_img := "encyclopedia_buttons_notxt_0001" if towers_active else ("encyclopedia_buttons_notxt_0003" if t_hover else "encyclopedia_buttons_notxt_0002")
	paint.image(t_img, t_at)
	_draw_tab_label(_str("Towers", "防御塔"), t_at + Vector2(56.0, 81.0 if towers_active else 86.0), towers_active, -deg_to_rad(4.0), "tab_towers")
	if not towers_active:
		paint.hit(Rect2(t_at + Vector2(6.0, 8.0), Vector2(96.0, 92.0)), "tab", {"tab": "towers"})

	# Enemies bookmark at (300, -92) relative to encyclopedia_bg top-left.
	var e_at := Vector2(300.0, -92.0)
	var e_hover := towers_active and hovered == "tab" + str({"tab": "creeps"})
	var e_img := "encyclopedia_buttons_notxt_0004" if not towers_active else ("encyclopedia_buttons_notxt_0006" if e_hover else "encyclopedia_buttons_notxt_0005")
	paint.image(e_img, e_at)
	_draw_tab_label(_str("Enemies", "敌人"), e_at + Vector2(56.0, 81.0 if not towers_active else 90.0), not towers_active, -deg_to_rad(2.0), "tab_creeps")
	if towers_active:
		paint.hit(Rect2(e_at + Vector2(6.0, 8.0), Vector2(96.0, 92.0)), "tab", {"tab": "creeps"})


func _draw_tab_label(caption: String, center: Vector2, selected: bool, rotation: float, audit_id: String) -> void:
	paint.push(center, 1.0, 1.0, rotation)
	var ink := TAB_INK_SELECTED if selected else TAB_INK_NORMAL
	var edge := TAB_OUTLINE_SELECTED if selected else TAB_OUTLINE_NORMAL
	paint.display_label(caption, Rect2(-31.0, -9.0, 62.0, 18.0), 16.0, ink, "body", audit_id, 2, edge)
	paint.pop()


func _draw_close_button() -> void:
	var at := Vector2(BG_SIZE.x - 52.0, 16.0)
	var over := hovered == "close" + str({})
	paint.image("levelSelect_closeBtn_0002" if over else "levelSelect_closeBtn_0001", at)
	paint.hit(Rect2(at, paint.image_size("levelSelect_closeBtn_0001")), "close")


func _draw_section_title(text: String, center_x: float, y: float, width: float, font_size: float, ink: Color, deco_y: float, deco_scale: float, deco_alpha: float, audit_id: String) -> void:
	paint.label(text, Rect2(center_x - width * 0.5, y, width, 50.0 if font_size <= 24.0 else 70.0), font_size, ink, "center", "middle", 1, 0, audit_id, "h_book")
	var half_w := 0.0
	if not paint.audit.is_empty():
		half_w = float(paint.audit[-1].extent.x) * 0.5
	var tint := Color(1.0, 1.0, 1.0, deco_alpha)
	paint.image("encyclopedia_rightArt", Vector2(center_x - half_w - 10.0, deco_y), Vector2(1.0, 0.5), tint, Vector2(deco_scale, 1.0))
	paint.image("encyclopedia_rightArt", Vector2(center_x + half_w + 13.0, deco_y), Vector2(1.0, 0.5), tint, Vector2(-deco_scale, 1.0))


func _draw_thumb_cell(kind: String, sprite_name: String, center: Vector2, state: String, action: String, args: Dictionary, enabled: bool) -> void:
	var outer := Vector2(80.0, 76.0) if kind == "tower" else Vector2(56.0, 54.0)
	var border := 5.0 if kind == "tower" else 4.0
	var cell_scale := 1.0 if kind == "tower" else 0.75
	paint.push(center, cell_scale)
	var top_left := -outer * 0.5
	var outer_rect := Rect2(top_left, outer)
	var inner_rect := Rect2(top_left + Vector2(border, border), outer - Vector2(border * 2.0, border * 2.0))
	# 1) Content cropped cleanly from the source atlas into the inner aperture.
	var frame: Dictionary = _frame(sprite_name)
	if not frame.is_empty():
		var tex: AtlasTexture = frame.texture
		var crop_info: Dictionary = definition.get("thumb_crops", {}).get(sprite_name, {})
		var src_rect := tex.region
		if crop_info.has("rect"):
			var r: Array = crop_info.rect
			src_rect = Rect2(tex.region.position + Vector2(float(r[0]), float(r[1])), Vector2(float(r[2]), float(r[3])))
		paint._apply()
		draw_texture_rect_region(tex.atlas, inner_rect, src_rect, Color.WHITE)
	# 2) Uniform solid border frame around the aperture + 1px outline (exact Dove colors).
	paint._apply()
	var frame_color: Color = THUMB_COLORS.get(state, THUMB_COLORS.normal)
	draw_rect(Rect2(outer_rect.position, Vector2(outer.x, border)), frame_color)
	draw_rect(Rect2(Vector2(outer_rect.position.x, outer_rect.end.y - border), Vector2(outer.x, border)), frame_color)
	draw_rect(Rect2(Vector2(outer_rect.position.x, outer_rect.position.y + border), Vector2(border, outer.y - border * 2.0)), frame_color)
	draw_rect(Rect2(Vector2(outer_rect.end.x - border, outer_rect.position.y + border), Vector2(border, outer.y - border * 2.0)), frame_color)
	draw_rect(Rect2(outer_rect.position + Vector2(0.5, 0.5), outer - Vector2(1.0, 1.0)), THUMB_OUTLINE, false, 1.0)
	if enabled:
		paint.hit(outer_rect, action, args, true)
	paint.pop()


func _draw_towers_left() -> void:
	paint.push(LEFT_ORIGIN)
	_draw_section_title(_str("Towers", "防御塔"), 183.0, 24.0, 366.0, 40.0, PAGE_TITLE_INK, 60.0, 1.0, 1.0, "left_title_towers")
	var towers: Array = definition.towers
	var per_page := _towers_per_page()
	var start := (tower_page - 1) * per_page
	for d in range(per_page):
		var idx := start + d
		if idx >= towers.size():
			break
		var row: Dictionary = towers[idx]
		var unlocked: bool = progress.is_tower_unlocked(str(row.name))
		var sprite_name := str(row.thumbnail) if unlocked else "encyclopedia_tower_thumbs_lock"
		var pos := Vector2(float(d % 4) * 88.0 + 50.0, float(int(d / 4)) * 85.0 + 120.0)
		var args := {"index": idx}
		var state := "normal"
		if unlocked:
			if idx == selected_tower_index:
				state = "select"
			elif hovered == "select_tower" + str(args):
				state = "hover"
		_draw_thumb_cell("tower", sprite_name, pos, state, "select_tower", args, unlocked)
	_draw_page_bar("towers", total_pages_for("towers"), tower_page)
	paint.pop()


func _draw_creeps_left() -> void:
	paint.push(LEFT_ORIGIN)
	_draw_section_title(_str("Enemies", "敌人"), 186.0, 24.0, 372.0, 40.0, PAGE_TITLE_INK, 60.0, 1.0, 1.0, "left_title_creeps")
	var creeps: Array = definition.creeps
	var per_page := _creeps_per_page()
	var start := (creep_page - 1) * per_page
	for d in range(per_page):
		var idx := start + d
		if idx >= creeps.size():
			break
		var row: Dictionary = creeps[idx]
		var seen: bool = progress.is_enemy_seen(str(row.template_name))
		var sprite_name := str(row.thumbnail) if seen else "encyclopedia_creep_thumbs_lock"
		var pos := Vector2(float(d % 8) * 47.25 + 35.0, float(int(d / 8)) * 47.25 + 140.0)
		var args := {"index": idx}
		var state := "normal"
		if seen:
			if idx == selected_creep_index:
				state = "select"
			elif hovered == "select_creep" + str(args):
				state = "hover"
		_draw_thumb_cell("creep", sprite_name, pos, state, "select_creep", args, seen)
	_draw_page_bar("creeps", total_pages_for("creeps"), creep_page)
	paint.pop()


func _draw_page_bar(tab: String, total_pages: int, current_page: int) -> void:
	var slots := compute_page_slots(total_pages, current_page)
	if slots.is_empty():
		return
	var pf: Dictionary = definition.get("page_frame", {"sprite": "encyclopedia_pageNbr_clean", "w": 44, "h": 42, "inner": [10, 9, 23, 24]})
	var bw := float(pf.w)
	var bh := float(pf.h)
	var inner: Array = pf.inner
	var bx := 192.0
	var by := 530.0
	var start_x := bx - PAGE_SLOT_STEP * float(slots.size() - 1) * 0.5
	for i in slots.size():
		var slot: Dictionary = slots[i]
		var center := Vector2(start_x + PAGE_SLOT_STEP * float(i), by)
		var top_left := center - Vector2(bw * 0.5, bh * 0.5)
		var args := {"tab": tab, "page": int(slot.page)}
		var clickable: bool = bool(slot.enabled) and not bool(slot.selected)
		var is_over := clickable and hovered == "page" + str(args)
		var state := "disabled" if not bool(slot.enabled) else ("selected" if bool(slot.selected) else ("over" if is_over else "normal"))
		paint.image(str(pf.sprite), top_left)
		if PAGE_FILL.has(state):
			paint._apply()
			draw_rect(Rect2(top_left + Vector2(float(inner[0]), float(inner[1])), Vector2(float(inner[2]), float(inner[3]))), PAGE_FILL[state])
		var caption := str(slot.text)
		var fs := 20.0 if caption.length() <= 1 else (15.0 if caption.length() == 2 else 11.0)
		paint.label(caption, Rect2(top_left, Vector2(bw, bh)), fs, PAGE_FONT.get(state, PAGE_FONT.normal), "center", "middle", 1, 0, "page_%s_%d" % [tab, i], "h_book")
		if clickable:
			paint.hit(Rect2(top_left, Vector2(bw, bh)), "page", args, true)


func _draw_locked_placeholder(is_tower: bool) -> void:
	paint.push(RIGHT_ORIGIN)
	var heading := "未解锁防御塔" if is_tower else "未遭遇敌人"
	_draw_section_title(heading, 300.0, 44.0, 280.0, 22.0, DETAIL_TITLE_INK, 60.0, 0.7, 1.0, "right_locked_title")
	paint.image("encyclopedia_frame", Vector2(300.0, 175.0), Vector2(0.5, 0.5))
	var lock_sprite := "encyclopedia_tower_thumbs_lock" if is_tower else "encyclopedia_creep_thumbs_lock"
	paint.image(lock_sprite, Vector2(300.0, 175.0), Vector2(0.5, 0.5), Color.WHITE, Vector2(1.4, 1.4))
	var body := "本页暂无已解锁的进阶防御塔。\n继续推进战役关卡即可解锁并查看详细属性与技能。" if is_tower else "本页敌人尚未在战斗中遭遇。\n继续挑战后续关卡即可自动点亮对应条目。"
	paint.label(body, Rect2(115.0, 305.0, 370.0, 120.0), 17.0, Color("403924"), "center", "middle", 4, 0, "right_locked_hint")
	paint.pop()


func _draw_tower_right() -> void:
	if selected_tower_index < 0 or selected_tower_index >= definition.towers.size():
		_draw_locked_placeholder(true)
		return
	var row: Dictionary = definition.towers[selected_tower_index]
	if not progress.is_tower_unlocked(str(row.name)):
		_draw_locked_placeholder(true)
		return
	var variant := _active_tower_variant(row)
	if variant.is_empty():
		_draw_locked_placeholder(true)
		return
	if detail_tower_level == 2 and not variant.get("skills", []).is_empty():
		_draw_tower_skills(row, variant)
	else:
		detail_tower_level = 1
		_draw_tower_overview(row, variant)


func _draw_tower_overview(row: Dictionary, variant: Dictionary) -> void:
	paint.push(RIGHT_ORIGIN)
	_draw_section_title(str(row.title), 300.0, 36.0, 280.0, 22.0, DETAIL_TITLE_INK, 60.0, 0.7, 1.0, "tower_detail_title")
	# Fit tower portrait into Dove's (260, 250) target box then scale by (0.7, 0.708).
	var psize: Vector2 = paint.image_size(str(row.portrait))
	var fit := 1.0
	if psize.x > 0.0 and psize.y > 0.0:
		fit = minf(260.0 / psize.x, 250.0 / psize.y)
	paint.image(str(row.portrait), Vector2(300.0, 175.0), Vector2(0.5, 0.5), Color.WHITE, Vector2(0.7 * fit, 0.708 * fit))
	paint.image("encyclopedia_frame", Vector2(300.0, 175.0), Vector2(0.5, 0.5))
	paint.label(str(row.description), Rect2(135.0, 280.0, 330.0, 62.0), 16.0, Color.BLACK, "center", "top", 3, 0, "tower_detail_desc")
	paint.image("encyclopedia_rightPages_0001", Vector2(305.0, 352.0), Vector2(0.5, 0.0))

	var stats: Array = variant.get("stats", [])
	var mx := 200.0
	var my := 380.0
	for i in stats.size():
		var item: Dictionary = stats[i]
		paint.image(str(item.icon), Vector2(mx, my), Vector2(0.5, 0.5))
		var lwidth := 180.0 if (stats.size() == 3 and i == 2) else 85.0
		paint.label(str(item.text), Rect2(mx + 20.0, my - 12.0, lwidth, 26.0), 15.0, Color.BLACK, "left", "middle", 2, 0, "tower_stat_%d" % i)
		mx += 125.0
		if mx > 400.0:
			mx = 200.0
			my = 420.0

	_draw_section_title(_str("Specials", "特技"), 300.0, 456.0, 190.0, 20.0, SPECIAL_TITLE_INK, 478.0, 0.7, 0.6, "tower_special_heading")
	paint.label(str(variant.get("special", "")), Rect2(150.0, 502.0, 300.0, 74.0), 15.0, Color.BLACK, "center", "top", 4, 0, "tower_special_text")

	if not variant.get("skills", []).is_empty():
		_draw_options_button(Vector2(520.0, 636.0), _str("Skills", "技能"), "tower_skills")
	paint.pop()


func _draw_tower_skills(_row: Dictionary, variant: Dictionary) -> void:
	paint.push(RIGHT_ORIGIN)
	_draw_section_title(_str("Specials", "特技"), 300.0, 36.0, 190.0, 20.0, SPECIAL_TITLE_INK, 60.0, 0.7, 0.6, "skills_heading")
	var skills: Array = variant.get("skills", [])
	if skills.is_empty():
		paint.pop()
		return
	selected_skill_index = clampi(selected_skill_index, 0, skills.size() - 1)
	var tw := 360.0
	var iw := ceilf(tw / float(skills.size()))
	for i in skills.size():
		var sk: Dictionary = skills[i]
		var px := 120.0 + float(2 * i + 1) * iw * 0.5
		var is_selected := i == selected_skill_index
		var args := {"index": i}
		var is_over := hovered == "select_skill" + str(args)
		var icon_id := str(sk.icon)
		var isize: Vector2 = paint.image_size(icon_id)
		var fit := 1.0
		if isize.x > 0.0 and isize.y > 0.0:
			fit = minf(58.0 / isize.x, 57.0 / isize.y)
		var tint := Color.WHITE if (is_selected or is_over) else Color(0.55, 0.55, 0.55, 1.0)
		var scale_val := 0.65 * fit
		paint.image(icon_id, Vector2(px, 94.0), Vector2(0.5, 0.5), tint, Vector2(scale_val, scale_val))
		var hit_w := 58.0 * 0.65
		var hit_h := 57.0 * 0.65
		paint.hit(Rect2(px - hit_w * 0.5 - 6.0, 94.0 - hit_h * 0.5 - 4.0, hit_w + 12.0, hit_h + 26.0), "select_skill", args)
		paint.label(str(sk.title), Rect2(px - iw * 0.5, 116.0, iw, 34.0), 14.0, Color.BLACK, "center", "top", 2, 0, "skill_tab_%d" % i)

	var active_skill: Dictionary = skills[selected_skill_index]
	var levels: Array = active_skill.get("levels", [])
	var max_lv := maxi(1, levels.size())
	var row_height := 142.0 if max_lv <= 3 else (142.0 * 3.0 / float(max_lv))
	var base_y := 156.0
	for i in levels.size():
		var lv: Dictionary = levels[i]
		var y := base_y + float(i) * row_height
		paint.label(str(lv.header), Rect2(100.0, y, 400.0, 32.0), 22.0, PAGE_TITLE_INK, "left", "middle", 1, 0, "skill_lv_header_%d" % i, "h_book")
		var runs := _decode_runs(lv.get("runs", []))
		paint.rich_label(runs, Rect2(100.0, y + 32.0, 400.0, maxf(44.0, row_height - 36.0)), 15.0, "skill_lv_desc_%d" % i)

	_draw_options_button(Vector2(520.0, 636.0), _str("BACK", "返回"), "tower_overview")
	paint.pop()


func _decode_runs(raw_runs: Array) -> Array:
	var out: Array = []
	for item: Dictionary in raw_runs:
		out.append({"text": str(item.get("text", "")), "color": Color(str(item.get("color", "000000")))})
	return out


func _draw_options_button(center: Vector2, caption: String, action: String) -> void:
	var dims: Vector2 = paint.image_size("options_button_bg_0001")
	var at: Vector2 = center - dims * 0.5
	paint.button("options_button_bg_0001", at, caption, action, {}, true, "options", "button")


func _draw_creep_right() -> void:
	if selected_creep_index < 0 or selected_creep_index >= definition.creeps.size():
		_draw_locked_placeholder(false)
		return
	var row: Dictionary = definition.creeps[selected_creep_index]
	if not progress.is_enemy_seen(str(row.template_name)):
		_draw_locked_placeholder(false)
		return
	var variant := _active_creep_variant(row)
	paint.push(RIGHT_ORIGIN)
	_draw_section_title(str(row.title), 300.0, 36.0, 280.0, 22.0, DETAIL_TITLE_INK, 60.0, 0.7, 1.0, "creep_detail_title")
	paint.image(str(row.portrait), Vector2(300.0, 175.0), Vector2(0.5, 0.5), Color.WHITE, Vector2(0.7, 0.708))
	paint.image("encyclopedia_frame", Vector2(300.0, 175.0), Vector2(0.5, 0.5))
	paint.label(str(row.description), Rect2(135.0, 280.0, 330.0, 66.0), 16.0, Color.BLACK, "center", "top", 3, 0, "creep_detail_desc")
	paint.image("encyclopedia_rightPages_0002", Vector2(305.0, 360.0), Vector2(0.5, 0.0))

	var values := [
		str(variant.get("hp", "-")),
		str(variant.get("dmg", "-")),
		str(variant.get("armor", "0")),
		str(variant.get("magic_armor", "0")),
		str(variant.get("speed", "0")),
		str(variant.get("lives", "-")),
	]
	var mx := 205.0
	var my := 380.0
	for i in values.size():
		paint.label(values[i], Rect2(mx + 20.0, my - 10.0, 96.0, 28.0), 15.0, Color.BLACK, "left", "middle", 1, 0, "creep_stat_%d" % i)
		mx += 130.0
		if mx > 400.0:
			mx = 200.0
			my += 30.0

	var special := str(row.get("special", ""))
	if not special.is_empty():
		paint.image("encyclopedia_rightPages_0004", Vector2(300.0, 390.0), Vector2(0.5, 0.0), Color.WHITE, Vector2(0.75, 0.75))
		paint.label(special, Rect2(100.0, 502.0, 400.0, 28.0), 15.0, DETAIL_TITLE_INK, "center", "middle", 1, 0, "creep_special_text")
	paint.pop()


func _draw_loading() -> void:
	var is_error: bool = not loader.loading
	var card_size := Vector2(488.0, 234.0) if is_error else Vector2(448.0, 168.0)
	var card_pos := (view_size - card_size) * 0.5
	var card_rect := Rect2(card_pos, card_size)
	var radius := 12.0
	paint._apply()
	_draw_round_box(Rect2(card_pos + Vector2(0.0, 8.0), card_size), radius + 2.0, Color(0.0, 0.0, 0.0, 0.36))
	_draw_round_box(card_rect.grow(2.0), radius + 2.0, Color("110d0a", 0.96))
	_draw_round_box(card_rect, radius, Color("201a15", 0.96))
	_draw_round_stroke(card_rect.grow(-1.0), radius - 1.0, Color("9a7d4a", 0.72), 1.6)
	_draw_round_stroke(card_rect.grow(-5.0), radius - 4.0, Color("473826", 0.55), 1.0)
	var close_at := Vector2(card_rect.end.x - 46.0, card_rect.position.y + 14.0)
	var close_over := hovered == "close" + str({})
	paint.image("levelSelect_closeBtn_0002" if close_over else "levelSelect_closeBtn_0001", close_at)
	paint.hit(Rect2(close_at - Vector2(4.0, 4.0), Vector2(42.0, 40.0)), "close")
	if not is_error:
		var ratio := clampf(maxf(display_fraction, load_fraction if load_fraction >= 1.0 else display_fraction), 0.0, 1.0)
		var pct := int(round(clampf(load_fraction, 0.0, 1.0) * 100.0))
		paint.label("百科全书", Rect2(card_pos.x + 36.0, card_pos.y + 24.0, card_size.x - 72.0, 34.0), 25.0, Color("f4dfa2"), "center", "middle", 1, 1, "enc_loading_title", "h")
		paint._apply()
		var rule_y := card_pos.y + 66.0
		var rule_x := card_pos.x + (card_size.x - 160.0) * 0.5
		draw_line(Vector2(rule_x, rule_y), Vector2(rule_x + 160.0, rule_y), Color("8d7142", 0.42), 1.2, true)
		var bar_rect := Rect2(card_pos.x + 42.0, card_pos.y + 92.0, card_size.x - 84.0, 12.0)
		var bar_r := bar_rect.size.y * 0.5
		_draw_round_box(bar_rect.grow(1.5), bar_r + 1.5, Color("100c09"))
		_draw_round_box(bar_rect, bar_r, Color("1a1410"))
		_draw_round_stroke(bar_rect, bar_r, Color("6b5435", 0.78), 1.1)
		var fill_w := bar_rect.size.x * ratio
		if fill_w > 1.0:
			var fill_rect := Rect2(bar_rect.position + Vector2(1.0, 1.0), Vector2(minf(bar_rect.size.x - 2.0, maxf(bar_rect.size.y - 2.0, fill_w - 2.0)), bar_rect.size.y - 2.0))
			_draw_round_box(fill_rect, fill_rect.size.y * 0.5, Color("d49b3b"))
		paint.label("正在加载图鉴资源…", Rect2(bar_rect.position.x, bar_rect.end.y + 14.0, bar_rect.size.x - 76.0, 24.0), 15.0, Color("b9a88a"), "left", "middle", 1, 0, "enc_loading_status")
		paint.label("%d%%" % pct, Rect2(bar_rect.end.x - 72.0, bar_rect.end.y + 14.0, 72.0, 24.0), 16.0, Color("ecd084"), "right", "middle", 1, 0, "enc_loading_percent", "numbers_bold")
	else:
		paint.label("图鉴加载失败", Rect2(card_pos.x + 48.0, card_pos.y + 24.0, card_size.x - 96.0, 34.0), 24.0, Color("f0b796"), "center", "middle", 1, 1, "enc_loading_error_title", "h")
		var reason := str(loader.error_message) if not str(loader.error_message).is_empty() else "资源读取中断，请重试"
		paint.label(reason, Rect2(card_pos.x + 36.0, card_pos.y + 70.0, card_size.x - 72.0, 68.0), 16.0, Color("cbbba0"), "center", "middle", 3, 0, "enc_loading_error_msg")
		var btn_w := 124.0
		var btn_h := 42.0
		var gap := 22.0
		var start_x := card_pos.x + (card_size.x - (btn_w * 2.0 + gap)) * 0.5
		var btn_y := card_pos.y + card_size.y - 66.0
		_draw_loading_btn(Rect2(start_x, btn_y, btn_w, btn_h), "重试", "retry", true)
		_draw_loading_btn(Rect2(start_x + btn_w + gap, btn_y, btn_w, btn_h), "返回", "close", false)


func _draw_loading_btn(rect: Rect2, caption: String, action: String, primary: bool) -> void:
	var over := hovered == action + str({})
	paint._apply()
	var bg := (Color("5a4122") if over else Color("433019")) if primary else (Color("352d25") if over else Color("28211b"))
	var border := (Color("f0ce78") if over else Color("b48f4e")) if primary else (Color("99866a") if over else Color("685947"))
	var ink := Color("fff2c6") if over else (Color("f4dfa2") if primary else Color("d7c7aa"))
	_draw_round_box(rect, 8.0, bg)
	_draw_round_stroke(rect, 8.0, border, 1.5)
	paint.label(caption, rect, 18.0, ink, "center", "middle", 1, 1, "enc_loading_" + action, "button")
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
		var c: Vector2 = corner[0]
		var a0: float = corner[1]
		var a1: float = corner[2]
		for s in range(corner_steps + 1):
			var a := lerpf(a0, a1, float(s) / float(corner_steps))
			var pt := c + Vector2(cos(a), sin(a)) * r
			if pts.is_empty() or pt.distance_squared_to(pts[pts.size() - 1]) > 0.01:
				pts.append(pt)
	while pts.size() > 1 and pts[pts.size() - 1].distance_squared_to(pts[0]) <= 0.01:
		pts.resize(pts.size() - 1)
	return pts


func _draw_round_box(rect: Rect2, radius: float, color: Color) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5:
		return
	var pts := _round_rect_points(rect, radius)
	if pts.size() >= 3:
		draw_colored_polygon(pts, color)


func _draw_round_stroke(rect: Rect2, radius: float, color: Color, width: float) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5:
		return
	var pts := _round_rect_points(rect, radius)
	if pts.size() < 3:
		return
	pts.append(pts[0])
	draw_polyline(pts, color, width, true)


func _action(action: String, args: Dictionary = {}) -> void:
	hits.clear()
	hovered = ""
	match action:
		"close":
			play_sound("GUIButtonCommon")
			map.close_overlay()
			return
		"retry":
			play_sound("GUIButtonCommon")
			_load()
			return
		"tab":
			var target_tab := str(args.get("tab", "towers"))
			if target_tab in ["towers", "creeps"] and target_tab != active_tab:
				active_tab = target_tab
				if active_tab == "towers":
					tower_page = 1
					_select_first_unlocked_on_page("towers", tower_page)
				else:
					creep_page = 1
					_select_first_unlocked_on_page("creeps", creep_page)
				play_sound("GUIButtonCommon")
		"page":
			var tab := str(args.get("tab", active_tab))
			var target_page := clampi(int(args.get("page", 1)), 1, maxi(1, total_pages_for(tab)))
			if tab == "towers":
				tower_page = target_page
				_select_first_unlocked_on_page("towers", tower_page)
			else:
				creep_page = target_page
				_select_first_unlocked_on_page("creeps", creep_page)
			play_sound("GUIButtonCommon")
		"select_tower":
			var idx := int(args.get("index", -1))
			if idx >= 0 and idx < definition.towers.size() and progress.is_tower_unlocked(str(definition.towers[idx].name)):
				selected_tower_index = idx
				selected_skill_index = 0
				play_sound("GUINotificationPaperOver")
		"select_creep":
			var idx := int(args.get("index", -1))
			if idx >= 0 and idx < definition.creeps.size() and progress.is_enemy_seen(str(definition.creeps[idx].template_name)):
				selected_creep_index = idx
				play_sound("GUINotificationPaperOver")
		"tower_skills":
			detail_tower_level = 2
			selected_skill_index = 0
			play_sound("GUIButtonCommon")
		"tower_overview":
			detail_tower_level = 1
			play_sound("GUIButtonCommon")
		"select_skill":
			selected_skill_index = int(args.get("index", 0))
			play_sound("GUIButtonCommon")
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var p: Vector2 = event.position / maxf(0.001, zoom)
		var next_hover := ""
		for hit: Dictionary in hits:
			if hit.rect.has_point(p):
				next_hover = hit.action + str(hit.args)
		if next_hover != hovered:
			hovered = next_hover
			mouse_default_cursor_shape = CURSOR_POINTING_HAND if hovered != "" else CURSOR_ARROW
			queue_redraw()
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			map.close_overlay()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			var p: Vector2 = event.position / maxf(0.001, zoom)
			for i in range(hits.size() - 1, -1, -1):
				var hit: Dictionary = hits[i]
				if hit.rect.has_point(p):
					if hit.enabled:
						_action(hit.action, hit.args)
					break
		elif loader.loaded and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var tp := total_pages_for(active_tab)
			if tp > 1:
				var cur := tower_page if active_tab == "towers" else creep_page
				var delta := -1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1
				var nxt := clampi(cur + delta, 1, tp)
				if nxt != cur:
					_action("page", {"tab": active_tab, "page": nxt})
		accept_event()
		queue_redraw()


func play_sound(id: String) -> void:
	if id.is_empty() or DisplayServer.get_name() == "headless":
		return
	var sound: Dictionary = catalog.get_sound(id) if catalog != null else {}
	if sound.is_empty():
		map._sound(id)
		return
	var path: String = sound.paths[randi_range(0, sound.paths.size() - 1)]
	if not streams.has(path):
		streams[path] = load(path)
	sfx_player.stop()
	sfx_player.stream = streams[path]
	sfx_player.volume_db = linear_to_db(float(sound.get("gain", 1.0)))
	sfx_player.play()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not visible and sfx_player != null:
		sfx_player.stop()


func _exit_tree() -> void:
	if sfx_player != null:
		sfx_player.stop()
		sfx_player.stream = null
	frames.clear()
	streams.clear()
	catalog = null
	definition = {}
