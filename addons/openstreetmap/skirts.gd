extends RefCounted

# Slopes from the edge of a platform or helipad to the ground around it, which people and vehicles climb without a step

# These are in meters. Slopes are this many times as long as they are high, and edges higher than MAX_DROP stay open
const GRADE = 4.0
const MIN_WIDTH = 0.6
const MAX_WIDTH = 8.0
const MAX_DROP = 2.0
# Slopes end this far below the ground
const SINK = 0.04

# Returns triangles around a ring with a height above the sea for every corner. The first callable tells whether a slope may reach a point, and closed lists the sides without a slope by their first corner
static func build(ring: PackedVector2Array, tops: PackedFloat32Array, terrain, scale: float, is_free: Callable, closed: Array = [ ]) -> PackedVector3Array:
	var count = ring.size()
	var out = -1.0 if Geometry2D.is_polygon_clockwise(ring) else 1.0
	var normals = range(count).map(func(i): return out*(ring[(i+1)%count]-ring[i]).normalized().orthogonal())
	var is_closed = range(count).map(func(i): return i in closed)
	var feet = [ ]
	for i in range(count):
		var before = posmod(i-1, count)
		var outward = (Vector2.ZERO if is_closed[before] else normals[before])+(Vector2.ZERO if is_closed[i] else normals[i])
		feet.append(_find_foot(ring[i], tops[i], outward.normalized(), terrain, scale, is_free))
	var faces = PackedVector3Array()
	for i in range(count):
		var j = (i+1)%count
		if is_closed[i] or (feet[i] == null and feet[j] == null):
			continue
		var top = [ i, j ].map(func(k): return Vector3(ring[k].x, tops[k], ring[k].y))
		var foot = [ i, j ].map(func(k): return feet[k] if feet[k] != null else Vector3(ring[k].x, ground_at(terrain, ring[k])-SINK*scale, ring[k].y))
		for corners in [ [ top[0], top[1], foot[1] ], [ top[0], foot[1], foot[0] ] ]:
			var normal = (corners[1]-corners[0]).cross(corners[2]-corners[0])
			if normal.length() > 0.0001:
				faces.append_array(corners if normal.y < 0.0 else [ corners[0], corners[2], corners[1] ])
	return faces

static func ground_at(terrain, p: Vector2) -> float:
	return terrain.ground_at(p) if terrain != null else 0.0

# Returns the lower end of a slope, or null where there's no room for one
static func _find_foot(p: Vector2, top: float, outward: Vector2, terrain, scale: float, is_free: Callable):
	if outward == Vector2.ZERO or abs(top-ground_at(terrain, p)) > MAX_DROP*scale:
		return null
	var width = MIN_WIDTH*scale
	# The ground may go on falling below the slope
	for step in range(4):
		width = clampf(GRADE*abs(top-ground_at(terrain, p+width*outward)), MIN_WIDTH*scale, MAX_WIDTH*scale)
	while width > 0.2*scale and !range(1, 5).all(func(i): return is_free.call(p+0.25*i*width*outward)):
		width *= 0.7
	if width <= 0.2*scale:
		return null
	var foot = p+width*outward
	return Vector3(foot.x, ground_at(terrain, foot)-SINK*scale, foot.y)
