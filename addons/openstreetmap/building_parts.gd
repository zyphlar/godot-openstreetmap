extends RefCounted

# Turns the buildings and building parts of a tile into walls and roofs, measured in tile units

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Roofs = preload("res://addons/openstreetmap/thirdparty/osm2world/roofs.gd")
const Kinds = preload("res://addons/openstreetmap/building_kinds.gd")
const Landmarks = preload("res://addons/openstreetmap/landmarks.gd")

# Houses without a mapped roof get one of these grays, and a height for every meter from the eave to the ridge
const HOUSE_ROOFS = [ "#6a6b6c", "#5b5c5e", "#77787a", "#625f5c", "#808285" ]
const HOUSE_RISE = 0.45
const MAX_HOUSE_RISE = 4.5
# Untagged small buildings get this roof slope
const HOUSE_SLOPE = 0.45
const HOUSE_LEVELS = 4
# Towers get extended down to the roof below them when the gap is smaller than this many meters
const MAX_GAP = 6.0
# These roof materials don't look right with tiles
const SMOOTH_MATERIALS = [ "metal", "copper", "glass", "concrete", "tar_paper", "plants", "grass", "stone", "marble", "gravel", "plastic", "asphalt" ]
# Buildings smaller than this stand on the road below them, in square meters, unless it's a bridge this many meters above the ground
const ON_ROAD_AREA = 60.0
const MAX_ON_ROAD = 4.0
# Supports belong to a road this close to them. Those below it leave room for the deck, and pylons beside it rise this far above it. All are in meters
const SUPPORT_REACH = 12.0
const SUPPORT_GAP = 0.9
const PYLON_HEIGHT = 6.0
# Roofs higher than this stay open below, in meters
const OPEN_HEIGHT = 2.0

# Literal buildings get one level and a flat roof where OSM has no tags, and the color callable takes tags, either building or roof, and a kind with a seed.
static func build(ways: Dictionary, relations: Array, nodes: Dictionary, rect: Rect2, scale: float, literal: bool, pitched_houses: bool, get_color: Callable, terrain = null, decks = null, node_tags = { }) -> Array:
	var outlines = [ ]
	var parts = [ ]
	_collect(ways, relations, nodes, scale, outlines, parts)
	var tile = Rect2(rect.position/scale, rect.size/scale)
	if decks != null:
		outlines = outlines.filter(func(outline): return _fit_to_road(outline, decks, terrain, scale))
	for part in parts:
		part.building = null
		for outline in outlines:
			if outline.bounds.intersects(part.bounds) and _overlap(part, outline) > 0.5*part.area:
				part.building = outline
				outline.parts.append(part)
				break
	Landmarks.add_towers(outlines, ways, nodes, node_tags, scale)
	Landmarks.prepare(outlines, ways, nodes, node_tags, scale, pitched_houses)
	var result = [ ]
	for outline in outlines:
		var first = result.size()
		if pitched_houses and outline.parts.is_empty() and outline.holes.is_empty():
			outline.tags = _with_house_roof(outline.tags, outline.outer)
		if outline.parts.is_empty():
			if tile.has_point(outline.center):
				if !outline.get("is_replaced", false):
					_add(result, outline.outer, outline.holes, outline.tags, { }, true, scale, literal, get_color)
					if outline.has("landmark"):
						result[-1].landmark = outline.landmark
				for extra in outline.get("extras", [ ]):
					_add(result, extra.outer, [ ], extra.tags, { }, false, scale, literal, get_color)
					if extra.get("has_same_walls", false):
						result[-1].wall_color = result[first].wall_color
		elif _has_ground_parts(outline, literal):
			_add_remainder(result, outline, tile, scale, literal, get_color)
		elif tile.has_point(outline.center):
			_add(result, outline.outer, outline.holes, _tags_below_parts(outline, literal), { }, true, scale, literal, get_color)
		_set_base(result, first, outline, scale, terrain)
	for part in parts:
		# Every tile adds the parts that it holds the center of, even when the building spans several tiles
		if tile.has_point(part.center):
			_add(result, part.outer, part.holes, part.tags, part.building.tags if part.building != null else { }, false, scale, literal, get_color)
			if part.has("landmark"):
				result[-1].landmark = part.landmark
			_set_base(result, result.size()-1, part.building if part.building != null else part, scale, terrain)
			if part.building != null and part.tags.has("building:min_level") and !part.tags.has("min_height"):
				_close_gap(result[-1], part, scale, literal, get_color)
	return result

# Adds what stands below canopies once the roads are known
static func furnish(buildings: Array, network: Dictionary, scale: float, literal: bool, get_color: Callable, terrain):
	for item in Landmarks.furnish(buildings, network, scale):
		var part = item[1]
		_add(buildings, part.outer, [ ], part.tags, { }, false, scale, literal, get_color)
		if terrain != null:
			var added = buildings[-1]
			added.base = item[0].base
			added.foundation = 0.0
			for p in added.points if added.bottom < 0.5*scale else [ ]:
				added.foundation = max(added.foundation, added.base-terrain.ground_at(p)+0.05*scale)

# All parts of a building start at the same height, and a foundation below them reaches the ground on a slope
static func _set_base(result: Array, first: int, outline, scale: float, terrain):
	if terrain == null or first >= result.size():
		return
	var total = 0.0
	for p in outline.outer:
		total += terrain.ground_at(p*scale)
	for building in result.slice(first):
		building.base = max(total/outline.outer.size(), outline.get("lowest_base", -INF))
		building.foundation = 0.0
		if building.bottom < 0.5*scale:
			for p in building.points:
				building.foundation = max(building.foundation, building.base-terrain.ground_at(p)+0.2*scale)

# Puts buildings such as toll booths on top of the road below them, and lets bridge supports without a height end at the deck. Returns false when nothing of a support is left
static func _fit_to_road(outline, decks, terrain, scale: float) -> bool:
	if outline.area < ON_ROAD_AREA or "toll_booth" in [ outline.tags.get("barrier", ""), outline.tags.get("building", "") ]:
		var road = decks.near(outline.center*scale, 0.0)
		if terrain != null and road != null and road.height-terrain.ground_at(outline.center*scale) < MAX_ON_ROAD*scale:
			outline.lowest_base = road.height
		return true
	if !outline.tags.has("bridge:support") or Heights.has_height(outline.tags, { }) or outline.tags.has("building:levels"):
		return true
	var tops = [ ]
	var is_below = false
	var ground = 0.0
	for p in outline.outer:
		ground += terrain.ground_at(p*scale)/outline.outer.size() if terrain != null else 0.0
	for p in Array(outline.outer)+[ outline.center ]:
		var road = decks.near(p*scale, SUPPORT_REACH*scale)
		if road != null:
			tops.append(road.height)
			is_below = is_below or road.gap < 0
	if tops.is_empty():
		return true
	var height = (tops.min()-ground)/scale+(-SUPPORT_GAP if is_below else PYLON_HEIGHT)
	outline.tags = outline.tags.merged({ height = str(height) })
	return height > 1.0

# Adds the tags of a gray pitched roof to houses that have none, and mapped tags always win
static func _with_house_roof(tags: Dictionary, outer: PackedVector2Array) -> Dictionary:
	if Kinds.TYPES.get(tags.get("building", "")) != Kinds.HOUSE or [ "roof:shape", "building:roof:shape", "roof:levels" ].any(func(key): return tags.has(key)):
		return tags
	var heights = _plain_heights(tags, { }, true)
	if heights.rows >= HOUSE_LEVELS:
		return tags
	var rise = min(0.5*HOUSE_RISE*_narrow_size(outer), MAX_HOUSE_RISE)
	if tags.has("height"):
		rise = min(rise, 0.4*heights.eave)
	var result = tags.duplicate()
	result["roof:shape"] = "gabled" if outer.size() == 4 else "hipped"
	if !tags.has("roof:height"):
		result["roof:height"] = str(rise)
	if !tags.has("roof:colour") and !tags.has("roof:material"):
		result["roof:colour"] = HOUSE_ROOFS[posmod(hash(Vector2i((outer[0]*10.0).round())), HOUSE_ROOFS.size())]
		result["roof:material"] = "asphalt_shingle"
	return result

# Heights of a part or outline when its roof shape doesn't matter
static func _plain_heights(tags, building_tags, literal) -> Dictionary:
	return Heights.resolve(tags, building_tags, "flat", 10.0, 0.0, 1 if literal else 3)

# Tells whether a part only stands on posts
static func is_open_roof(tags: Dictionary) -> bool:
	return Heights.building_type(tags) in Heights.WALLLESS

static func _has_ground_parts(outline, literal) -> bool:
	return outline.parts.any(func(part): return _plain_heights(part.tags, outline.tags, literal).bottom < 0.5)

static func _highest_part(outline, literal) -> float:
	return outline.parts.map(func(part): return _plain_heights(part.tags, outline.tags, literal).eave).max()

# Mappers may give a building the height of its highest part, and then its own height is where the raised parts start
static func _tags_below_parts(outline, literal) -> Dictionary:
	if Heights.has_height(outline.tags, { }) and _plain_heights(outline.tags, { }, literal).eave < _highest_part(outline, literal)-0.1:
		return outline.tags
	var tags = outline.tags.duplicate()
	for key in [ "building:levels", "building:height", "est_height" ]:
		tags.erase(key)
	tags.height = str(outline.parts.map(func(part): return _plain_heights(part.tags, outline.tags, literal).bottom).min())
	return tags

# Extends a tower down to the roof it stands on, because levels only tell roughly where that is
static func _close_gap(tower, part, scale, literal, get_color):
	var building = part.building
	var below = [ ]
	if _has_ground_parts(building, literal):
		_add_remainder(below, building, building.bounds.grow(1.0), scale, literal, get_color)
	else:
		_add(below, building.outer, building.holes, _tags_below_parts(building, literal), { }, true, scale, literal, get_color)
	for other in building.parts:
		if other != part and other.bounds.intersects(part.bounds):
			_add(below, other.outer, other.holes, other.tags, building.tags, false, scale, literal, get_color)
	var lowest = tower.bottom
	for p in tower.points:
		var support = -1.0
		for candidate in below:
			var height = roof_height(candidate.roof_vertices, p)
			if height <= tower.bottom:
				support = max(support, height)
		if support >= 0:
			lowest = min(lowest, support)
	var gap = tower.bottom-lowest
	if gap > 0 and gap < MAX_GAP*scale:
		tower.rows += gap/(Heights.LEVEL_HEIGHT*scale)
		tower.bottom = lowest

# Returns the height of a roof above a point, or a negative number outside of it
static func roof_height(vertices: PackedVector3Array, point: Vector2) -> float:
	var highest = -1.0
	for i in range(0, vertices.size(), 3):
		var a = Vector2(vertices[i].x, vertices[i].z)
		var b = Vector2(vertices[i+1].x, vertices[i+1].z)-a
		var c = Vector2(vertices[i+2].x, vertices[i+2].z)-a
		var area = b.cross(c)
		if abs(area) < 0.0001:
			continue
		var u = (point-a).cross(c)/area
		var v = b.cross(point-a)/area
		if u > -0.001 and v > -0.001 and u+v < 1.001:
			highest = max(highest, vertices[i].y+u*(vertices[i+1].y-vertices[i].y)+v*(vertices[i+2].y-vertices[i].y))
	return highest

static func _is_tagged(tags: Dictionary, key: String) -> bool:
	return tags.get(key, "no") != "no" and tags.get("location", "") != "underground"

static func _collect(ways, relations, nodes, scale, outlines, parts):
	var claimed = { }
	for relation in relations:
		var outer = [ ]
		var inner = [ ]
		var tags = relation.tags
		for member in relation.members:
			if ways.has(member.id):
				if member.role == "inner":
					inner.append(ways[member.id].refs)
				else:
					outer.append(ways[member.id].refs)
					# Old style multipolygons keep the building tags on the outer way
					if !tags.has("building") and !tags.has("building:part") and _is_tagged(ways[member.id].tags, "building"):
						tags = ways[member.id].tags
		for list in [ [ "building", outlines ], [ "building:part", parts ] ]:
			if !_is_tagged(tags, list[0]):
				continue
			var rings = assemble_rings(outer)
			if rings.is_empty():
				continue
			for member in relation.members:
				if member.role != "inner":
					claimed[member.id+list[0]] = true
			var holes = [ ]
			for ring in assemble_rings(inner):
				holes.append(simplify_ring(ring, nodes, scale))
			for ring in rings:
				var polygon = simplify_ring(ring, nodes, scale)
				_add_footprint(list[1], polygon, holes.filter(func(hole): return hole.size() > 2 and polygon.size() > 2 and Geometry2D.is_point_in_polygon(Roofs.centroid(hole), polygon)), tags)
	for id in ways:
		var way = ways[id]
		for list in [ [ "building", outlines ], [ "building:part", parts ] ]:
			if _is_tagged(way.tags, list[0]) and !claimed.has(id+list[0]) and way.refs.size() > 3 and way.refs[0] == way.refs[-1]:
				_add_footprint(list[1], simplify_ring(way.refs, nodes, scale), [ ], way.tags)

# Joins ways end to end into closed rings of node ids. Rings with members missing from this tile stay out or get a straight side
static func assemble_rings(way_refs: Array, closes_open_ones: bool = false) -> Array:
	var rings = [ ]
	var remaining = way_refs.filter(func(refs): return refs.size() > 1)
	while !remaining.is_empty():
		var ring = remaining.pop_back().duplicate()
		var extended = true
		var is_turned = !closes_open_ones
		while ring[0] != ring[-1] and (extended or !is_turned):
			if !extended:
				ring.reverse()
				is_turned = true
			extended = false
			for i in range(remaining.size()):
				var refs = remaining[i].duplicate()
				if refs[-1] == ring[-1]:
					refs.reverse()
				if refs[0] == ring[-1]:
					ring.append_array(refs.slice(1))
					remaining.remove_at(i)
					extended = true
					break
		if closes_open_ones and ring[0] != ring[-1]:
			ring.append(ring[0])
		if ring[0] == ring[-1] and ring.size() > 3:
			rings.append(ring)
	return rings

# Returns the ring in meters without points that sit on a straight wall
static func simplify_ring(refs: Array, nodes: Dictionary, scale: float) -> PackedVector2Array:
	var points = PackedVector2Array()
	for i in range(refs.size()-1):
		var p = nodes[refs[i]]/scale
		if points.is_empty() or p.distance_to(points[-1]) > 0.1:
			points.append(p)
	if points.size() > 1 and points[0].distance_to(points[-1]) < 0.1:
		points.remove_at(points.size()-1)
	var i = 0
	while i < points.size() and points.size() > 3:
		var before = points[i]-points[i-1]
		var after = points[(i+1)%points.size()]-points[i]
		if abs(before.angle_to(after)) < 0.02:
			points.remove_at(i)
		else:
			i += 1
	return points

static func _add_footprint(list, polygon, holes, tags):
	if polygon.size() < 3 or Geometry.polygon_has_problems(polygon) > 0:
		return
	var area = abs(Geometry.polygon_area(polygon))
	# Outer rings and holes wind in opposite ways and their walls face outside and into the courtyard
	if Geometry.polygon_area(polygon) > 0:
		polygon.reverse()
	for hole in holes:
		area -= abs(Geometry.polygon_area(hole))
		if Geometry.polygon_area(hole) < 0:
			hole.reverse()
	var bounds = Rect2(polygon[0], Vector2.ZERO)
	for p in polygon:
		bounds = bounds.expand(p)
	list.append({ outer = polygon, holes = holes, tags = tags, area = max(area, 0.01), bounds = bounds, center = Roofs.centroid(polygon), parts = [ ] })

static func _overlap(part, outline) -> float:
	var area = 0.0
	for piece in Geometry2D.intersect_polygons(part.outer, outline.outer):
		area += abs(Geometry.polygon_area(piece))
	return area

# Fills what the parts of a building leave open, as mappers often add parts to only some of it
static func _add_remainder(result, outline, tile, scale, literal, get_color):
	var corners = PackedVector2Array([ tile.position, Vector2(tile.position.x, tile.end.y), tile.end, Vector2(tile.end.x, tile.position.y) ])
	var polygons = Geometry2D.intersect_polygons(outline.outer, corners)
	var total = 0.0
	for polygon in polygons:
		total += abs(Geometry.polygon_area(polygon))
	var lowest = INF
	var cutters = outline.holes.duplicate()
	for part in outline.parts:
		var heights = _plain_heights(part.tags, outline.tags, literal)
		if heights.bottom < 0.5:
			cutters.append_array(Geometry2D.offset_polygon(part.outer, 0.05))
			lowest = min(lowest, heights.eave)
		elif is_open_roof(part.tags) and heights.bottom > OPEN_HEIGHT:
			# People, cars and trains use the space below
			cutters.append_array(Geometry2D.offset_polygon(part.outer, 0.05))
	var holes = [ ]
	for cutter in cutters:
		var remaining = [ ]
		for polygon in polygons:
			for piece in Geometry2D.clip_polygons(polygon, cutter):
				if Geometry2D.is_polygon_clockwise(piece):
					holes.append(piece)
				else:
					remaining.append(piece)
		polygons = remaining
	# Holes in the middle of a polygon have to be cut again because clipping only knows outer rings
	var pieces = [ ]
	for polygon in polygons:
		var inside = holes.filter(func(hole): return Geometry2D.is_point_in_polygon(Roofs.centroid(hole), polygon))
		pieces.append_array(Geometry.polygon_pieces(polygon, inside))
	pieces = pieces.filter(func(piece): return abs(Geometry.polygon_area(piece)) > 1.0)
	var open = 0.0
	for piece in pieces:
		open += abs(Geometry.polygon_area(piece))
	if open < 0.1*total:
		return
	var tags = outline.tags.duplicate()
	for key in [ "roof:shape", "building:roof:shape", "roof:height", "roof:levels", "min_height", "building:min_level" ]:
		tags.erase(key)
	# The height of a building may be that of its highest part, and that says nothing about the rest of it
	var is_mapped = Heights.has_height(tags, { }) and _plain_heights(tags, { }, literal).eave < _highest_part(outline, literal)-0.1
	if !(literal and is_mapped):
		for key in [ "building:levels", "height", "building:height", "est_height" ]:
			tags.erase(key)
		if !literal:
			tags.height = str(lowest)
	for piece in pieces:
		if Geometry.polygon_area(piece) > 0:
			piece.reverse()
		_add(result, piece, [ ], tags, { }, false, scale, literal, get_color)

static func _add(result, outer, holes, own_tags, building_tags, is_whole, scale, literal, get_color):
	var tags = own_tags.merged(building_tags)
	var area = abs(Geometry.polygon_area(outer))
	var size = _narrow_size(outer)
	var default_levels = 1 if literal else max(1, int(0.75*sqrt(sqrt(area*scale*scale))))
	var shape = tags.get("roof:shape", tags.get("building:roof:shape", ""))
	var slope = 0.0
	if shape == "" and !literal and is_whole and holes.is_empty() and !(Heights.building_type(tags) in Heights.SINGLE_LEVEL):
		var levels = tags.get("building:levels", "")
		if (int(levels) if levels.is_valid_float() else default_levels) < HOUSE_LEVELS and !tags.has("height"):
			shape = "hipped"
			slope = HOUSE_SLOPE
	if !Roofs.is_supported(shape) or (!holes.is_empty() and shape in [ "hipped", "pyramidal", "dome", "onion", "cone" ]):
		shape = "flat"
	var ridge = Roofs.find_ridge(shape, outer, tags) if shape in Roofs.RIDGE_SHAPES else null
	if shape in Roofs.RIDGE_SHAPES and ridge == null:
		shape = "flat"
	var kind = Kinds.kind_of(tags, Heights.building_type(tags))
	# The parts of a building share their color
	var seed = hash(Vector2i((outer[0]*10.0).round())) if is_whole else hash(str(tags.get("name", ""))+str(tags.get("addr:housenumber", "")))
	var pieces = Geometry.polygon_pieces(outer, holes)
	var heights = Heights.resolve(own_tags, building_tags, shape, size, Roofs.rise_from_angle(shape, outer, tags, ridge), default_levels)
	var planes = [ ]
	var roof = null
	if shape == "hipped":
		# Exact right angles confuse the skeleton, and moving points by a few centimeters avoids that
		var ring = PackedVector2Array()
		for p in outer:
			ring.append(p+0.05*Vector2(randf(), randf()))
		roof = Roofs.skeleton_mesh(ring, 0.0 if slope > 0 else heights.rise, slope)
		if roof != null and slope > 0:
			# The usual slope decides about the ridge, and the walls keep their height
			heights.rise = roof.rise
	if roof == null and shape == "pyramidal":
		roof = Roofs.pyramid_mesh(outer, heights.rise)
	elif roof == null and shape in [ "dome", "onion", "cone" ]:
		roof = Roofs.spindle_mesh(shape, outer, heights.rise)
	if roof == null:
		if slope > 0:
			shape = "flat"
			heights.eave += heights.rise
			heights.rise = 0.0
		planes = [ Vector3.ZERO ] if shape == "flat" else Roofs.planes(shape, outer, tags, ridge, heights.rise)
		roof = Roofs.plane_mesh(planes, pieces)
	var walls = [ ]
	for ring in [ outer ]+holes:
		var points = Roofs.split_ring(planes, ring)
		var tops = PackedFloat32Array()
		for p in points:
			tops.append((heights.eave+Roofs.height_at(planes, p))*scale)
		walls.append({ points = _scaled(points, scale), tops = tops })
	var vertices = roof.vertices
	for i in range(vertices.size()):
		vertices[i] = (vertices[i]+Vector3(0, heights.eave, 0))*scale
	result.append({
		points = _scaled(outer, scale),
		holes = holes.map(func(hole): return _scaled(hole, scale)),
		pieces = pieces.map(func(piece): return _scaled(piece, scale)),
		walls = walls,
		bottom = heights.bottom*scale,
		eave = heights.eave*scale,
		rows = heights.rows,
		has_windows = heights.has_windows and !tags.has("bridge:support") and tags.get("man_made", "") != "tower",
		kind = kind,
		roof_vertices = vertices,
		roof_normals = roof.normals,
		has_tiles = !(shape in [ "flat", "dome", "onion", "cone", "round" ]) and !(tags.get("roof:material", "") in SMOOTH_MATERIALS),
		wall_color = get_color.call(tags, "building", kind, seed),
		roof_color = get_color.call(tags, "roof"),
	})

static func _scaled(points: PackedVector2Array, scale: float) -> PackedVector2Array:
	var result = PackedVector2Array()
	for p in points:
		result.append(p*scale)
	return result

static func _narrow_size(polygon) -> float:
	var direction = Roofs.longest_direction(polygon)
	var across = Roofs.extent(polygon, direction.orthogonal())
	return across.y-across.x
