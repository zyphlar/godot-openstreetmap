extends RefCounted

# Collects the grass and water of a tile, cut at its borders and without the islands inside

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")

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

# Pass the outer and inner rings of downloaded relations by their id as rings
static func build(ways: Dictionary, relations: Array, nodes: Dictionary, rect: Rect2, rings: Dictionary, scale: float) -> Dictionary:
	var result = { grass = [ ], wild_grass = [ ], water = [ ] }
	for relation in relations:
		var kind = kind_of(relation.tags)
		if kind == "":
			continue
		if rings.has(relation.id):
			_add(result[kind], rings[relation.id].outer, rings[relation.id].inner, rect)
			continue
		var members = relation.members.filter(func(member): return ways.has(member.id))
		var parts = [ ]
		for is_inner in [ false, true ]:
			var refs = members.filter(func(member): return (member.role == "inner") == is_inner).map(func(member): return ways[member.id].refs)
			parts.append(BuildingParts.assemble_rings(refs).map(func(ring): return _points(ring, nodes)))
		_add(result[kind], parts[0], parts[1], rect)
	for id in ways:
		var way = ways[id]
		if way.refs.size() > 3 and way.refs[0] == way.refs[-1]:
			var kind = kind_of(way.tags)
			if kind != "":
				_add(result[kind], [ _points(way.refs, nodes) ], [ ], rect)
	_add(result.water, creek_strips(ways, nodes, rect, scale), [ ], rect)
	return result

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
	var square = PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])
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
