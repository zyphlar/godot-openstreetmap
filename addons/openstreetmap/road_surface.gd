extends RefCounted

# Gives raised roads that overlap one common surface, and vehicles can change from one to the other anywhere

# These are in meters
const REACH = 3.0
const MAX_STEP = 1.5
const RING = 3.0

# Sets the sideways slope of all raised pieces, and prepares them for height_at
static func smooth(raised: Array, scale: float):
	for piece in raised:
		piece.area = Rect2(piece.positions[0], Vector2.ZERO)
		var widest = 0.0
		for i in range(piece.positions.size()):
			piece.area = piece.area.expand(piece.positions[i])
			widest = max(widest, -piece.bounds[i][0], piece.bounds[i][-1])
		piece.area = piece.area.grow(widest+REACH*scale)
	var results = [ ]
	for piece in raised:
		var near = _parts_near(neighbors(piece, raised), piece.area, scale)
		var heights = piece.heights.duplicate()
		var tilts = piece.tilts.duplicate()
		for i in range(piece.positions.size()):
			if near.is_empty() or !((i > 0 and piece.visible[i-1]) or (i < piece.visible.size() and piece.visible[i])):
				continue
			var left = piece.bounds[i][0]
			var right = piece.bounds[i][-1]
			var ground = piece.grounds[i] if i < piece.grounds.size() else 0.0
			var from = _blend(piece.positions[i]+left*piece.offsets[i], piece.heights[i]+ground, near, scale, piece)-ground
			var to = _blend(piece.positions[i]+right*piece.offsets[i], piece.heights[i]+ground, near, scale, piece)-ground
			tilts[i] = (to-from)/max(right-left, 0.1)
			heights[i] = from-left*tilts[i]
			# Only streets that go below the ground may open it
			if piece.heights[i] >= 0:
				heights[i] = max(heights[i], 0.0)
		results.append([ heights, tilts ])
	# All pieces have to blend with the original heights of the others
	for i in range(raised.size()):
		raised[i].smooth_heights = results[i][0]
		raised[i].tilts = results[i][1]

static func apply(raised: Array):
	for piece in raised:
		piece.heights = piece.smooth_heights
		piece.erase("smooth_heights")

# Paths and ramps follow the roads beside them, and roads ignore both
static func neighbors(piece, raised: Array) -> Array:
	return raised.filter(func(other): return !is_same(other, piece) and other.level > 0 and !_follows(other, piece) and other.area.intersects(piece.area))

static func _follows(piece, other) -> bool:
	return piece.get("is_link", false) and !other.get("is_link", false) and other.level > 0

# Returns the height at any point of a junction between the given pieces, which enter it along the lines in edges
static func height_at(p: Vector2, ends: Array, edges: Array, raised: Array, scale: float) -> float:
	var box = Rect2(p, Vector2.ZERO)
	return _junction_height(p, _parts_near(ends, box, scale, true), edges, _parts_near(raised.filter(func(piece): return piece.level > 0 and piece.area.has_point(p)), box, scale), scale)-_ground_at(ends, p)

static func _ground_at(ends: Array, p: Vector2) -> float:
	return ends[0].terrain.ground_at(p) if ends[0].get("terrain") != null else 0.0

# Every road sets the height where it enters a junction, and all of them mix in between
static func _junction_height(p: Vector2, ends: Array, edges: Array, near: Array, scale: float) -> float:
	var total = 0.0
	var sum = 0.0
	for i in range(ends.size()):
		var part = ends[i]
		var distance = p.distance_to(Geometry2D.get_closest_point_to_segment(p, edges[i][0], edges[i][1]))/scale
		var weight = 1.0/max(distance*distance, 0.0001)
		total += weight
		sum += weight*_blend(p, _locate(p, part).z, near.filter(func(other): return !is_same(other.piece, part.piece)), scale)
	return sum/total

# Limits pieces to the segments that may reach into a box, because long ones take most of the time
static func _parts_near(pieces: Array, box: Rect2, scale: float, keep_all = false) -> Array:
	var result = [ ]
	for piece in pieces:
		var first = -1
		var last = -1
		for i in range(piece.positions.size()-1):
			var reach = max(-piece.bounds[i][0], piece.bounds[i][-1], -piece.bounds[i+1][0], piece.bounds[i+1][-1])*1.5+(REACH+1.0)*scale
			if Rect2(piece.positions[i], Vector2.ZERO).expand(piece.positions[i+1]).grow(reach).intersects(box, true):
				first = i if first < 0 else first
				last = i
		if first >= 0:
			result.append({ piece = piece, first = first, last = last })
		elif keep_all:
			result.append({ piece = piece, first = 0, last = piece.positions.size()-2 })
	return result

# Splits the way from the center of a junction to its edge into steps that follow the slope
static func ring_count(center: Vector2, points: PackedVector2Array, scale: float) -> int:
	var radius = 0.0
	for p in points:
		radius = max(radius, center.distance_to(p))
	return max(1, ceili(radius/(RING*scale)))

# Returns the heights of all rings from the center to the edge
static func ring_heights(center: Vector2, points: PackedVector2Array, rings: int, ends: Array, edges: Array, raised: Array, scale: float) -> Array:
	var result = [ ]
	var box = Rect2(center, Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	var near = _parts_near(raised.filter(func(piece): return piece.level > 0 and piece.area.intersects(box, true)), box, scale)
	var own = _parts_near(ends, box, scale, true)
	for ring in range(rings+1):
		var heights = PackedFloat32Array()
		for p in points:
			var place = center.lerp(p, float(ring)/rings)
			heights.append(_junction_height(place, own, edges, near, scale)-_ground_at(ends, place))
		result.append(heights)
	return result

# Pass the piece that the height belongs to when it may have to follow others
static func _blend(p: Vector2, height: float, near: Array, scale: float, own = null) -> float:
	var total = 1.0
	var sum = height
	for part in near:
		if !part.piece.area.has_point(p):
			continue
		var place = _locate(p, part)
		var step = abs(place.z-height)/(MAX_STEP*scale)
		if place.y > 0.05*scale or place.x > REACH*scale or step > 1.0:
			continue
		var beside = 1.0-place.x/(REACH*scale)
		var weight = beside*beside*(1.0-step*step)
		if own != null and _follows(own, part.piece):
			weight /= 1.02-weight
		total += weight
		sum += weight*place.z
	return sum/total

# Returns the distance beside a piece, the distance beyond its ends and the height at the closest point
static func _locate(p: Vector2, part) -> Vector3:
	var piece = part.piece
	var nearest = INF
	var closest = part.first
	var closest_t = 0.0
	for i in range(part.first, part.last+1):
		var a = piece.positions[i]
		var along = piece.positions[i+1]-a
		var t = clamp((p-a).dot(along)/along.length_squared(), 0.0, 1.0)
		var distance = p.distance_squared_to(a+t*along)
		if distance < nearest:
			nearest = distance
			closest = i
			closest_t = t
	var direction = (piece.positions[closest+1]-piece.positions[closest]).normalized()
	var offset = p-piece.positions[closest].lerp(piece.positions[closest+1], closest_t)
	var across = offset.dot(Vector2(-direction.y, direction.x))
	var left = lerp(piece.bounds[closest][0], piece.bounds[closest+1][0], closest_t)
	var right = lerp(piece.bounds[closest][-1], piece.bounds[closest+1][-1], closest_t)
	return Vector3(max(0.0, left-across, across-right), abs(offset.dot(direction)), lerp(piece.heights[closest], piece.heights[closest+1], closest_t)+(0.0 if piece.grounds.is_empty() else lerp(piece.grounds[closest], piece.grounds[closest+1], closest_t)))
