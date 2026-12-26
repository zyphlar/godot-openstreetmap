extends RefCounted

# Collects the mapped parking lots and spaces of a tile, and leaves out parking inside or on top of buildings

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")

const OPEN_KINDS = [ "surface", "street_side", "lane", "layby", "on_kerb", "half_on_kerb" ]

static func build(ways: Dictionary, relations: Array, nodes: Dictionary, rect: Rect2, scale: float) -> Dictionary:
	var result = { lots = [ ], spaces = [ ] }
	for relation in relations:
		if _is_lot(relation.tags):
			var members = relation.members.filter(func(member): return ways.has(member.id))
			var outer = members.filter(func(member): return member.role != "inner").map(func(member): return ways[member.id].refs)
			var inner = members.filter(func(member): return member.role == "inner").map(func(member): return ways[member.id].refs)
			var holes = BuildingParts.assemble_rings(inner)
			for ring in BuildingParts.assemble_rings(outer):
				_add_lot(result.lots, ring, holes, relation.tags, nodes, rect, scale)
	for id in ways:
		var way = ways[id]
		if way.refs.size() < 4 or way.refs[0] != way.refs[-1]:
			continue
		if _is_lot(way.tags):
			_add_lot(result.lots, way.refs, [ ], way.tags, nodes, rect, scale)
		elif way.tags.get("amenity", "") == "parking_space" and _is_outside(way.tags):
			var points = _ring(way.refs, nodes, scale)
			if points.size() > 2 and rect.has_point(_center(points)):
				result.spaces.append({ points = points, disabled = way.tags.get("parking_space", "") == "disabled" or way.tags.get("wheelchair", "") == "designated" })
	return result

static func _is_outside(tags) -> bool:
	return tags.get("location", "") != "underground" and tags.get("indoor", "no") == "no" and int(tags.get("layer", "0")) >= 0

static func _is_lot(tags) -> bool:
	return tags.get("amenity", "") == "parking" and tags.get("parking", "surface") in OPEN_KINDS and tags.get("building", "no") == "no" and !tags.has("building:part") and _is_outside(tags)

static func _ring(refs, nodes, scale) -> PackedVector2Array:
	var points = PackedVector2Array()
	for p in BuildingParts.simplify_ring(refs, nodes, scale):
		points.append(p*scale)
	return points

static func _center(points) -> Vector2:
	var sum = Vector2.ZERO
	for p in points:
		sum += p
	return sum/points.size()

# Every tile draws its own area, and the tile of the first node also covers tiles that don't know the lot
static func _add_lot(lots, refs, hole_refs, tags, nodes, rect, scale):
	var polygon = _ring(refs, nodes, scale)
	if polygon.size() < 3 or Geometry.polygon_has_problems(polygon) > 0:
		return
	var holes = hole_refs.map(func(hole): return _ring(hole, nodes, scale)).filter(func(hole): return hole.size() > 2)
	var size = rect.size.x
	var known = { }
	for ref in refs:
		known[RoadNetwork._tile_of(nodes[ref], size)] = true
	var first = RoadNetwork._tile_of(nodes[refs[0]], size)
	var bounds = Rect2(polygon[0], Vector2.ZERO)
	for p in polygon:
		bounds = bounds.expand(p)
	var from = RoadNetwork._tile_of(bounds.position, size)
	var to = RoadNetwork._tile_of(bounds.end, size)
	var pieces = [ ]
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			var tile = Vector2i(x, y)
			if tile != Vector2i.ZERO and (known.has(tile) or first != Vector2i.ZERO):
				continue
			var corner = size*Vector2(tile)
			var square = PackedVector2Array([ corner, corner+Vector2(size, 0), corner+Vector2(size, size), corner+Vector2(0, size) ])
			for part in Geometry2D.intersect_polygons(polygon, square):
				pieces.append_array(Geometry.polygon_pieces(part, holes))
	if !pieces.is_empty():
		lots.append({ pieces = pieces, surface = RoadNetwork.surface_of(tags, "") })
