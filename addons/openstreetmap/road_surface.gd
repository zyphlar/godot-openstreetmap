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
		var near = neighbors(piece, raised)
		var heights = piece.heights.duplicate()
		var tilts = piece.tilts.duplicate()
		for i in range(piece.positions.size()):
			if near.is_empty() or !((i > 0 and piece.visible[i-1]) or (i < piece.visible.size() and piece.visible[i])):
				continue
			var left = piece.bounds[i][0]
			var right = piece.bounds[i][-1]
			var from = _blend(piece.positions[i]+left*piece.offsets[i], piece.heights[i], near, scale)
			var to = _blend(piece.positions[i]+right*piece.offsets[i], piece.heights[i], near, scale)
			tilts[i] = (to-from)/max(right-left, 0.1)
			heights[i] = from-left*tilts[i]
		results.append([ heights, tilts ])
	# All pieces have to blend with the original heights of the others
	for i in range(raised.size()):
		raised[i].smooth_heights = results[i][0]
		raised[i].tilts = results[i][1]

static func apply(raised: Array):
	for piece in raised:
		piece.heights = piece.smooth_heights
		piece.erase("smooth_heights")

# Paths follow the roads beside them, and roads ignore paths
static func neighbors(piece, raised: Array) -> Array:
	return raised.filter(func(other): return !is_same(other, piece) and other.level > 0 and other.area.intersects(piece.area))

# Returns the height at any point of a junction between the given pieces
static func height_at(p: Vector2, ends: Array, raised: Array, scale: float) -> float:
	var nearest = INF
	var own = null
	var height = 0.0
	for piece in ends:
		var place = _locate(p, piece)
		if place.x+place.y < nearest:
			nearest = place.x+place.y
			height = place.z
			own = piece
	return _blend(p, height, raised.filter(func(piece): return !is_same(piece, own) and piece.level > 0 and piece.area.has_point(p)), scale)

# Splits the way from the center of a junction to its edge into steps that follow the slope
static func ring_count(center: Vector2, points: PackedVector2Array, scale: float) -> int:
	var radius = 0.0
	for p in points:
		radius = max(radius, center.distance_to(p))
	return max(1, ceili(radius/(RING*scale)))

# Returns the heights of all rings from the center to the edge
static func ring_heights(center: Vector2, points: PackedVector2Array, rings: int, ends: Array, raised: Array, scale: float) -> Array:
	var result = [ ]
	var box = Rect2(center, Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	var near = raised.filter(func(piece): return piece.level > 0 and piece.area.intersects(box, true))
	for ring in range(rings+1):
		var heights = PackedFloat32Array()
		for p in points:
			heights.append(height_at(center.lerp(p, float(ring)/rings), ends, near, scale))
		result.append(heights)
	return result

static func _blend(p: Vector2, height: float, near: Array, scale: float) -> float:
	var total = 1.0
	var sum = height
	for piece in near:
		if !piece.area.has_point(p):
			continue
		var place = _locate(p, piece)
		var step = abs(place.z-height)/(MAX_STEP*scale)
		if place.y > 0.05*scale or place.x > REACH*scale or step > 1.0:
			continue
		var beside = 1.0-place.x/(REACH*scale)
		var weight = beside*beside*(1.0-step*step)
		total += weight
		sum += weight*place.z
	return sum/total

# Returns the distance beside a piece, the distance beyond its ends and the height at the closest point
static func _locate(p: Vector2, piece) -> Vector3:
	var nearest = INF
	var closest = 0
	var closest_t = 0.0
	for i in range(piece.positions.size()-1):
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
	return Vector3(max(0.0, left-across, across-right), abs(offset.dot(direction)), lerp(piece.heights[closest], piece.heights[closest+1], closest_t))
