extends RefCounted

# Collects the grass and water of a tile, cut at its borders and without the islands inside

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Woods = preload("res://addons/openstreetmap/woods.gd")

# Add a value here to draw more kinds of land as lawn
const GREEN = {
	"landuse": [ "grass", "village_green", "recreation_ground", "cemetery", "orchard", "residential" ],
	"leisure": [ "park", "garden", "golf_course", "common", "dog_park", "playground" ],
	"amenity": [ "school", "university", "college", "kindergarten", "grave_yard" ],
	"golf": [ "fairway", "green", "tee" ],
}
# Usual widths in meters of the waterways that are only mapped as a line
const CREEKS = { "river": 10.0, "canal": 5.0, "stream": 5.0, "ditch": 2.0, "drain": 1.5 }
const MAX_CREEK_WIDTH = 60.0
# Long creeks get cut into strips of this many points
const CREEK_POINTS = 8

const GRASS_SPORTS = [ "soccer", "american_football", "football", "rugby", "rugby_union", "baseball", "softball", "cricket", "lacrosse", "field_hockey" ]

# Tall grass grows here, and everything else gets mowed
const WILD = {
	"landuse": [ "meadow", "forest" ],
	"leisure": [ "nature_reserve" ],
	"natural": [ "grassland", "wood", "scrub", "heath" ],
	"golf": [ "rough" ],
}

# Returns "grass", "wild_grass", "water" or an empty string for areas that aren't drawn
static func kind_of(tags: Dictionary) -> String:
	if tags.get("natural", "") == "water" or tags.has("water") or tags.has("waterway") or tags.get("leisure", "") == "swimming_pool":
		return "" if _is_hidden(tags) else "water"
	if tags.get("building", "no") != "no" or tags.has("building:part") or tags.get("indoor", "no") == "yes":
		return ""
	var surface = tags.get("surface", "")
	if surface != "" and !(surface in [ "grass", "ground", "unpaved" ]):
		return ""
	if tags.get("leisure", "") == "pitch":
		return "grass" if surface == "grass" or tags.get("sport", "").get_slice(";", 0) in GRASS_SPORTS else ""
	for key in WILD:
		if tags.get(key, "") in WILD[key]:
			return "wild_grass"
	for key in GREEN:
		if tags.get(key, "") in GREEN[key]:
			return "grass"
	return ""

static func _is_hidden(tags) -> bool:
	return tags.get("tunnel", "no") != "no" or tags.get("covered", "no") == "yes" or tags.get("indoor", "no") == "yes" or tags.get("location", "") == "underground"

# Creeks are open waterways that are mapped as a line, and those that fall dry don't count
static func is_creek(way: Dictionary) -> bool:
	return CREEKS.has(way.tags.get("waterway", "")) and way.refs.size() > 1 and !_is_hidden(way.tags) and way.tags.get("intermittent", "no") != "yes"

# Returns overlapping strips of water along the creeks that reach into an area
static func creek_strips(ways: Dictionary, nodes: Dictionary, area: Rect2, scale: float) -> Array:
	var strips = [ ]
	for way in ways.values():
		if !is_creek(way):
			continue
		var mapped = Heights.parse_length(way.tags.get("width", ""))
		var half_width = 0.5*scale*(min(mapped, MAX_CREEK_WIDTH) if mapped > 0 else CREEKS[way.tags.waterway])
		for first in range(0, way.refs.size()-1, CREEK_POINTS-1):
			var line = PackedVector2Array(way.refs.slice(first, first+CREEK_POINTS).map(func(ref): return nodes[ref]))
			if _bounds(line).grow(half_width).intersects(area):
				strips.append_array(Geometry2D.offset_polyline(line, half_width, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND).filter(func(strip): return !Geometry2D.is_polygon_clockwise(strip)))
	return strips

# Tiles only contain the outer ways that touch them, and this lists the relations that need a download of their own
static func incomplete_relations(relations: Array, ways: Dictionary) -> Array:
	return relations.filter(func(relation): return kind_of(relation.tags) != "" and relation.members.any(func(member): return !ways.has(member.id))).map(func(relation): return relation.id)

# Pass the outer and inner rings of downloaded relations by their id as rings, is_sea as in sea_areas, and the tags of areas that the whole tile lies in
static func build(ways: Dictionary, relations: Array, nodes: Dictionary, rect: Rect2, rings: Dictionary, scale: float, is_sea: bool, around: Array = [ ]) -> Dictionary:
	var result = { grass = [ ], wild_grass = [ ], water = [ ], woods = [ ] }
	for tags in around:
		var kind = kind_of(tags)
		if kind != "" and (result[kind].is_empty() or Woods.kind_of(tags) != ""):
			_add_tagged(result, tags, [ _square(rect) ], [ ], rect)
	for relation in relations:
		var kind = kind_of(relation.tags)
		if kind == "":
			continue
		if rings.has(relation.id):
			_add_tagged(result, relation.tags, rings[relation.id].outer, rings[relation.id].inner, rect)
			continue
		var members = relation.members.filter(func(member): return ways.has(member.id))
		var parts = [ ]
		for is_inner in [ false, true ]:
			var refs = members.filter(func(member): return (member.role == "inner") == is_inner).map(func(member): return ways[member.id].refs)
			parts.append(BuildingParts.assemble_rings(refs).map(func(ring): return _points(ring, nodes)))
		_add_tagged(result, relation.tags, parts[0], parts[1], rect)
	for id in ways:
		var way = ways[id]
		if way.refs.size() > 3 and way.refs[0] == way.refs[-1]:
			var kind = kind_of(way.tags)
			if kind != "":
				_add_tagged(result, way.tags, [ _points(way.refs, nodes) ], [ ], rect)
	var sea = sea_areas(ways, nodes, rect, is_sea)
	_add(result.water, sea.water, sea.islands, rect)
	_add(result.water, creek_strips(ways, nodes, rect, scale), [ ], rect)
	return result

# Woods also go into a list of their own with the kind of their trees
static func _add_tagged(result: Dictionary, tags: Dictionary, outer: Array, inner: Array, rect: Rect2):
	var list = result[kind_of(tags)]
	var first = list.size()
	_add(list, outer, inner, rect)
	var trees = Woods.kind_of(tags)
	if trees != "":
		result.woods.append_array(list.slice(first).map(func(points): return { points = points, kind = trees }))

# Closes the coastline around the sea in a tile, which always lies on its right side. Pass whether the northwestern corner is in the sea for tiles that no coastline crosses
static func sea_areas(ways: Dictionary, nodes: Dictionary, rect: Rect2, is_sea: bool) -> Dictionary:
	var result = { water = [ ], islands = [ ] }
	var pieces = [ ]
	for line in _join_coast(ways):
		var points = PackedVector2Array(line.map(func(ref): return nodes[ref]))
		var parts = _cut_line(points, rect)
		if line[0] == line[-1] and parts.size() == 1 and parts[0].size() == points.size():
			points.resize(points.size()-1)
			# The y axis points down here, and islands lie on the left of their coast
			result["water" if _signed_area(points) > 0 else "islands"].append(points)
			continue
		if line[0] == line[-1] and parts.size() > 1 and parts[0][0] == parts[-1][-1]:
			parts[0] = parts.pop_back()+parts[0].slice(1)
		pieces.append_array(parts)
	# Coastlines only end inside of a tile when a part of the map is missing
	pieces = pieces.filter(func(piece): return _border_place(piece[0], rect) >= 0 and _border_place(piece[-1], rect) >= 0)
	if pieces.is_empty():
		if is_sea:
			result.water.append(_square(rect))
		return result
	var length = 2*(rect.size.x+rect.size.y)
	var corners = _square(rect)
	while !pieces.is_empty():
		var ring = pieces.pop_back()
		var start = _border_place(ring[0], rect)
		while true:
			# Follows the border clockwise to the closest piece that comes in
			var place = _border_place(ring[-1], rect)
			var next = -1
			var gap = fposmod(start-place, length)
			for i in range(pieces.size()):
				var distance = fposmod(_border_place(pieces[i][0], rect)-place, length)
				if distance < gap:
					gap = distance
					next = i
			var passed = range(4).map(func(i): return [ fposmod(_border_place(corners[i], rect)-place, length), corners[i] ]).filter(func(corner): return corner[0] < gap)
			passed.sort_custom(func(a, b): return a[0] < b[0])
			for corner in passed:
				ring.append(corner[1])
			if next == -1:
				break
			ring.append_array(pieces.pop_at(next))
		if ring.size() > 2:
			result.water.append(ring)
	return result

# Joins ways that follow each other, and coastlines never change their direction
static func _join_coast(ways) -> Array:
	var starts = { }
	for way in ways.values():
		if way.tags.get("natural", "") == "coastline" and way.refs.size() > 1:
			starts[way.refs[0]] = way.refs
	var lines = [ ]
	var ends = { }
	for refs in starts.values():
		ends[refs[-1]] = true
	# Those without a way before them come first, and only rings are left after them
	for first in starts.keys().filter(func(ref): return !ends.has(ref))+starts.keys():
		if !starts.has(first):
			continue
		var line = starts[first].duplicate()
		starts.erase(first)
		while starts.has(line[-1]):
			var next = line[-1]
			line.append_array(starts[next].slice(1))
			starts.erase(next)
		lines.append(line)
	return lines

# Returns the parts of a line that lie inside of a rectangle
static func _cut_line(points: PackedVector2Array, rect: Rect2) -> Array:
	var parts = [ ]
	var part = PackedVector2Array()
	for i in range(points.size()-1):
		var a = points[i]
		var b = points[i+1]
		var from = 0.0
		var to = 1.0
		for axis in range(2):
			var step = b[axis]-a[axis]
			var low = rect.position[axis]-a[axis]
			var high = rect.end[axis]-a[axis]
			if step == 0:
				if low > 0 or high < 0:
					to = -1.0
			else:
				from = max(from, min(low/step, high/step))
				to = min(to, max(low/step, high/step))
		if from >= to:
			continue
		if from > 0 or part.is_empty():
			if part.size() > 1:
				parts.append(part)
			part = PackedVector2Array([ _to_border(a.lerp(b, from), rect) if from > 0 else a ])
		part.append(_to_border(a.lerp(b, to), rect) if to < 1 else b)
		if to < 1:
			parts.append(part)
			part = PackedVector2Array()
	if part.size() > 1:
		parts.append(part)
	return parts

# Moves a point onto the closest side of a rectangle
static func _to_border(point: Vector2, rect: Rect2) -> Vector2:
	var gaps = [ abs(point.x-rect.position.x), abs(point.x-rect.end.x), abs(point.y-rect.position.y), abs(point.y-rect.end.y) ]
	match gaps.find(gaps.min()):
		0: point.x = rect.position.x
		1: point.x = rect.end.x
		2: point.y = rect.position.y
		3: point.y = rect.end.y
	return point.clamp(rect.position, rect.end)

# Returns the clockwise distance along the border from the northwestern corner, or -1 for points inside
static func _border_place(point: Vector2, rect: Rect2) -> float:
	if point.y == rect.position.y:
		return point.x-rect.position.x
	if point.x == rect.end.x:
		return rect.size.x+point.y-rect.position.y
	if point.y == rect.end.y:
		return rect.size.x+rect.size.y+rect.end.x-point.x
	if point.x == rect.position.x:
		return 2*rect.size.x+rect.size.y+rect.end.y-point.y
	return -1.0

static func _signed_area(points) -> float:
	var area = 0.0
	for i in range(points.size()):
		area += points[i-1].cross(points[i])
	return 0.5*area

static func _square(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])

static func _points(refs, nodes) -> PackedVector2Array:
	var points = PackedVector2Array()
	for i in range(refs.size()-1):
		points.append(nodes[refs[i]])
	return points

static func _bounds(points) -> Rect2:
	var bounds = Rect2(points[0], Vector2.ZERO)
	for p in points:
		bounds = bounds.expand(p)
	return bounds

static func _add(list, outer: Array, inner: Array, rect: Rect2):
	var square = _square(rect)
	var holes = [ ]
	for ring in inner:
		if ring.size() > 2 and _bounds(ring).intersects(rect):
			holes.append_array(Geometry2D.intersect_polygons(ring, square))
	for ring in outer:
		if ring.size() < 3 or !_bounds(ring).intersects(rect):
			continue
		for part in Geometry2D.intersect_polygons(ring, square):
			var bounds = _bounds(part)
			for piece in Geometry.polygon_pieces(part, holes.filter(func(hole): return _bounds(hole).intersects(bounds))):
				if !Geometry2D.triangulate_polygon(piece).is_empty():
					list.append(piece)
				else:
					# Outlines that touch themselves only triangulate after they shrink a bit
					list.append_array(Geometry2D.offset_polygon(piece, -0.05).filter(func(small): return !Geometry2D.triangulate_polygon(small).is_empty()))
