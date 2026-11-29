extends Control

signal campaign_requested(slot_id: int)

const Art = preload("res://scripts/ui/menu_art.gd")
const INK := Color("f3e5ae")
var fonts: RefCounted
var slots: RefCounted
var slot_panel: Control
var slot_tween: Tween
var slots_open := false
var pending_delete := 0
var boot: Node
var settings: Node
var audio: Node
var overlay: ColorRect
var status: Label
var start_button: TextureButton
var options_button: TextureButton
var credits_button: TextureButton
var quit_button: TextureButton
var music_slider: Control
var sfx_slider: Control
var modal_kind := ""
var _previous_focus: Control
var _logo: TextureRect
var _logo_time := 0.0
var _logo_frames: Array[AtlasTexture] = []
var _design: Control
var _modal_design: Control


func initialize(loader: Node, preferences: Node, sound: Node, saves: RefCounted) -> void:
	boot = loader; fonts = boot.fonts; slots = saves
	settings = preferences
	audio = sound
	var theme := Theme.new()
	theme.default_font = fonts.font_for("body")
	theme.default_font_size = 30
	self.theme = theme
	var background := TextureRect.new()
	background.name = "MenuBackground"
	background.texture = boot.resources[boot.manifest.background]
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	_logo = Art.image(boot.catalog, "homeMenu_logo_0001", Vector2(130, 0))
	add_child(_logo)
	for index in range(1, 18):
		_logo_frames.append(Art.texture(boot.catalog, "homeMenu_logo_%04d" % index))
	var banner := Art.image(boot.catalog, "homeMenu_buttonsBg", Vector2(100, 632))
	add_child(banner)
	start_button = _menu_button("StartButton", "homeMenu_btnStart_zh-Hans", Vector2(279, 739), toggle_slots)
	options_button = _menu_button("OptionsButton", "homeMenu_btnOptions_zh-Hans", Vector2(310, 894), show_options)
	credits_button = _menu_button("CreditsButton", "homeMenu_btnCredits_zh-Hans", Vector2(330, 994), func(): _show_message(_text("CREDITS"), "制作人员页面暂未开放。"))
	if not OS.has_feature("web"):
		quit_button = _menu_button("QuitButton", "homeMenu_quit", Vector2(1450, 880), show_quit)
		quit_button.pivot_offset = Vector2(100, 170)
		quit_button.rotation = -0.1
		quit_button.add_child(_label(_text("QUIT"), Vector2(58, 76), Vector2(110, 50), 38))
	status = _label("", Vector2(800, 1012), Vector2(1050, 50), 24)
	status.add_theme_font_override("font", fonts.font_for("body"))
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	settings.notice_changed.connect(_update_status.unbind(1))
	_update_status()
	# A blocking overlay keeps pointer and keyboard events inside the active modal.
	overlay = ColorRect.new()
	overlay.name = "ModalOverlay"
	overlay.color = Color(0.02, 0.04, 0.03, 0.65)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.hide()
	_modal_design = Control.new()
	_modal_design.name = "ModalDesign"
	_modal_design.size = Vector2(1920, 1080)
	_modal_design.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(_modal_design)
	_design = Control.new()
	_design.name = "MenuDesign"
	_design.size = Vector2(1920, 1080)
	_design.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_design)
	for child in get_children():
		if child != background and child != _design:
			remove_child(child)
			_design.add_child(child)
	add_child(overlay)
	resized.connect(_layout_design)
	_layout_design()
	_build_slots()
	slots.changed.connect(_refresh_slots)
	slots.notice_changed.connect(_update_status.unbind(1))
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.35)
	start_button.grab_focus()
	if OS.is_debug_build():
		print("MENU_READY music=", settings.music_volume, " sfx=", settings.sfx_volume, " web=", OS.has_feature("web"))


func _layout_design() -> void:
	if _design == null: return
	var factor := minf(size.x / 1920.0, size.y / 1080.0)
	_design.scale = Vector2.ONE * factor
	_design.position = (size - Vector2(1920, 1080) * factor) / 2
	if _modal_design != null:
		_modal_design.scale = _design.scale
		_modal_design.position = _design.position


func _process(delta: float) -> void:
	if _logo == null:
		return
	_logo_time += delta
	var index := mini(int(_logo_time * 30.0), _logo_frames.size() - 1)
	_logo.texture = _logo_frames[index]
	if index == _logo_frames.size() - 1:
		set_process(false)


func _input(event: InputEvent) -> void:
	if status != null and (event is InputEventMouseButton or event is InputEventKey or event is InputEventScreenTouch or event is InputEventJoypadButton) and event.is_pressed():
		audio.unlock()
		_update_status()
	if event.is_action_pressed("ui_cancel"):
		if overlay != null and overlay.visible: close_modal()
		elif slots_open: toggle_slots()
		else: return
		get_viewport().set_input_as_handled()


func _menu_button(id: String, prefix: String, at: Vector2, action: Callable) -> TextureButton:
	var control := Art.button(boot.catalog, prefix, at)
	control.name = id
	control.pressed.connect(func():
		audio.play_click()
		action.call()
	)
	add_child(control)
	return control


func _label(value: String, at: Vector2, dimensions: Vector2, font_size: int = 30, role: String = "h") -> Label:
	var label := Label.new()
	label.text = value
	label.position = at
	label.size = dimensions
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", fonts.font_for(role))
	var actual: int = fonts.size_for(role, font_size)
	var face: Font = fonts.font_for(role)
	while actual > 6 and (face.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, actual).x > dimensions.x or face.get_height(actual) > dimensions.y): actual -= 1
	label.add_theme_font_size_override("font_size", actual)
	label.add_theme_color_override("font_color", INK)
	label.add_theme_color_override("font_outline_color", Color("272519"))
	label.add_theme_constant_override("outline_size", 3)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _begin_modal(kind: String, background: String, dimensions: Vector2) -> Control:
	_previous_focus = get_viewport().gui_get_focus_owner()
	for child in _modal_design.get_children():
		_modal_design.remove_child(child)
		child.queue_free()
	modal_kind = kind
	for button: TextureButton in [start_button, options_button, credits_button, quit_button]:
		if button != null:
			button.focus_mode = Control.FOCUS_NONE
	var panel := Art.image(boot.catalog, background, (Vector2(1920, 1080) - dimensions) / 2)
	panel.name = "Dialog"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_design.add_child(panel)
	if slot_panel != null: _set_slots_focus(false)
	overlay.show()
	return panel


func close_modal() -> void:
	if modal_kind == "options":
		settings.save()
	overlay.hide()
	if slot_panel != null: _set_slots_focus(true)
	modal_kind = ""
	for button: TextureButton in [start_button, options_button, credits_button, quit_button]:
		if button != null:
			button.focus_mode = Control.FOCUS_ALL
	if is_instance_valid(_previous_focus) and _previous_focus.is_inside_tree() and _previous_focus.is_visible_in_tree():
		_previous_focus.grab_focus()
	else: start_button.grab_focus()


func _dialog_button(parent: Control, value: String, at: Vector2, action: Callable) -> TextureButton:
	var button := Art.button(boot.catalog, "options_button_bg", at, "view_options", 2)
	button.add_child(_label(value, Vector2.ZERO, Vector2(194, 76), 28))
	button.pressed.connect(func():
		audio.play_click()
		action.call()
	)
	parent.add_child(button)
	return button


func _show_message(title: String, message: String) -> void:
	var panel := _begin_modal("message", "homeMenu_confirm_menu_0001", Vector2(720, 260))
	panel.add_child(_label(title, Vector2(60, 24), Vector2(600, 44), 36))
	panel.add_child(_label(message, Vector2(40, 82), Vector2(640, 50), 28, "body"))
	_dialog_button(panel, _text("Done"), Vector2(263, 154), close_modal).grab_focus()


class DoveVolumeSlider extends Control:
	signal value_changed(value: float)
	signal drag_ended(changed: bool)
	signal state_changed

	const PAD := Vector2(24.0, 14.0)
	const TRACK_SIZE := Vector2(422.0, 34.0)
	const FILL_OFFSET := Vector2(422.0 * 0.0266666667, 34.0 / 3.0)
	const FILL_WIDTH := 396.0
	const KNOB_SIZE := Vector2(60.0, 60.0)

	var track_tex: Texture2D
	var bar_frame: Dictionary = {}
	var knob_normal: Texture2D
	var knob_hover: Texture2D
	var knob_pressed: Texture2D
	var value := 1.0
	var hovered := false
	var dragging := false
	var _drag_changed := false

	func setup(catalog: RefCounted, style: String, initial_value: float) -> void:
		track_tex = Art.texture(catalog, "options_barBg", "view_options")
		bar_frame = catalog.get_frame("view_options", "options_bar")
		var base := 1 if style == "music" else 4
		knob_normal = Art.texture(catalog, "options_sounds_%04d" % base, "view_options")
		knob_hover = Art.texture(catalog, "options_sounds_%04d" % (base + 1), "view_options")
		knob_pressed = Art.texture(catalog, "options_sounds_%04d" % (base + 2), "view_options")
		value = clampf(initial_value, 0.0, 1.0)
		size = TRACK_SIZE + PAD * 2.0
		focus_mode = Control.FOCUS_ALL
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func is_active() -> bool:
		return dragging or hovered

	func set_volume_value(new_value: float, emit: bool = true) -> void:
		var clamped := snappedf(clampf(new_value, 0.0, 1.0), 0.01)
		if is_equal_approx(clamped, value):
			return
		value = clamped
		_drag_changed = true
		queue_redraw()
		if emit:
			value_changed.emit(value)

	func _update_from_x(local_x: float) -> void:
		set_volume_value((local_x - (PAD.x + FILL_OFFSET.x)) / FILL_WIDTH)

	func _draw() -> void:
		if track_tex != null:
			draw_texture_rect(track_tex, Rect2(PAD, TRACK_SIZE), false)
		if value > 0.001 and not bar_frame.is_empty():
			var factor := float(bar_frame.ref_scale)
			var bar_at: Vector2 = PAD + FILL_OFFSET + bar_frame.trim * factor
			var full_size: Vector2 = bar_frame.logical_size * factor
			var ratio := clampf(value, 0.0, 1.0)
			var dest := Rect2(bar_at, Vector2(full_size.x * ratio, full_size.y))
			var tex: AtlasTexture = bar_frame.texture
			var uv := Rect2(tex.region.position, Vector2(tex.region.size.x * ratio, tex.region.size.y))
			draw_texture_rect_region(tex.atlas, dest, uv, Color.WHITE)
		var active := is_active()
		var knob_tex := knob_pressed if dragging else (knob_hover if active else knob_normal)
		if knob_tex != null:
			var center := PAD + Vector2(FILL_OFFSET.x + FILL_WIDTH * value, TRACK_SIZE.y * 0.5)
			var tint := Color(0.75, 0.75, 0.75, 1.0) if (value <= 0.001 and not active) else Color.WHITE
			draw_texture_rect(knob_tex, Rect2(center - KNOB_SIZE * 0.5, KNOB_SIZE), false, tint)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_LEFT:
				if event.pressed:
					grab_focus()
					dragging = true
					_drag_changed = false
					_update_from_x(event.position.x)
					state_changed.emit()
					queue_redraw()
				elif dragging:
					dragging = false
					state_changed.emit()
					queue_redraw()
					drag_ended.emit(_drag_changed)
				accept_event()
			elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
				var before := value
				set_volume_value(value + 0.05)
				if not is_equal_approx(before, value): drag_ended.emit(true)
				accept_event()
			elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				var before := value
				set_volume_value(value - 0.05)
				if not is_equal_approx(before, value): drag_ended.emit(true)
				accept_event()
		elif event is InputEventMouseMotion and dragging:
			_update_from_x(event.position.x)
			accept_event()
		elif event is InputEventKey and event.pressed:
			var before := value
			if event.keycode == KEY_LEFT: set_volume_value(value - 0.05)
			elif event.keycode == KEY_RIGHT: set_volume_value(value + 0.05)
			elif event.keycode == KEY_HOME: set_volume_value(0.0)
			elif event.keycode == KEY_END: set_volume_value(1.0)
			else: return
			if not is_equal_approx(before, value): drag_ended.emit(true)
			accept_event()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_ENTER:
			hovered = true; queue_redraw(); state_changed.emit()
		elif what == NOTIFICATION_MOUSE_EXIT:
			hovered = false; queue_redraw(); state_changed.emit()
		elif what in [NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT]:
			queue_redraw(); state_changed.emit()
		elif what == NOTIFICATION_APPLICATION_FOCUS_OUT and dragging:
			dragging = false; queue_redraw(); state_changed.emit()


func show_options() -> void:
	var panel := _begin_modal("options", "main_options_bg_notxt", Vector2(700, 370))
	var header := _label(_text("OPTIONS"), Vector2(229, 18), Vector2(242, 45), 34)
	header.add_theme_color_override("font_color", Color("fafafa"))
	panel.add_child(header)
	sfx_slider = _volume_slider(panel, "SFXSlider", _text("SFX"), "sfx", Vector2(139, 114), settings.sfx_volume)
	music_slider = _volume_slider(panel, "MusicSlider", _text("Music"), "music", Vector2(139, 200), settings.music_volume)
	sfx_slider.value_changed.connect(func(value: float): settings.set_volumes(settings.music_volume, value))
	sfx_slider.drag_ended.connect(func(_changed: bool): audio.play_click())
	music_slider.value_changed.connect(func(value: float): settings.set_volumes(value, settings.sfx_volume))
	_dialog_button(panel, _text("Done"), Vector2(253, 258), close_modal)
	sfx_slider.grab_focus()


func _volume_slider(parent: Control, id: String, caption: String, style: String, at: Vector2, volume: float) -> Control:
	parent.add_child(_label(caption, Vector2(250, at.y - 36), Vector2(200, 30), 26))
	var percentage := _label("%d%%" % roundi(volume * 100.0), Vector2(at.x + 336, at.y - 35), Vector2(86, 30), 20, "body_bold")
	percentage.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	percentage.add_theme_color_override("font_color", Color("cbb789"))
	percentage.add_theme_constant_override("outline_size", 2)
	parent.add_child(percentage)
	var slider := DoveVolumeSlider.new()
	slider.name = id
	slider.setup(boot.catalog, style, volume)
	slider.position = at - DoveVolumeSlider.PAD
	parent.add_child(slider)
	slider.value_changed.connect(func(value: float): percentage.text = "%d%%" % roundi(value * 100.0))
	slider.state_changed.connect(func(): percentage.add_theme_color_override("font_color", Color("f6e484") if slider.is_active() else Color("cbb789")))
	return slider


func show_quit() -> void:
	if OS.has_feature("web"):
		return
	var panel := _begin_modal("quit", "homeMenu_confirm_menu_0001", Vector2(720, 260))
	panel.add_child(_label("确定退出游戏？", Vector2(60, 45), Vector2(600, 60), 32))
	_dialog_button(panel, _text("Yes"), Vector2(153, 140), func():
		settings.save()
		get_tree().quit()
	)
	_dialog_button(panel, _text("No"), Vector2(373, 140), close_modal).grab_focus()


func _update_status() -> void:
	if slots != null and not slots.notice.is_empty():
		status.text = slots.notice
	elif not settings.notice.is_empty():
		status.text = settings.notice
	elif OS.has_feature("web") and not audio.unlocked:
		status.text = "点击任意按钮或按键开启声音"
	else:
		status.text = ""


func _text(key: String) -> String:
	return str(boot.locale.get(key, key))


func _build_slots() -> void:
	slot_panel = Art.image(boot.catalog, "homeMenu_submenues_0001", Vector2(380, 660))
	slot_panel.name = "SaveSlots"
	slot_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	slot_panel.hide()
	_design.add_child(slot_panel)
	_design.move_child(slot_panel, 1)
	_refresh_slots()


func _refresh_slots() -> void:
	if slot_panel == null: return
	for child in slot_panel.get_children(): slot_panel.remove_child(child); child.queue_free()
	var positions := [Vector2(72, 60), Vector2(88, 170), Vector2(110, 282)]
	for row: Dictionary in slots.summaries():
		var id := int(row.id)
		var base: int = 4 if row.state == "empty" else [1, 7, 10][id - 1]
		var button := TextureButton.new()
		button.name = "Slot%d" % id
		button.position = positions[id - 1]; button.size = Vector2(242, 120)
		button.ignore_texture_size = true; button.stretch_mode = TextureButton.STRETCH_SCALE
		button.texture_normal = Art.texture(boot.catalog, "homeMenu_btnSlot_zh-Hans_%04d" % base)
		button.texture_hover = Art.texture(boot.catalog, "homeMenu_btnSlot_zh-Hans_%04d" % (base + 1))
		button.texture_pressed = Art.texture(boot.catalog, "homeMenu_btnSlot_zh-Hans_%04d" % (base + 2))
		button.texture_focused = button.texture_hover
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.focus_mode = Control.FOCUS_NONE if overlay.visible else Control.FOCUS_ALL
		button.pressed.connect(_select_slot.bind(id))
		slot_panel.add_child(button)
		if row.state == "empty": continue
		var remove := Art.button(boot.catalog, "homeMenu_btnSlot_delete", Vector2(190, 12))
		remove.name = "DeleteSlot%d" % id
		remove.focus_mode = button.focus_mode
		remove.pressed.connect(_confirm_delete.bind(id)); button.add_child(remove)
		if row.state != "used":
			button.add_child(_label("版本较新" if row.state == "future" else "存档损坏", Vector2(35, 63), Vector2(150, 35), 18, "body_bold"))
			continue
		# KView draws G.rotate(-r); Godot's rotation uses the opposite sign.
		var stats := Control.new(); stats.position = Vector2(42, 70); stats.rotation = -0.06
		stats.mouse_filter = Control.MOUSE_FILTER_IGNORE; button.add_child(stats)
		# slot_view.lua uses plain black KLabels at 12 px, aligned to the top
		# of the rotated group; menu-title centering and outlines do not apply.
		for item in [["%d/%d" % [int(row.stars), int(row.max_stars)], 14, 2], [str(row.heroic), 108, 4], [str(row.iron), 154, 4]]:
			var label := _label(item[0], Vector2(item[1], item[2]), Vector2(64, 27), 12, "numbers_italic")
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			label.add_theme_color_override("font_color", Color.BLACK)
			label.add_theme_constant_override("outline_size", 0)
			stats.add_child(label)
		if row.notice != "": button.tooltip_text = row.notice


func toggle_slots() -> void:
	if overlay.visible: return
	if slot_tween != null: slot_tween.kill()
	slots_open = not slots_open
	if slots_open: _refresh_slots(); slot_panel.show()
	slot_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	slot_tween.tween_property(slot_panel, "position:x", 540.0 if slots_open else 380.0, 0.1)
	if not slots_open: slot_tween.tween_callback(slot_panel.hide)


func _select_slot(id: int) -> void:
	if overlay.visible or not slots_open: return
	audio.play_click()
	campaign_requested.emit(id)
	_update_status()


func _confirm_delete(id: int) -> void:
	if overlay.visible or not slots_open: return
	pending_delete = id; audio.play_click()
	var panel := _begin_modal("delete_slot", "homeMenu_confirm_menu_0001", Vector2(720, 260))
	panel.add_child(_label("确定删除存档 %d？" % id, Vector2(60, 44), Vector2(600, 60), 32))
	_dialog_button(panel, "删除", Vector2(153, 140), func():
		if slots.delete_slot(pending_delete): close_modal()
		else: close_modal(); _show_message("删除失败", slots.notice)
		_update_status()
	)
	_dialog_button(panel, "取消", Vector2(373, 140), close_modal).grab_focus()


func _set_slots_focus(enabled: bool) -> void:
	for button: BaseButton in slot_panel.find_children("*", "BaseButton", true, false):
		button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
