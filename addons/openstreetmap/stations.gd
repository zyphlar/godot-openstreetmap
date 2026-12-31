extends RefCounted

# Lets people walk through stations. Call prepare on a map before anything reads its tags, and elevation.gd and passages.gd use the tags that it leaves on paths

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")

const BUILDINGS = [ "train_station", "transportation" ]
const PATHS = [ "footway", "path", "pedestrian", "steps", "corridor" ]
# Paths inside a station get one of these as their hall tag. The first kind stays on the ground, stairs are straight, and floors get their share of the height of the tracks as the hall_share tag. Those with an on_platform tag only lead stairs to the right height, and nobody has to draw them
const GROUND = "ground"
const STAIRS = "stairs"
const FLOOR = "floor"
# Platforms closer to each other than this belong to the same station, in units
const GAP = 30.0
const ROOFED = [ "train_station", "roof", "yes" ]
const TRACK_REACH = 12.0

static func prepare(map: Dictionary):
	_add_platforms(map)
	_split_roofs(map.ways)
	_uncover_tracks(map.ways)
	_open_halls(map)

# Platforms with openings are relations, and platforms.gd only reads ways
static func _add_platforms(map: Dictionary):
	for relation in map.relations:
		if relation.tags.get("railway", "") != "platform" and relation.tags.get("public_transport", "") != "platform":
			continue
		var rings = _find_rings(relation, map.ways)
		for i in range(rings.size()):
			var id = "platform_%s_%d" % [ relation.id, i ]
			var tags = relation.tags.duplicate()
			tags.erase("type")
			tags.erase("highway")
			map.ways[id] = { id = id, refs = rings[i], tags = tags }

# Some platforms are mapped together with the roof above them
static func _split_roofs(ways: Dictionary):
	for way in ways.values():
		if way.tags.get("railway", "") == "platform" and way.tags.get("building", "") in ROOFED:
			var tags = way.tags.duplicate()
			tags.erase("building")
			var id = "platform_%s" % way.id
			ways[id] = { id = id, refs = way.refs, tags = tags }
			way.tags.building = "roof"
			way.tags.erase("railway")
			way.tags.erase("public_transport")

static func _find_rings(relation: Dictionary, ways: Dictionary) -> Array:
	return BuildingParts.assemble_rings(relation.members.filter(func(member): return member.role != "inner" and ways.has(member.id)).map(func(member): return ways[member.id].refs), true)

# Tracks below a deck are tunnels on some maps, also when they run at the height of the streets
static func _uncover_tracks(ways: Dictionary):
	for way in ways.values():
		var tags = way.tags
		if tags.has("railway") and tags.get("tunnel", "") == "yes" and tags.get("level", "") == "0" and int(tags.get("layer", "0")) >= -1 and !tags.has("location"):
			tags.tunnel = "building_passage"
			tags.erase("layer")

static func is_hall(tags: Dictionary) -> bool:
	return tags.get("building", "") in BUILDINGS or (tags.has("building") and "station" in [ tags.get("railway", ""), tags.get("public_transport", "") ])

static func _is_below(tags: Dictionary) -> bool:
	return int(tags.get("layer", "0")) < 0 or Array(tags.get("level", "0").split(";")).any(func(level): return float(level) < 0) or tags.get("location", "") == "underground"

# Paths below the ground stay hidden
static func _is_open(tags: Dictionary) -> bool:
	if !(tags.get("highway", "") in PATHS) or tags.get("area", "no") == "yes" or _is_below(tags):
		return false
	return tags.get("tunnel", "no") in [ "no", "building_passage" ] or tags.has("level") or int(tags.get("layer", "0")) > 0

static func _points(refs: Array, nodes: Dictionary) -> PackedVector2Array:
	return PackedVector2Array(refs.filter(func(ref): return nodes.has(ref)).map(func(ref): return nodes[ref]))

static func _box(points: PackedVector2Array) -> Rect2:
	var box = Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	return box

# Returns the outlines of station buildings and of others above platforms, and the areas around platforms, each with its box and its highest level and layer
static func _find_halls(map: Dictionary) -> Array:
	var outlines = [ ]
	var platforms = [ ]
	# Other buildings only count when they stand over a platform
	var others = [ ]
	for way in map.ways.values():
		var points = _points(way.refs, map.nodes)
		if points.size() < 3 or _is_below(way.tags):
			continue
		if is_hall(way.tags) and way.refs[0] == way.refs[-1]:
			outlines.append(points.slice(1))
		elif way.tags.has("building") and !(way.tags.building in ROOFED) and way.refs[0] == way.refs[-1]:
			others.append(points.slice(1))
		elif way.tags.get("railway", "") == "platform" and way.tags.get("tunnel", "no") == "no":
			platforms.append({ box = _box(points), points = points, level = float(way.tags.get("level", "0")), layer = float(way.tags.get("layer", "0")) })
	for relation in map.relations:
		if is_hall(relation.tags):
			for ring in _find_rings(relation, map.ways):
				var points = _points(ring.slice(1), map.nodes)
				if points.size() > 2:
					outlines.append(points)
	for platform in platforms:
		for points in others.filter(func(points): return platform.box.intersects(_box(points))):
			if !outlines.has(points) and Array(platform.points).any(func(p): return Geometry2D.is_point_in_polygon(p, points)):
				outlines.append(points)
	for platform in platforms:
		platform.is_raised = max(platform.level, platform.layer) > 0 or _is_beside_raised_track(platform, map)
		if platform.is_raised and max(platform.level, platform.layer) <= 0:
			platform.layer = 1.0
	# Platforms side by side make one station
	var groups = [ ]
	for platform in platforms:
		var group = [ platform ]
		var box = platform.box
		for other in groups.duplicate():
			if other.box.grow(GAP).intersects(box):
				group.append_array(other.platforms)
				box = box.merge(other.box)
				groups.erase(other)
		groups.append({ box = box, platforms = group })
	for group in groups:
		outlines.append(Geometry2D.convex_hull(PackedVector2Array(group.platforms.reduce(func(sum, platform): return sum+Array(platform.points), [ ]))))
	var halls = outlines.map(func(points): return { points = points, box = _box(points), level = 0.0, layer = 0.0 })
	for hall in halls:
		hall.platforms = [ ]
		for platform in platforms:
			if hall.box.intersects(platform.box) and platform.is_raised:
				hall.platforms.append(platform)
			if hall.box.intersects(platform.box):
				hall.level = max(hall.level, platform.level)
				hall.layer = max(hall.layer, platform.layer)
	return halls

# Not all platforms have a layer, and those take the one of their tracks
static func _is_beside_raised_track(platform: Dictionary, map: Dictionary) -> bool:
	var box = platform.box.grow(TRACK_REACH)
	for way in map.ways.values():
		if way.tags.has("railway") and int(way.tags.get("layer", "0")) > 0 and !(way.tags.railway in [ "platform", "platform_edge" ]):
			for ref in way.refs:
				if map.nodes.has(ref) and box.has_point(map.nodes[ref]) and range(platform.points.size()).any(func(i): return Geometry2D.get_closest_point_to_segment(map.nodes[ref], platform.points[i-1], platform.points[i]).distance_to(map.nodes[ref]) < TRACK_REACH):
					return true
	return false

static func _open_halls(map: Dictionary):
	var halls = _find_halls(map)
	if halls.is_empty():
		return
	# The floors that use each node, with their share of the height and zero for the ground
	var floors = { }
	for way in map.ways.values():
		var tags = way.tags
		if !_is_open(tags):
			continue
		var points = _points(way.refs, map.nodes)
		var inside = halls.filter(func(hall): return 2*Array(points).filter(func(p): return hall.box.has_point(p) and Geometry2D.is_point_in_polygon(p, hall.points)).size() >= max(points.size(), 1))
		if inside.is_empty():
			continue
		# Walkways on a platform often come without a floor
		var lies_on_platform = inside.any(func(hall): return hall.platforms.any(func(platform): return Array(points).all(func(p): return platform.box.grow(1.0).has_point(p) and (Geometry2D.is_point_in_polygon(p, platform.points) or range(platform.points.size()).any(func(i): return Geometry2D.get_closest_point_to_segment(p, platform.points[i-1], platform.points[i]).distance_to(p) < 1.0)))))
		var is_on_platform = lies_on_platform and !tags.has("indoor") and !tags.has("level") and !tags.has("layer")
		tags.erase("indoor")
		tags.erase("tunnel")
		tags.covered = "yes"
		if tags.highway == "steps":
			tags.hall = STAIRS
			continue
		if tags.highway == "corridor":
			tags.highway = "footway"
		var levels = Array(tags.get("level", "0").split(";")).map(func(level): return float(level))
		var layer = float(tags.get("layer", "0"))
		if levels.max() == 0 and layer <= 0 and !tags.has("bridge") and !is_on_platform:
			tags.hall = GROUND
			for ref in way.refs:
				floors.get_or_add(ref, { })[0.0] = true
			continue
		# Some maps only have layers, and floors above the platforms don't count
		var level_top = max(inside.map(func(hall): return hall.level).max(), 0.0)
		var layer_top = max(inside.map(func(hall): return hall.layer).max(), 0.0)
		if levels.max() > 0 and level_top == 0.0:
			level_top = layer_top
		var share = 1.0 if is_on_platform else levels.max()/level_top if levels.max() > 0 and level_top > 0 else layer/layer_top if layer > 0 and layer_top > 0 else 0.0
		if share > 0.0 and share <= 1.0:
			tags.hall = FLOOR
			tags.hall_share = str(share)
			if lies_on_platform and share == 1.0:
				tags.on_platform = "yes"
			for ref in way.refs:
				floors.get_or_add(ref, { })[share] = true
	_split_lifts(map, floors)

# Floors meet at elevators, and all but the lowest one get a node of their own there to stay level
static func _split_lifts(map: Dictionary, floors: Dictionary):
	for way in map.ways.values():
		var hall = way.tags.get("hall", "")
		if hall == STAIRS:
			# Stairs lead from the lowest floor at one end to the highest one at the other
			var ends = [ way.refs[0], way.refs[-1] ].map(func(ref): return floors.get(ref, { 0.0: true }).keys())
			var upper = 0 if ends[0].max() > ends[1].max() or (ends[0].max() == ends[1].max() and ends[0].min() > ends[1].min()) else 1
			if ends[upper].max() > ends[upper].min()+0.001 and ends[upper].max() > ends[1-upper].min()+0.001:
				way.refs[-upper] = _split(map, way.refs[-upper], ends[upper].max())
			continue
		if hall != FLOOR:
			continue
		var share = float(way.tags.hall_share)
		for i in range(way.refs.size()):
			var ref = way.refs[i]
			if floors.has(ref) and floors[ref].keys().min() < share-0.001 and map.nodes.has(ref):
				way.refs[i] = _split(map, ref, share)

static func _split(map: Dictionary, ref: String, share: float) -> String:
	var result = "%s_%.3f" % [ ref, share ]
	map.nodes[result] = map.nodes[ref]
	return result
