extends RefCounted

# Builds the roof shapes of OpenStreetMap over footprints in meters, see NOTICE.md for origin and license

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")

const RIDGE_SHAPES = [ "gabled", "saltbox", "gambrel", "round", "half-hipped", "mansard", "hipped" ]
const RIDGE_OFFSETS = { "half-hipped": 1/6.0, "mansard": 1/3.0, "hipped": 1/3.0 }
const SPINDLES = {
	"onion": [ [ 0.0, 1.0 ], [ 0.15, 0.8 ], [ 0.52, 1.0 ], [ 0.72, 0.7 ], [ 0.82, 0.15 ], [ 1.0, 0.0 ] ],
	"cone": [ [ 0.0, 1.0 ], [ 1.0, 0.0 ] ],
}
const DOME_RINGS = 10
const COMPASS = [ "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW" ]

static func is_supported(shape: String) -> bool:
	return shape in RIDGE_SHAPES or shape in [ "skillion", "pyramidal", "dome", "onion", "cone" ]

# Returns the unit vector for a compass value such as 90 or NW with north at negative y, or zero without a value
static func parse_direction(value: String, polygon: PackedVector2Array) -> Vector2:
	var angle = 0.0
	var tolerance = PI/18
	if COMPASS.has(value.to_upper()):
		angle = COMPASS.find(value.to_upper())*TAU/16
		tolerance = PI/4
	elif value.is_valid_float():
		angle = deg_to_rad(float(value))
	else:
		return Vector2.ZERO
	var direction = Vector2(sin(angle), -cos(angle))
	# Mappers round directions, and the walls tell the exact one
	var best = direction
	for i in range(polygon.size()):
		var side = (polygon[i]-polygon[i-1]).normalized()
		for candidate in [ side, -side, side.orthogonal(), -side.orthogonal() ]:
			var difference = abs(candidate.angle_to(direction))
			if difference < tolerance:
				tolerance = difference
				best = candidate
	return best

static func longest_direction(polygon: PackedVector2Array) -> Vector2:
	var hull = Geometry2D.convex_hull(polygon)
	var best = Vector2.RIGHT
	var best_area = INF
	for i in range(hull.size()-1):
		var side = (hull[i+1]-hull[i]).normalized()
		if side == Vector2.ZERO:
			continue
		var size = extent(polygon, side)
		var across = extent(polygon, side.orthogonal())
		var area = (size.y-size.x)*(across.y-across.x)
		if area < best_area-0.001:
			best_area = area
			best = side if size.y-size.x >= across.y-across.x else side.orthogonal()
	return best

# Returns the lowest and highest position of a polygon along a direction
static func extent(polygon: PackedVector2Array, direction: Vector2) -> Vector2:
	var result = Vector2(INF, -INF)
	for p in polygon:
		result.x = min(result.x, p.dot(direction))
		result.y = max(result.y, p.dot(direction))
	return result

static func centroid(polygon: PackedVector2Array) -> Vector2:
	var center = Vector2.ZERO
	var area = 0.0
	for i in range(polygon.size()):
		var a = polygon[i-1]-polygon[0]
		var b = polygon[i]-polygon[0]
		center += (a+b)*a.cross(b)
		area += a.cross(b)
	return polygon[0]+center/(3.0*area) if abs(area) > 0.0001 else polygon[0]

# Finds the ridge line and the walls at both of its ends, or returns null when the footprint has no room for one
static func find_ridge(shape: String, polygon: PackedVector2Array, tags: Dictionary):
	var direction = parse_direction(tags.get("roof:direction", ""), polygon).orthogonal()
	if direction == Vector2.ZERO:
		direction = parse_direction(tags.get("roof:ridge:direction", ""), polygon)
	if direction == Vector2.ZERO:
		direction = longest_direction(polygon)
		if tags.get("roof:orientation", "") == "across":
			direction = direction.orthogonal()
	var side = direction.orthogonal()
	var middle = centroid(polygon)
	if shape == "saltbox":
		var reach = extent(polygon, side)
		middle += side*(lerp(reach.x, reach.y, 0.7)-middle.dot(side))
	var first = null
	var last = null
	for i in range(polygon.size()):
		var a = polygon[i-1]
		var b = polygon[i]
		var from = (a-middle).dot(side)
		var to = (b-middle).dot(side)
		if (from < 0) == (to < 0):
			continue
		var point = a.lerp(b, from/(from-to))
		var end = { position = (point-middle).dot(direction), point = point, a = a, b = b }
		if first == null or end.position < first.position:
			first = end
		if last == null or end.position > last.position:
			last = end
	if first == null or last.position-first.position < 0.1:
		return null
	var ridge = { middle = middle, direction = direction, side = side, ends = [ first, last ], length = last.position-first.position, reach = 0.0 }
	for p in polygon:
		ridge.reach = max(ridge.reach, abs((p-middle).dot(side)))
	return ridge

# Returns the height that roof:angle asks for, or a negative number without one
static func rise_from_angle(shape: String, polygon: PackedVector2Array, tags: Dictionary, ridge) -> float:
	var angle = tags.get("roof:angle", "").trim_suffix("°")
	if !angle.is_valid_float() or float(angle) <= 0 or float(angle) >= 85:
		return -1.0
	var slope = tan(deg_to_rad(float(angle)))
	if ridge != null:
		return slope*ridge.reach
	if shape == "skillion":
		var size = extent(polygon, parse_direction(tags.get("roof:direction", ""), polygon))
		return slope*(size.y-size.x)
	return -1.0

# Returns planes (a, b, c) with the height a*x+b*y+c, and the lowest one is the roof, or an empty array for shapes made in another way
static func planes(shape: String, polygon: PackedVector2Array, tags: Dictionary, ridge, rise: float) -> Array:
	if shape == "skillion":
		var direction = parse_direction(tags.get("roof:direction", ""), polygon)
		if direction == Vector2.ZERO:
			return [ Vector3(0, 0, rise) ]
		var size = extent(polygon, direction)
		return [ _plane(direction*size.y, -direction, 0.0, rise/max(size.y-size.x, 0.01)) ]
	if ridge == null:
		return [ ]
	var result = [ ]
	for side in [ ridge.side, -ridge.side ]:
		var slope = rise/ridge.reach
		match shape:
			"gambrel":
				result.append(_plane(ridge.middle, side, rise, -0.5*slope))
				result.append(_plane(ridge.middle, side, 2.0*rise, -2.0*slope))
			"mansard":
				result.append(_plane(ridge.middle, side, rise, -0.5*slope))
				result.append(_plane(ridge.middle, side, 2.0*rise, -2.0*slope))
			"round":
				var rings = clampi(int(rise), 3, 10)
				for i in range(rings+1):
					var from = float(i)/(rings+1)
					var to = float(i+1)/(rings+1)
					var high = _arc(from, ridge.reach, rise)
					var steepness = (_arc(to, ridge.reach, rise)-high)/((to-from)*ridge.reach)
					result.append(_plane(ridge.middle+side*from*ridge.reach, side, high, steepness))
			_:
				result.append(_plane(ridge.middle, side, rise, -slope))
	if RIDGE_OFFSETS.has(shape):
		for end in ridge.ends:
			var width = end.a.distance_to(end.b)
			var offset = min(width*RIDGE_OFFSETS[shape], 0.4*ridge.length)
			var inward = (end.b-end.a).normalized().orthogonal()
			var ridge_end = end.point+offset*(ridge.middle-end.point).normalized()
			if (ridge_end-end.a).dot(inward) < 0:
				inward = -inward
			var depth = (ridge_end-end.a).dot(inward)
			if depth < 0.05:
				continue
			if shape == "mansard":
				result.append(_plane(end.a, inward, 0.0, 2.0*rise/depth))
				result.append(_plane(end.a, inward, 0.5*rise, 0.5*rise/depth))
			else:
				var start = rise*max(0.0, 1.0-2.0*offset/width) if shape == "half-hipped" else 0.0
				result.append(_plane(end.a, inward, start, (rise-start)/depth))
	return result

static func _plane(origin: Vector2, direction: Vector2, height: float, slope: float) -> Vector3:
	return Vector3(direction.x*slope, direction.y*slope, height-slope*direction.dot(origin))

# The cross section of a round roof, where zero is its ridge and one is its edge
static func _arc(position: float, reach: float, rise: float) -> float:
	if rise < reach:
		var center = (reach*reach-rise*rise)/(2.0*rise)
		var radius = sqrt(reach*reach+center*center)
		return max(0.0, rise-radius+sqrt(max(0.0, radius*radius-position*position*reach*reach)))
	return rise*(1.0-pow(position, 2.5))

static func height_at(roof_planes: Array, point: Vector2) -> float:
	var height = INF
	for plane in roof_planes:
		height = min(height, plane.x*point.x+plane.y*point.y+plane.z)
	return max(0.0, height) if height < INF else 0.0

# Adds the points where a wall meets a fold of the roof
static func split_ring(roof_planes: Array, ring: PackedVector2Array) -> PackedVector2Array:
	if roof_planes.size() < 2:
		return ring
	var result = PackedVector2Array()
	for i in range(ring.size()):
		var a = ring[i]
		var b = ring[(i+1)%ring.size()]
		var splits = [ ]
		for j in range(roof_planes.size()):
			for k in range(j):
				var difference = roof_planes[j]-roof_planes[k]
				var from = difference.x*a.x+difference.y*a.y+difference.z
				var to = difference.x*b.x+difference.y*b.y+difference.z
				if (from < 0) != (to < 0):
					var t = from/(from-to)
					var point = a.lerp(b, t)
					var height = roof_planes[j].x*point.x+roof_planes[j].y*point.y+roof_planes[j].z
					if t > 0.001 and t < 0.999 and height < height_at(roof_planes, point)+0.001:
						splits.append(t)
		splits.sort()
		result.append(a)
		for t in splits:
			result.append(a.lerp(b, t))
	return result

# Returns the triangles and normals of a roof made of planes, for a footprint cut into pieces without holes
static func plane_mesh(roof_planes: Array, pieces: Array) -> Dictionary:
	var mesh = { vertices = PackedVector3Array(), normals = PackedVector3Array() }
	for piece in pieces:
		var bounds = Rect2(piece[0], Vector2.ZERO)
		for p in piece:
			bounds = bounds.expand(p)
		bounds = bounds.grow(1.0)
		for i in range(roof_planes.size()):
			var plane = roof_planes[i]
			var cell = PackedVector2Array([ bounds.position, Vector2(bounds.end.x, bounds.position.y), bounds.end, Vector2(bounds.position.x, bounds.end.y) ])
			for j in range(roof_planes.size()):
				if j != i:
					cell = _clip(cell, roof_planes[j]-plane)
			if cell.size() < 3:
				continue
			var normal = Vector3(-plane.x, 1.0, -plane.y).normalized()
			for part in ([ piece ] if roof_planes.size() == 1 else Geometry2D.intersect_polygons(piece, cell)):
				var indexes = Geometry2D.triangulate_polygon(part)
				for k in range(0, indexes.size(), 3):
					var corners = [ ]
					for l in range(3):
						var p = part[indexes[k+l]]
						corners.append(Vector3(p.x, max(0.0, plane.x*p.x+plane.y*p.y+plane.z), p.y))
					_add_triangle(mesh, corners, [ normal, normal, normal ])
	return mesh

# Keeps the part of a convex polygon where the plane isn't negative
static func _clip(polygon: PackedVector2Array, plane: Vector3) -> PackedVector2Array:
	var result = PackedVector2Array()
	for i in range(polygon.size()):
		var a = polygon[i-1]
		var b = polygon[i]
		var from = plane.x*a.x+plane.y*a.y+plane.z
		var to = plane.x*b.x+plane.y*b.y+plane.z
		if (from < 0) != (to < 0):
			result.append(a.lerp(b, from/(from-to)))
		if to >= 0:
			result.append(b)
	return result

static func _add_triangle(mesh, corners, normals):
	var is_front = Vector2(corners[1].x-corners[0].x, corners[1].z-corners[0].z).cross(Vector2(corners[2].x-corners[0].x, corners[2].z-corners[0].z)) > 0
	for i in ([ 0, 1, 2 ] if is_front else [ 0, 2, 1 ]):
		mesh.vertices.append(corners[i])
		mesh.normals.append(normals[i])

static func pyramid_mesh(polygon: PackedVector2Array, rise: float) -> Dictionary:
	var mesh = { vertices = PackedVector3Array(), normals = PackedVector3Array() }
	var apex = centroid(polygon)
	for i in range(polygon.size()):
		var a = Vector3(polygon[i-1].x, 0, polygon[i-1].y)
		var b = Vector3(polygon[i].x, 0, polygon[i].y)
		var top = Vector3(apex.x, rise, apex.y)
		var normal = (b-a).cross(top-a).normalized()
		normal = normal if normal.y > 0 else -normal
		_add_triangle(mesh, [ a, b, top ], [ normal, normal, normal ])
	return mesh

# Stacks scaled copies of the footprint for domes, onions and cones
static func spindle_mesh(shape: String, polygon: PackedVector2Array, rise: float) -> Dictionary:
	var mesh = { vertices = PackedVector3Array(), normals = PackedVector3Array() }
	var steps = SPINDLES.get(shape, [ ])
	if shape == "dome":
		steps = [ ]
		for i in range(DOME_RINGS):
			var angle = 0.5*PI*i/(DOME_RINGS-1)
			steps.append([ sin(angle), cos(angle) ])
	var center = centroid(polygon)
	var is_smooth = polygon.size() >= 8
	for i in range(steps.size()-1):
		for j in range(polygon.size()):
			var corners = [ ]
			var normals = [ ]
			for corner in [ [ i, j-1 ], [ i, j ], [ i+1, j ], [ i+1, j-1 ] ]:
				var arm = polygon[corner[1]]-center
				var step = steps[corner[0]]
				corners.append(Vector3(center.x+arm.x*step[1], rise*step[0], center.y+arm.y*step[1]))
				var before = steps[max(corner[0]-1, 0)]
				var after = steps[min(corner[0]+1, steps.size()-1)]
				var out = arm.normalized()*rise*(after[0]-before[0])
				normals.append(Vector3(out.x, arm.length()*(before[1]-after[1]), out.y).normalized())
			if !is_smooth:
				var normal = (corners[1]-corners[0]).cross(corners[3]-corners[0]).normalized()
				var arm = 0.5*(polygon[j-1]+polygon[j])-center
				normal = normal if normal.dot(Vector3(arm.x, 0.01, arm.y)) > 0 else -normal
				normals = [ normal, normal, normal, normal ]
			for triangle in [ [ 0, 1, 2 ], [ 0, 2, 3 ] ]:
				for k in triangle:
					mesh.vertices.append(corners[k])
					mesh.normals.append(normals[k])
	return mesh

# Slopes up from every wall at once, and returns null when the footprint is too irregular
static func skeleton_mesh(polygon: PackedVector2Array, rise: float, slope: float):
	var faces = Geometry.create_straight_skeleton(polygon)
	var mesh = { vertices = PackedVector3Array(), normals = PackedVector3Array(), rise = 0.0 }
	var depths = [ ]
	var deepest = 0.0
	var area = 0.0
	for face in faces:
		var inward = (face[1]-face[0]).normalized().orthogonal()
		var depth = PackedFloat32Array()
		for p in face:
			depth.append(abs((p-face[0]).dot(inward)))
			deepest = max(deepest, depth[-1])
		depths.append(depth)
	if deepest < 0.1 or !is_finite(deepest):
		return null
	if rise > 0:
		slope = rise/deepest
	mesh.rise = slope*deepest
	for i in range(faces.size()):
		var face = faces[i]
		var indexes = Geometry2D.triangulate_polygon(face)
		if indexes.is_empty():
			return null
		area += abs(Geometry.polygon_area(face))
		var inward = (face[1]-face[0]).normalized().orthogonal()
		if inward.dot(centroid(face)-face[0]) < 0:
			inward = -inward
		var normal = Vector3(-inward.x*slope, 1.0, -inward.y*slope).normalized()
		for j in range(0, indexes.size(), 3):
			var corners = [ ]
			for k in range(3):
				var p = face[indexes[j+k]]
				corners.append(Vector3(p.x, slope*depths[i][indexes[j+k]], p.y))
			_add_triangle(mesh, corners, [ normal, normal, normal ])
	# Faces that don't add up to the footprint mean that the skeleton went wrong
	if abs(area-abs(Geometry.polygon_area(polygon))) > 0.02*area:
		return null
	return mesh
