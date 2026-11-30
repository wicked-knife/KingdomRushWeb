extends RefCounted
## Source UI coordinates are 768-reference units. Image pixels pass through the
## atlas ref_scale and group scale exactly once. Text and hit regions inherit
## the same parent transform; fixed artwork is never stretched to fit content.
var image_scale := 768.0 / 1080.0
var canvas: Control
var fonts: RefCounted
var transform := Transform2D.IDENTITY
var opacity := 1.0
var stack: Array = []
var measurements := {}
var audit: Array = []

func _init(owner_canvas: Control, font_service: RefCounted, reference_height: float = 768.0) -> void:
	canvas = owner_canvas; fonts = font_service; image_scale = reference_height / 1080.0

func begin() -> void:
	transform = Transform2D.IDENTITY; opacity = 1; stack.clear(); audit.clear()

func push(at: Vector2, factor: float = 1.0, alpha: float = 1.0, rotation: float = 0.0) -> void:
	stack.append([transform, opacity])
	transform = transform * Transform2D(rotation, Vector2.ONE * factor, 0, at)
	opacity *= alpha

func pop() -> void:
	var previous: Array = stack.pop_back()
	transform = previous[0]; opacity = previous[1]
	_apply()

func _apply() -> void:
	canvas.draw_set_transform_matrix(Transform2D(0, Vector2.ONE * canvas.zoom, 0, Vector2.ZERO) * transform)

func image_size(id: String) -> Vector2:
	var frame: Dictionary = canvas._frame(id)
	return frame.original_size * float(frame.ref_scale) * image_scale

func image(id: String, at: Vector2 = Vector2.ZERO, anchor: Vector2 = Vector2.ZERO, tint: Color = Color.WHITE, stretch: Vector2 = Vector2.ONE) -> void:
	var frame: Dictionary = canvas._frame(id)
	if frame.is_empty(): return
	_apply()
	var factor: float = frame.ref_scale * image_scale
	var pos: Vector2 = -image_size(id) * anchor + frame.trim * factor
	tint.a *= opacity
	# Negative draw_texture_rect sizes flip texture sampling without preserving
	# the source anchor. Put scale/flip in the local transform instead.
	canvas.draw_set_transform_matrix(Transform2D(0, Vector2.ONE * canvas.zoom, 0, Vector2.ZERO) * transform * Transform2D(0, stretch, 0, at))
	canvas.draw_texture_rect(frame.texture, Rect2(pos, frame.logical_size * factor), false, tint)
	_apply()

func region(rect: Rect2) -> Rect2:
	return transform * rect

func image_clip(id: String, at: Vector2, clip: Rect2) -> void:
	var frame: Dictionary = canvas._frame(id)
	if frame.is_empty(): return
	var factor: float = frame.ref_scale * image_scale
	var dest := Rect2(at + frame.trim * factor, frame.logical_size * factor)
	var visible := dest.intersection(clip)
	if not visible.has_area(): return
	var texture: AtlasTexture = frame.texture
	var uv := Rect2(texture.region.position + (visible.position - dest.position) / dest.size * texture.region.size, visible.size / dest.size * texture.region.size)
	_apply()
	canvas.draw_texture_rect_region(texture.atlas, visible, uv, Color(1,1,1,opacity))

func ellipse_label(value: String, center: Vector2, ellipse: Vector2, font_size: float, color: Color, role: String, max_angle: float) -> void:
	var face: Font = fonts.font_for(role)
	var actual: int = fonts.size_for(role,font_size)
	var advances: Array[float] = []
	var width := 0.0
	for character: String in value:
		var advance := face.get_string_size(character,HORIZONTAL_ALIGNMENT_LEFT,-1,actual).x
		advances.append(advance)
		width += advance
	var cursor := (ellipse.x - width) / 2
	for i in range(value.length()):
		var character := value.substr(i, 1)
		var advance := advances[i]
		var x := cursor + advance / 2
		var phase := (x - (ellipse.x - width) / 2) / maxf(width,1)
		# Dove GGEllipseText sets l.r = -(phase - 0.5) * max_angle and KView:draw rotates by -r.
		push(center + Vector2(x - ellipse.x / 2, sin(x / ellipse.x * PI) * ellipse.y), 1, 1, (phase - 0.5) * max_angle)
		_apply()
		var ink := Color(color); ink.a *= opacity
		canvas.draw_string(face, Vector2(-advance / 2,face.get_ascent(actual) - face.get_height(actual) * 2 / 3), character,HORIZONTAL_ALIGNMENT_LEFT,-1,actual,ink)
		pop()
		cursor += advance

func image_sector(id: String, at: Vector2, fraction: float) -> void:
	# Clip the source timer texture to its filling sector, respecting atlas trim.
	if fraction <= 0: return
	if fraction >= 1: image(id, at, Vector2(0.5, 0.5)); return
	var frame: Dictionary = canvas._frame(id)
	if frame.is_empty(): return
	var center: Vector2 = frame.original_size / 2
	var arc := PackedVector2Array([center])
	var steps := maxi(2, ceili(64 * fraction))
	for i in range(steps + 1):
		var angle := -PI / 2 + TAU * fraction * i / steps
		arc.append(center + Vector2(cos(angle), sin(angle)) * frame.original_size.x / 2)
	var trim: Vector2 = frame.trim
	var end: Vector2 = trim + frame.logical_size
	var crop := PackedVector2Array([trim, Vector2(end.x, trim.y), end, Vector2(trim.x, end.y)])
	var texture: AtlasTexture = frame.texture
	for polygon: PackedVector2Array in Geometry2D.intersect_polygons(arc, crop):
		var vertices := PackedVector2Array()
		var uvs := PackedVector2Array()
		for point: Vector2 in polygon:
			vertices.append(at + (point - center) * float(frame.ref_scale) * image_scale)
			uvs.append((texture.region.position + (point - trim) / frame.logical_size * texture.region.size) / texture.atlas.get_size())
		_apply()
		canvas.draw_polygon(vertices, PackedColorArray([Color(1, 1, 1, opacity)]), uvs, texture.atlas)

func hit(rect: Rect2, action: String, args: Dictionary = {}, enabled: bool = true) -> void:
	canvas.hits.append({"rect": region(rect), "action": action, "args": args, "enabled": enabled})

func label(value: String, rect: Rect2, font_size: float = 18, color: Color = Color("302923"), align: String = "center", vertical: String = "middle", max_lines: int = 0, outline: int = 0, id: String = "", role: String = "body", shadow: Vector2 = Vector2.ZERO, shadow_color: Color = Color("25241e")) -> void:
	var face: Font = fonts.font_for(role)
	var offset: float = fonts.offset_for(role, font_size, vertical)
	var key := str([value, rect.size, font_size, max_lines, align, vertical, role, face.get_instance_id(), offset])
	if not measurements.has(key):
		var paragraph: TextParagraph
		var actual: int = fonts.size_for(role, font_size)
		while true:
			paragraph = TextParagraph.new()
			paragraph.width = rect.size.x
			paragraph.alignment = HORIZONTAL_ALIGNMENT_CENTER if align == "center" else (HORIZONTAL_ALIGNMENT_RIGHT if align == "right" else HORIZONTAL_ALIGNMENT_LEFT)
			paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			paragraph.add_string(value, face, actual, "zh_CN")
			if (paragraph.get_size().y + 2 * absf(offset) <= rect.size.y + 0.1 and (max_lines == 0 or paragraph.get_line_count() <= max_lines)) or actual <= 6: break
			actual -= 1
		measurements[key] = {"paragraph": paragraph, "font_size": actual}
	var measured: Dictionary = measurements[key]
	var p: TextParagraph = measured.paragraph
	var maximum_width := 0.0
	for line in range(p.get_line_count()): maximum_width = maxf(maximum_width, p.get_line_size(line).x)
	var point := rect.position
	if vertical == "middle": point.y += (rect.size.y - p.get_size().y) / 2
	elif vertical == "middle-caps": point.y += (rect.size.y - p.get_size().y + face.get_descent(measured.font_size)) / 2
	elif vertical == "bottom": point.y += rect.size.y - p.get_size().y
	point.y += offset
	_apply()
	color.a *= opacity
	if shadow != Vector2.ZERO:
		shadow_color.a *= opacity
		p.draw(canvas.get_canvas_item(), point + shadow, shadow_color)
	if outline > 0: p.draw_outline(canvas.get_canvas_item(), point, outline, Color(0.08, 0.07, 0.04, opacity))
	p.draw(canvas.get_canvas_item(), point, color)
	# Store measured geometry, including the glyph area, for native gallery checks.
	audit.append({"id": id if id != "" else value, "text": value, "font_size": measured.font_size, "font_role": role, "font_family": face.get_font_name(),
		"box": region(rect), "extent": Vector2(maximum_width, p.get_size().y), "fits": p.get_size().y + 2 * absf(offset) <= rect.size.y + 0.1 and maximum_width <= rect.size.x + 0.1 and (max_lines == 0 or p.get_line_count() <= max_lines),
		"lines": p.get_line_count()})

func text_size(value: String, width: float, font_size: float, role: String="body") -> Vector2:
	var paragraph:=TextParagraph.new();paragraph.width=width
	paragraph.break_flags=TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.add_string(value,fonts.font_for(role),fonts.size_for(role,font_size),"zh_CN")
	return paragraph.get_size()

func rich_label(runs: Array, rect: Rect2, font_size: float = 13, id: String = "power_description") -> void:
	var value := ""
	for run: Dictionary in runs: value += str(run.text)
	var face: Font = fonts.font_for("body")
	var key := str(["rich", value, rect.size, font_size])
	if not measurements.has(key):
		var actual: int = fonts.size_for("body", font_size)
		var paragraph: TextParagraph
		while true:
			paragraph = TextParagraph.new(); paragraph.width = rect.size.x
			paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			paragraph.add_string(value, face, actual, "zh_CN")
			var widest:=0.0
			# Colored spans are drawn as separate shaped runs. Include their actual
			# advance widths when fitting; punctuation kerning can differ at a span edge.
			for i in paragraph.get_line_count():
				var bounds:=paragraph.get_line_range(i);var cursor:=0;var advance:=0.0
				for run: Dictionary in runs:
					var end:=cursor+str(run.text).length();var start:=maxi(cursor,bounds.x);var stop:=mini(end,bounds.y)
					if stop>start:advance+=face.get_string_size(value.substr(start,stop-start).replace("\n",""),HORIZONTAL_ALIGNMENT_LEFT,-1,actual).x
					cursor=end
				widest=maxf(widest,advance)
			if paragraph.get_size().y <= rect.size.y and widest<=rect.size.x+0.1 or actual <= 6: break
			actual -= 1
		measurements[key] = {"paragraph":paragraph,"font_size":actual}
	var measured: Dictionary = measurements[key]
	var paragraph: TextParagraph = measured.paragraph
	var top := 0.0
	var width := 0.0
	_apply()
	for i in paragraph.get_line_count():
		var bounds := paragraph.get_line_range(i)
		var cursor := 0; var x := 0.0
		for run: Dictionary in runs:
			var end := cursor + str(run.text).length()
			var start := maxi(cursor, bounds.x); var stop := mini(end, bounds.y)
			if stop > start:
				var line := TextLine.new()
				line.add_string(value.substr(start, stop-start).replace("\n", ""), face, measured.font_size, "zh_CN")
				var ink: Color = run.color; ink.a *= opacity
				line.draw(canvas.get_canvas_item(), rect.position + Vector2(x,top), ink)
				x += line.get_size().x
			cursor=end
		width=maxf(width,x); top+=paragraph.get_line_size(i).y
	audit.append({"id":id,"text":value,"font_size":measured.font_size,"font_role":"body","font_family":face.get_font_name(),"box":region(rect),"extent":Vector2(width,top),"fits":width<=rect.size.x+0.1 and top<=rect.size.y+0.1,"lines":paragraph.get_line_count(),"runs":runs})

func source_label(definition: Dictionary, strings: Dictionary) -> void:
	var colors := {"black": Color.BLACK, "white": Color.WHITE, "gray": Color("302923"), "red": Color("d83712"), "dark_red": Color("b73f0d"), "blue": Color("007cb2")}
	var pos := Vector2(definition.pos.x, definition.pos.y)
	var anchor: Dictionary = definition.get("anchor", {})
	pos -= Vector2(anchor.get("x", 0), anchor.get("y", 0))
	# Dove KView applies G.rotate(-r), while Transform2D takes a native angle.
	push(pos, 1, 1, -float(definition.get("r", 0)))
	label(strings.get(definition.text, definition.text), Rect2(Vector2.ZERO, Vector2(definition.size.x, definition.size.y)),
		int(definition.get("font_size", 18)), colors.get(definition.get("color", ""), Color("11140c")),
		definition.get("text_align", "left"), definition.get("vertical_align", "top"), int(definition.get("fit_lines", 0)), 0, definition.text, definition.get("font_name", "body"))
	pop()

func display_label(value: String, rect: Rect2, font_size: float, color: Color, role: String, id: String, outline: int = 0, outline_color: Color = Color("272519")) -> void:
	# Source buttons and tabs use short line boxes, not paragraph-height fitting.
	# Measure the actual shaped glyphs (including explicit fallback faces) so the
	# visible caption stays centered and full-sized inside its painted content area.
	var face: Font = fonts.font_for(role)
	var key := str(["display", value, rect.size, font_size, role, face.get_instance_id(), outline])
	if not measurements.has(key):
		var actual: int = fonts.size_for(role, font_size)
		while true:
			var line := TextLine.new()
			line.add_string(value, face, actual, "zh_CN")
			var ink: Rect2 = fonts.ink_bounds(line.get_rid())
			var extent := ink.size + Vector2.ONE * outline * 2
			if (extent.x <= rect.size.x and extent.y <= rect.size.y) or actual <= 6:
				measurements[key] = {"line": line, "ink": ink, "font_size": actual, "extent": extent}
				break
			actual -= 1
	var measured: Dictionary = measurements[key]
	var point: Vector2 = rect.position + (rect.size - measured.ink.size) / 2 - measured.ink.position
	_apply()
	color.a *= opacity; outline_color.a *= opacity
	# Bitmap outline sizes address the oversampled font cache. Convert the
	# design-unit thickness too, otherwise a 3 px stroke becomes a broken 1 px edge.
	if outline > 0:
		var raster_outline := roundi(outline * maxf(1, face.oversampling))
		measured.line.draw_outline(canvas.get_canvas_item(), point, raster_outline, outline_color)
	measured.line.draw(canvas.get_canvas_item(), point, color)
	audit.append({"id": id, "text": value, "font_size": measured.font_size, "font_role": role, "font_family": face.get_font_name(),
		"box": region(rect), "extent": measured.extent, "fits": measured.extent.x <= rect.size.x + 0.1 and measured.extent.y <= rect.size.y + 0.1, "lines": 1})

func button(id: String, at: Vector2, caption: String, action: String, args: Dictionary = {}, enabled: bool = true, style: String = "options", role: String = "button") -> Rect2:
	var dimensions := image_size(id)
	var rect := Rect2(at, dimensions)
	var over: bool = canvas.hovered == action + str(args)
	var image_id := id.replace("_0001", "_0002") if over and enabled else id
	image(image_id, at, Vector2.ZERO, Color.WHITE if enabled else Color(0.5, 0.5, 0.5))
	var content := rect.grow_individual(-12, -6, -12, -8)
	var fs := 19
	if style == "notice": content = Rect2(at + Vector2(20, 14), Vector2(dimensions.x - 40, 34)); fs = 20
	if style == "gotcha": content = Rect2(at + Vector2(20, 0), Vector2(dimensions.x - 40, 26)); fs = 20
	if style == "wave": display_label(caption, content, fs, Color("fffec8"), role, "button:" + action, 1)
	else: label(caption, content, fs, Color("fffec8"), "center", "middle", 1, 1, "button:" + action, role)
	hit(rect, action, args, enabled)
	return rect
