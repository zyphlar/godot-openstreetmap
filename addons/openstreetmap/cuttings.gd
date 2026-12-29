extends RefCounted

# Opens the ground where streets run below it. Streets come down between two walls and pass below everything else in a tunnel

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")

# These are in meters, and the slab is what lies between a tunnel and the ground above it
const SLAB = 0.5
# Height of a tunnel below a hill, and its walls reach a little into the ceiling
const ROOM = 5.5
const WALL_OVERLAP = 0.3
# Floors beside each other with a larger difference than this get a wall between them, in meters
const MIN_STEP = 0.3
# Walls reach this far below the floor, which bends with the ground above, in meters
const FOOT = 0.2
# Closes the seams between two openings
const SEAM = 0.004
# Streets this far below the ground count as cut into it
const DEEP = 0.001

static func is_cut(heights: PackedFloat32Array) -> bool:
	for height in heights:
		if height < -DEEP:
			return true
	return false

# Returns the triangles of the ground around the openings and the walls below its edges. Both stay empty for tiles that nothing runs below, and tunnels only need the triangles to be thin.
# Tunnels below hills only reach up to the given height above their floor. Areas have an outline and the floors in it, which are quads or triangles with a height for every corner
static func build(openings: Array, tunnels: Array, rect: Rect2, scale: float, room: float = INF) -> Dictionary:
	var result = { ground = PackedVector2Array(), walls = [ ] }
	var near = openings.filter(func(area): return _box(area.outline).intersects(rect))
	var below = tunnels.filter(func(area): return _box(area.outline).intersects(rect))
	if near.is_empty() and below.is_empty():
		return result
	var merged = _merge(near.map(func(area): return area.outline))
	result.ground = open_ground(near.map(func(area): return area.outline), rect, merged)
	var open_floors = _floor_grid(near)
	var covered_floors = _floor_grid(below)
	var ceiling = -SLAB*scale
	for edges in merged.outlines+merged.islands:
		_add_walls(result.walls, edges, open_floors, covered_floors, rect, scale, 0.0, ceiling)
	var covers = _merge(below.map(func(area): return area.outline))
	for edges in covers.outlines+covers.islands:
		_add_walls(result.walls, edges, covered_floors, open_floors, rect, scale, ceiling, null, room)
	_add_steps(result.walls, near, open_floors, rect)
	return result

# Returns the triangles of a flat tile without the outlines, which may overlap
static func open_ground(outlines: Array, rect: Rect2, merged = null) -> PackedVector2Array:
	merged = _merge(outlines) if merged == null else merged
	var corners = PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])
	var pieces = Geometry.polygon_pieces(corners, merged.outlines)
	for island in merged.islands:
		pieces.append_array(Geometry2D.intersect_polygons(island, corners))
	var result = PackedVector2Array()
	for piece in pieces:
		for index in Geometry2D.triangulate_polygon(piece):
			result.append(piece[index])
	return result

const CELL = 10.0
# Walls get checked this often for tunnels that begin, and then drawn in pieces of up to eight times the length
const STEP = 0.5
# Floors count as beside a wall within this distance
const REACH = 0.06

static func _floor_grid(areas: Array) -> Dictionary:
	var grid = { }
	for area in areas:
		for shape in area.floors:
			var box = _box(shape.points)
			for x in range(floori(box.position.x/CELL), floori(box.end.x/CELL)+1):
				for y in range(floori(box.position.y/CELL), floori(box.end.y/CELL)+1):
					grid.get_or_add(Vector2i(x, y), [ ]).append(shape)
	return grid

# Returns the lowest floor at a point, or null
static func _floor_at(grid: Dictionary, p: Vector2, except = null):
	var result = null
	for shape in grid.get(Vector2i(floori(p.x/CELL), floori(p.y/CELL)), [ ]):
		if is_same(shape, except):
			continue
		for i in range(1, shape.points.size()-1):
			var weights = _weights(p, shape.points[0], shape.points[i], shape.points[i+1])
			if weights != null:
				var height = weights.x*shape.heights[0]+weights.y*shape.heights[i]+weights.z*shape.heights[i+1]
				result = height if result == null else min(result, height)
				break
	return result

static func _weights(p: Vector2, a: Vector2, b: Vector2, c: Vector2):
	var size = (b-a).cross(c-a)
	if abs(size) < 0.0001:
		return null
	var v = (p-a).cross(c-a)/size
	var w = (b-a).cross(p-a)/size
	return Vector3(1-v-w, v, w) if min(v, w) > -0.001 and v+w < 1.001 else null

# Closes the side between the floors and the top along an outline. Where others go on behind it only the slab gets a face, and none at all without a slab
static func _add_walls(walls: Array, outline: PackedVector2Array, floors: Dictionary, others: Dictionary, rect: Rect2, scale: float, top: float, slab, room: float = INF):
	for i in range(outline.size()):
		var a = outline[i]
		var b = outline[(i+1)%outline.size()]
		var length = a.distance_to(b)
		if length < 0.01:
			continue
		var along = (b-a)/length
		var side = Vector2(-along.y, along.x)
		# Only the end of a wall may lie in this tile, and seams between floors hide some places
		if ![ 0.5, 0.31, 0.72, 0.1, 0.9, 0.02, 0.05, 0.95, 0.98 ].any(func(t): return _floor_at(floors, a.lerp(b, t)+REACH*side) != null):
			side = -side
		_add_faces(walls, a, b, length, side, rect, func(p):
			var low = _floor_at(floors, p+REACH*side)
			# Corners and seams may leave the closest place without a floor
			for reach in [ 5.0, 15.0 ] if low == null else [ ]:
				low = _floor_at(floors, p+reach*REACH*side) if low == null else low
			if low == null:
				return null
			var beside = _floor_at(others, p-REACH*side)
			var is_mouth = beside != null
			if is_mouth and slab == null:
				# Ramps that come down beside a room hide what's below them
				return [ low, min(beside, top), true ] if beside > low+MIN_STEP*scale else null
			return [ slab if is_mouth else low-FOOT*scale, min(top, low+room), is_mouth ])

# Closes the side of streets that run above a sidewalk or another street beside them
static func _add_steps(walls: Array, areas: Array, floors: Dictionary, rect: Rect2):
	for area in areas:
		for shape in area.floors:
			for edge in shape.edges:
				var a = shape.points[edge]
				var b = shape.points[(edge+1)%shape.points.size()]
				var length = a.distance_to(b)
				if length < 0.01:
					continue
				var side = Vector2(b.y-a.y, a.x-b.x)/length
				if side.dot(0.5*(a+b)-_center(shape.points)) < 0:
					side = -side
				var from = shape.heights[edge]
				var to = shape.heights[(edge+1)%shape.points.size()]
				_add_faces(walls, a, b, length, side, rect, func(p):
					var low = _floor_at(floors, p+REACH*side, shape)
					var height = lerp(from, to, a.distance_to(p)/length)
					return [ low, height, true ] if low != null and low < height-0.05 else null)

# Turns the heights at even distances into as few faces as possible. The side is where they are seen from
static func _add_faces(walls: Array, a: Vector2, b: Vector2, length: float, side: Vector2, rect: Rect2, measure: Callable):
	var count = ceili(length/STEP)
	var start = -1
	var first = null
	var last = null
	var parts = 0
	for i in range(count+1):
		var middle = a.lerp(b, (i+0.5)/count)
		var is_here = i < count and rect.has_point(middle)
		var part = measure.call(middle) if is_here else null
		if part != null:
			# The ends of a part follow the slope of the floor
			var ends = [ ]
			for t in [ i+0.02, i+0.98 ]:
				var end = measure.call(a.lerp(b, t/count))
				ends.append(end if end != null and end[2] == part[2] else part)
			part = ends
		var continues = part != null and last != null and part[0][2] == last[2] and abs(part[0][0]-last[0]) < 0.02 and abs(part[0][1]-last[1]) < 0.02 and i-start < 8
		if last != null and !continues:
			_add_wall(walls, a.lerp(b, float(start)/count), a.lerp(b, float(i)/count), first, last, side)
		if part == null:
			last = null
			continue
		if !continues:
			start = i
			first = part[0]
		last = part[1]

static func _add_wall(walls, from, to, first, last, side):
	if max(first[1]-first[0], last[1]-last[0]) > 0.01:
		walls.append({ from = from, to = to, bottoms = [ min(first[0], first[1]), min(last[0], last[1]) ], tops = [ first[1], last[1] ], side = side, is_partial = first[2] })

static func _center(points: PackedVector2Array) -> Vector2:
	var result = Vector2.ZERO
	for p in points:
		result += p/points.size()
	return result

# Returns the outlines of all openings together, and the islands of ground that stay between them
static func _merge(areas: Array) -> Dictionary:
	var grown = [ ]
	for area in areas:
		grown.append_array(Geometry2D.offset_polygon(area, SEAM))
	var outlines = [ ]
	var enclosed = [ ]
	for area in grown:
		var merged = area
		var rest = [ ]
		for other in outlines:
			var parts = Geometry2D.merge_polygons(merged, other)
			var outer = parts.filter(func(part): return !Geometry2D.is_polygon_clockwise(part))
			if outer.size() == 1:
				merged = outer[0]
				enclosed.append_array(parts.filter(func(part): return Geometry2D.is_polygon_clockwise(part)))
			else:
				rest.append(other)
		outlines = rest+[ merged ]
	# Other openings may lie inside of an island
	var islands = [ ]
	for island in enclosed:
		island.reverse()
		var box = _box(island)
		islands.append_array(Geometry.polygon_pieces(island, grown.filter(func(area): return _box(area).intersects(box))))
	return { outlines = outlines, islands = islands }

static func _box(points: PackedVector2Array) -> Rect2:
	var box = Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	return box
