extends RefCounted

# Turns text into triangles straight from the font
# A TextMesh reads them back from the graphics card, and browsers with fingerprinting protection return random numbers there

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")

const FONT_SIZE = 32
# Meters for every pixel of the font
const PIXEL_SIZE = 0.017
# Lower values give rounder letters with more triangles, in pixels
const CURVE_STEP = 5.0

# Many signs share a name, and all tiles share these triangles
static var texts = { }
static var readables = { }
static var glyphs = { }
static var lock = Mutex.new()

# Returns the text around its center with x to the right and y up, and the width in meters
static func get_text(text: String) -> Dictionary:
	lock.lock()
	if !texts.has(text):
		texts[text] = _build(text)
	var result = texts[text]
	lock.unlock()
	return result

# Returns the part of a text that some font here can write. Browsers and servers only have the font of the engine
static func readable(text: String) -> String:
	lock.lock()
	if !readables.has(text):
		readables[text] = _find_readable(text)
	var result = readables[text]
	lock.unlock()
	return result

static func _find_readable(text: String) -> String:
	var server = TextServerManager.get_primary_interface()
	var line = _shape(server, text)
	var result = ""
	var is_whole = true
	for glyph in server.shaped_text_get_glyphs(line):
		if glyph.font_rid.is_valid() or text.substr(glyph.start, 1) == " ":
			result += text.substr(glyph.start, glyph.end-glyph.start) if glyph.count > 0 else ""
		else:
			is_whole = false
	server.free_rid(line)
	result = " ".join(result.split(" ", false))
	return text if is_whole or result == "" else result

static func _shape(server, text: String) -> RID:
	var line = server.create_shaped_text()
	server.shaped_text_add_string(line, text, ThemeDB.fallback_font.get_rids(), FONT_SIZE)
	server.shaped_text_shape(line)
	return line

static func _build(text: String) -> Dictionary:
	var server = TextServerManager.get_primary_interface()
	var line = _shape(server, _find_readable(text))
	var size = server.shaped_text_get_size(line)
	var pen = Vector2(-0.5*size.x, server.shaped_text_get_ascent(line)-0.5*size.y)
	var vertices = PackedVector3Array()
	var left = INF
	var right = -INF
	for glyph in server.shaped_text_get_glyphs(line):
		for i in range(glyph.repeat):
			if glyph.font_rid.is_valid():
				for corner in _get_glyph(server, glyph):
					var place = PIXEL_SIZE*(pen+glyph.offset+corner)
					vertices.append(Vector3(place.x, -place.y, 0.0))
					left = min(left, place.x)
					right = max(right, place.x)
			pen.x += glyph.advance
	server.free_rid(line)
	var normals = PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.BACK)
	return { vertices = vertices, normals = normals, width = max(right-left, 0.0) }

# Returns the corners of the triangles of a letter in pixels, with y down
static func _get_glyph(server, glyph) -> PackedVector2Array:
	var key = [ glyph.font_rid, glyph.index ]
	if glyphs.has(key):
		return glyphs[key]
	var outline = server.font_get_glyph_contours(glyph.font_rid, glyph.font_size, glyph.index)
	var rings = [ ]
	var first = 0
	for last in outline.get("contours", [ ]):
		var ring = _flatten(outline.points.slice(first, last+1))
		first = last+1
		if ring.size() > 2:
			rings.append(ring)
	# Holes run the other way around than the outline
	rings.sort_custom(func(a, b): return abs(Geometry.polygon_area(a)) > abs(Geometry.polygon_area(b)))
	var is_clockwise = !rings.is_empty() and Geometry2D.is_polygon_clockwise(rings[0])
	var holes = rings.filter(func(ring): return Geometry2D.is_polygon_clockwise(ring) != is_clockwise)
	var corners = PackedVector2Array()
	for ring in rings:
		if Geometry2D.is_polygon_clockwise(ring) != is_clockwise:
			continue
		for piece in Geometry.polygon_pieces(ring, holes.filter(func(hole): return !Geometry2D.intersect_polygons(ring, hole).is_empty())):
			var indices = Geometry2D.triangulate_polygon(piece)
			for i in range(0, indices.size(), 3):
				var triangle = [ piece[indices[i]], piece[indices[i+1]], piece[indices[i+2]] ]
				# All of them face the reader
				if (triangle[1]-triangle[0]).cross(triangle[2]-triangle[0]) < 0:
					triangle.reverse()
				corners.append_array(triangle)
	glyphs[key] = corners
	return corners

# Replaces the curves of an outline with short lines, and z tells what kind of point it is
static func _flatten(points: PackedVector3Array) -> PackedVector2Array:
	var start = 0
	while start < points.size() and int(points[start].z) != TextServer.CONTOUR_CURVE_TAG_ON:
		start += 1
	if start == points.size():
		return PackedVector2Array()
	var result = PackedVector2Array()
	var controls = [ ]
	var from = Vector2(points[start].x, points[start].y)
	for i in range(1, points.size()+1):
		var point = points[(start+i)%points.size()]
		var place = Vector2(point.x, point.y)
		if int(point.z) != TextServer.CONTOUR_CURVE_TAG_ON:
			if int(point.z) == TextServer.CONTOUR_CURVE_TAG_OFF_CONIC and !controls.is_empty():
				# A point of the curve lies in the middle between two of these
				var middle = 0.5*(controls[0]+place)
				_add_curve(result, from, controls, middle)
				from = middle
				controls = [ ]
			controls.append(place)
			continue
		_add_curve(result, from, controls, place)
		from = place
		controls = [ ]
	return result

# Leaves out the last point because the next curve starts there
static func _add_curve(result: PackedVector2Array, from: Vector2, controls: Array, to: Vector2):
	if controls.is_empty():
		result.append(from)
		return
	var length = from.distance_to(controls[0])+controls[0].distance_to(controls[-1])+controls[-1].distance_to(to)
	var steps = clampi(roundi(length/CURVE_STEP), 2, 8)
	for i in range(steps):
		var t = float(i)/steps
		if controls.size() == 1:
			result.append(from.lerp(controls[0], t).lerp(controls[0].lerp(to, t), t))
		else:
			result.append(from.bezier_interpolate(controls[0], controls[1], to, t))
