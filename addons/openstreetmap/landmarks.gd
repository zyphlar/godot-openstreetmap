extends RefCounted

# Makes churches, gas stations, hospitals, stations and control towers easy to recognize where OSM says little about their shape
# Call prepare before the buildings of a tile get their walls, and furnish after its roads are known. All parts are outlines in meters with OSM tags

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Roofs = preload("res://addons/openstreetmap/thirdparty/osm2world/roofs.gd")
const Kinds = preload("res://addons/openstreetmap/building_kinds.gd")
const Barriers = preload("res://addons/openstreetmap/barriers.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")

# Churches climb this far for every meter from the eave to the ridge, and higher buildings than this keep a flat roof
const CHURCH_RISE = 0.75
const MAX_CHURCH_RISE = 8.0
const CHURCH_LEVELS = 4
const CHURCH_ROOFS = [ "#4d5157", "#5a5148", "#5d6166", "#6b4a40" ]
# These communities build plain meeting houses
const WITHOUT_STEEPLE = [ "quaker", "jehovahs_witness", "salvation_army", "church_of_christ_scientist", "christian_science", "brethren", "mennonite" ]
# Below the canopy and its edge are the usual heights where OSM has none
const CANOPY_HEIGHT = 5.5
const CANOPY_EDGE = 0.9
# Pumps and posts keep these distances from each other
const PUMP_SPACING = 7.0
const ROW_SPACING = 7.5
const POST_SPACING = 8.0
const MAX_POSTS = 16
# Distance from the middle of a track, in meters
const TRACK_ROOM = 2.4
const PATH_ROOM = 1.0
# Pumps move by one of these when a road is in the way
const SHIFTS = [ Vector2(0, 0), Vector2(0, 1.5), Vector2(0, -1.5), Vector2(0, 3), Vector2(0, -3), Vector2(2.5, 0), Vector2(-2.5, 0), Vector2(2.5, 2), Vector2(-2.5, 2), Vector2(2.5, -2), Vector2(-2.5, -2) ]
const PAVED_AROUND = 6.0
const WIDEST_AISLE = 7.0
const AISLE_ROOM = 2.0
# A building this close to the pumps is the store when OSM only says that it's a building
const STORE_REACH = 45.0
const STORE_SIZES = Vector2(30, 700)
# Main color of the canopy and color of the name on it
const BRANDS = {
	"shell": [ "#f3c613", "#c8201c" ], "chevron": [ "#f2f2f0", "#1c4f91" ], "texaco": [ "#24262a", "#d8302a" ], "arco": [ "#1b4fa0", "#f2f2f0" ], "76": [ "#e2571e", "#f2f2f0" ], "bp": [ "#1c8a3c", "#f5e64a" ],
	"exxon": [ "#f2f2f0", "#cf2027" ], "mobil": [ "#f2f2f0", "#1c4595" ], "esso": [ "#f2f2f0", "#cf2027" ], "aral": [ "#1470bd", "#f2f2f0" ], "total": [ "#f2f2f0", "#d5222b" ], "7-eleven": [ "#f2f2f0", "#1b7a48" ],
	"circle k": [ "#cf2a28", "#f2f2f0" ], "space age": [ "#24407c", "#f2f2f0" ], "costco": [ "#f2f2f0", "#d0222b" ], "safeway": [ "#f2f2f0", "#cc2229" ], "fred meyer": [ "#f2f2f0", "#26418e" ], "sinclair": [ "#2d8a49", "#f2f2f0" ],
}
const PLAIN_BRAND = [ "#b9322b", "#f2f2f0" ]
const TOWER_HEIGHT = 30.0
const TOWER_TYPES = [ "airport_control", "control", "aircraft_control" ]
const PLATES = { Kinds.HOSPITAL: "#1d4f91", Kinds.STATION: "#23303c", Kinds.TERMINAL: "#23303c" }

static func is_control_tower(tags: Dictionary) -> bool:
	return "control_tower" in [ tags.get("aeroway", ""), tags.get("building", "") ] or tags.get("service", "") == "aircraft_control" or tags.get("tower:type", "") in TOWER_TYPES

# Changes the tags of outlines, and gives them extra parts and a landmark that furnish reads
static func prepare(outlines: Array, ways: Dictionary, nodes: Dictionary, node_tags: Dictionary, scale: float, pitched_churches: bool):
	var stations = _find_fuel(ways, nodes, node_tags, scale)
	var roads = [ ]
	for id in ways:
		if ways[id].tags.get("highway", "") in [ "primary", "secondary", "tertiary", "residential", "unclassified", "living_street" ]:
			roads.append(Array(ways[id].refs).filter(func(ref): return nodes.has(ref)).map(func(ref): return nodes[ref]/scale))
	var canopies = [ ]
	for outline in outlines:
		var tags = outline.tags
		var type = Heights.building_type(tags)
		for part in outline.parts:
			if Heights.building_type(part.tags) in Heights.WALLLESS and !part.has("landmark"):
				part.landmark = { kind = "roof" }
		if is_control_tower(tags) and outline.parts.is_empty():
			_make_tower(outline)
		elif type == "roof" and outline.parts.is_empty():
			var station = tags if tags.get("amenity", "") == "fuel" else null
			var station_area = PackedVector2Array()
			for candidate in stations if station == null else [ ]:
				if candidate.polygon.is_empty() and candidate.position.distance_to(outline.center) < 12.0 or Geometry2D.is_point_in_polygon(outline.center, candidate.polygon):
					station = candidate.tags
					station_area = candidate.polygon
			if station != null and outline.area > 25.0:
				_make_canopy(outline, station, station_area)
				canopies.append(outline)
			else:
				outline.landmark = { kind = "roof" }
		elif type == "carport" and outline.parts.is_empty():
			outline.landmark = { kind = "roof" }
		elif type == "yes" and tags.get("aeroway", "") == "hangar":
			outline.tags = tags.merged({ building = "hangar" }, true)
		elif Kinds.kind_of(tags, type) == Kinds.CHURCH:
			if pitched_churches:
				_make_church(outline, roads, outlines)
		elif PLATES.has(Kinds.kind_of(tags, type)):
			outline.landmark = { kind = "named", name = _short_name(tags), plate = PLATES[Kinds.kind_of(tags, type)], symbol = "" }
			if Kinds.kind_of(tags, type) == Kinds.STATION:
				outline.landmark.symbol = "clock"
			elif tags.get("building", "") == "hospital" or tags.get("amenity", "") == "hospital":
				outline.landmark.symbol = "H"
			if !outline.parts.is_empty():
				var largest = outline.parts.reduce(func(a, b): return b if b.area > a.area else a)
				largest.landmark = outline.landmark
	for canopy in canopies:
		var store = null
		for outline in outlines:
			var distance = outline.center.distance_to(canopy.center)
			if outline.tags.get("building", "") == "yes" and outline.parts.is_empty() and outline.area > STORE_SIZES.x and outline.area < STORE_SIZES.y and Kinds.kind_of(outline.tags, "yes") == Kinds.PLAIN:
				if distance < STORE_REACH and (store == null or distance < store.center.distance_to(canopy.center)):
					store = outline
		if store != null:
			store.tags = store.tags.merged({ building = "retail" }, true)

# Control towers without a building of their own become outlines
static func add_towers(outlines: Array, ways: Dictionary, nodes: Dictionary, node_tags: Dictionary, scale: float):
	var places = [ ]
	for id in node_tags:
		if is_control_tower(node_tags[id]) and nodes.has(id):
			places.append([ nodes[id]/scale, node_tags[id] ])
	for id in ways:
		if is_control_tower(ways[id].tags) and !ways[id].tags.has("building"):
			var points = PackedVector2Array(Array(ways[id].refs.slice(1)).filter(func(ref): return nodes.has(ref)).map(func(ref): return nodes[ref]/scale))
			if points.size() > 2:
				places.append([ Roofs.centroid(points), ways[id].tags ])
	for place in places:
		var ring = _ring(place[0], 4.0, 8)
		outlines.append({ outer = ring, holes = [ ], tags = place[1], area = 45.0, bounds = Rect2(place[0]-4.0*Vector2.ONE, 8.0*Vector2.ONE), center = place[0], parts = [ ] })

static func _short_name(tags: Dictionary) -> String:
	var name = tags.get("short_name", tags.get("name", ""))
	return tags.get("name", "") if name.length() < 5 else name

static func _find_fuel(ways: Dictionary, nodes: Dictionary, node_tags: Dictionary, scale: float) -> Array:
	var result = [ ]
	for id in ways:
		if ways[id].tags.get("amenity", "") == "fuel" and !ways[id].tags.has("building"):
			result.append({ position = Vector2.ZERO, polygon = PackedVector2Array(Array(ways[id].refs.slice(1)).filter(func(ref): return nodes.has(ref)).map(func(ref): return nodes[ref]/scale)), tags = ways[id].tags })
	for id in node_tags:
		if node_tags[id].get("amenity", "") == "fuel" and nodes.has(id):
			result.append({ position = nodes[id]/scale, polygon = PackedVector2Array(), tags = node_tags[id] })
	return result.filter(func(station): return station.polygon.size() != 1 and station.polygon.size() != 2)

static func _make_canopy(outline: Dictionary, station: Dictionary, station_area: PackedVector2Array):
	var brand = station.get("brand", station.get("name", station.get("operator", "")))
	var colors = PLAIN_BRAND
	for name in BRANDS:
		if brand.to_lower() == name or brand.to_lower().begins_with(name+" "):
			colors = BRANDS[name]
	var tags = outline.tags.duplicate()
	if !tags.has("height"):
		tags.erase("building:levels")
		tags.height = str(CANOPY_HEIGHT)
	if !tags.has("min_height") and Heights.parse_length(tags.height) > 3.0:
		tags.min_height = str(Heights.parse_length(tags.height)-CANOPY_EDGE)
	if !tags.has("roof:shape"):
		tags["roof:shape"] = "flat"
	if !tags.has("building:colour"):
		tags["building:colour"] = colors[0]
	if !tags.has("building:material"):
		tags["building:material"] = "plaster"
	if !tags.has("roof:colour"):
		tags["roof:colour"] = "#d8d8d4"
	outline.tags = tags
	# The ceiling below the canopy is white
	outline.extras = [ { outer = outline.outer, tags = { "building": "yes", "window": "no", "building:colour": "#eceae4", "height": tags.get("min_height", "0.3"), "min_height": str(max(0.2, Heights.parse_length(tags.get("min_height", "0.3"))-0.05)) } } ]
	outline.landmark = { kind = "fuel", area = station_area, name = brand if brand.length() < 24 else "", plate = tags["building:colour"], color = colors[1] }

static func _make_tower(outline: Dictionary):
	var across = Roofs.extent(outline.outer, Roofs.longest_direction(outline.outer).orthogonal())
	var radius = clamp(0.5*(across.y-across.x), 3.0, 5.0)
	var height = Heights.parse_length(outline.tags.get("height", ""))
	if height < 0:
		height = float(outline.tags.get("building:levels", "0"))*3.2
	height = max(height, 12.0) if height > 0 else TOWER_HEIGHT
	# Large outlines are the building at the foot of the tower
	outline.is_replaced = outline.area < 200.0
	if !outline.is_replaced:
		var tags = outline.tags.duplicate()
		for key in [ "height", "building:levels" ]:
			tags.erase(key)
		outline.tags = tags.merged({ "building": "office", "building:levels": "1" }, true)
	var part = func(size, bottom, top, colour, more = { }): return { outer = _ring(outline.center, size, 8), tags = { "building": "yes", "window": "no", "building:material": "plaster", "min_height": str(bottom), "height": str(top), "building:colour": colour, "roof:colour": "#8d9092" }.merged(more, true) }
	outline.extras = [
		part.call(0.62*radius, 0.0, height-6.0, outline.tags.get("building:colour", "#cfccc4")),
		part.call(1.05*radius, height-6.0, height-4.9, "#dedcd6"),
		part.call(radius, height-4.9, height-1.4, "#3d5560", { "building:material": "glass" }),
		part.call(1.15*radius, height-1.4, height-0.7, "#dedcd6"),
		part.call(0.12, height-0.7, height+3.5, "#b8b8b8"),
	]

static func _make_church(outline: Dictionary, roads: Array, outlines: Array):
	var tags = outline.tags
	if !outline.parts.is_empty() or !outline.holes.is_empty() or [ "roof:shape", "building:roof:shape", "roof:levels" ].any(func(key): return tags.has(key)):
		return
	var along = Roofs.longest_direction(outline.outer)
	var length = Roofs.extent(outline.outer, along)
	var across = Roofs.extent(outline.outer, along.orthogonal())
	var width = across.y-across.x
	var levels = Heights._number(tags, "building:levels")
	if levels >= CHURCH_LEVELS or width < 4.0:
		return
	var rise = min(0.5*CHURCH_RISE*width, MAX_CHURCH_RISE)
	var height = Heights.parse_length(tags.get("height", ""))
	if height > 0:
		rise = min(rise, 0.5*height)
	else:
		height = max(levels, 1.0)*Heights.LEVEL_HEIGHT+rise
	var is_simple = outline.area > 0.72*width*(length.y-length.x)
	tags = tags.duplicate()
	tags["roof:shape"] = "gabled" if is_simple else "hipped"
	if !tags.has("roof:height"):
		tags["roof:height"] = str(rise)
	if !tags.has("roof:colour") and !tags.has("roof:material"):
		tags["roof:colour"] = CHURCH_ROOFS[posmod(hash(Vector2i((outline.outer[0]*10.0).round())), CHURCH_ROOFS.size())]
		tags["roof:material"] = "asphalt_shingle"
	outline.tags = tags
	if tags.get("denomination", "") in WITHOUT_STEEPLE or outlines.any(func(other): return other != outline and other.center.distance_to(outline.center) < 40.0 and (other.tags.get("tower:type", "") == "bell_tower" or other.tags.get("building", "") in [ "bell_tower", "campanile" ])):
		return
	var size = clamp(0.28*width, 2.2, 4.6)
	var place = _steeple_place(outline, along, length, across, is_simple, size, roads)
	if place == null:
		return
	var square = func(side): return PackedVector2Array([ Vector2(-1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1) ].map(func(corner): return place+0.5*side*(corner.x*along+corner.y*along.orthogonal())))
	var top = height+0.6*size
	var tip = top+2.4*size
	var cross = { "building": "yes", "window": "no", "building:material": "plaster", "building:colour": "#e3dfd2", "roof:colour": "#e3dfd2" }
	outline.extras = [
		{ outer = square.call(size), has_same_walls = true, tags = { "building": "yes", "window": "no", "building:material": "plaster", "height": str(tip), "roof:shape": "pyramidal", "roof:height": str(tip-top), "roof:colour": tags.get("roof:colour", "#5d6166"), "roof:material": "metal" } },
		{ outer = square.call(0.14), tags = cross.merged({ "min_height": str(tip-0.3), "height": str(tip+1.5) }) },
		{ outer = PackedVector2Array([ Vector2(-0.07, -0.5), Vector2(-0.07, 0.5), Vector2(0.07, 0.5), Vector2(0.07, -0.5) ].map(func(corner): return place+corner.x*along+corner.y*along.orthogonal())), tags = cross.merged({ "min_height": str(tip+0.85), "height": str(tip+0.99) }) },
	]

# Steeples stand at the end of the ridge or beside the wall that's closest to a street
static func _steeple_place(outline: Dictionary, along: Vector2, length: Vector2, across: Vector2, is_simple: bool, size: float, roads: Array):
	var candidates = [ ]
	if is_simple:
		var side = along.orthogonal()
		var middle = outline.center.dot(side)
		for end in [ length.x+0.5*size+0.2, length.y-0.5*size-0.2 ]:
			candidates.append(end*along+middle*side)
	else:
		for i in range(outline.outer.size()):
			var a = outline.outer[i-1]
			var b = outline.outer[i]
			if a.distance_to(b) > size+1.0:
				for normal in [ (b-a).normalized().orthogonal(), -(b-a).normalized().orthogonal() ]:
					candidates.append(0.5*(a+b)+(0.5*size+0.2)*normal)
	candidates = candidates.filter(func(p): return [ Vector2(-1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1) ].all(func(corner): return Geometry2D.is_point_in_polygon(p+0.5*size*(corner.x*along+corner.y*along.orthogonal()), outline.outer)))
	var best = null
	var closest = INF
	for candidate in candidates:
		var distance = 1000.0
		for road in roads:
			for i in range(road.size()-1):
				distance = min(distance, Geometry2D.get_closest_point_to_segment(candidate, road[i], road[i+1]).distance_to(candidate))
		if distance < closest:
			closest = distance
			best = candidate
	return best

# Returns the parts below canopies with the building they belong to, and adds names on walls to the signs of the network. They stay clear of roads
static func furnish(buildings: Array, network: Dictionary, scale: float) -> Array:
	var result = [ ]
	var cell = 12.0*scale
	var grid = null
	var track_grid = null
	var solid = [ ]
	for building in buildings:
		var landmark = building.get("landmark")
		if landmark == null:
			continue
		building.erase("landmark")
		if landmark.kind == "named":
			_name_wall(building, landmark, network, scale)
			continue
		if building.bottom < 1.8*scale or building.bottom > 12.0*scale:
			continue
		if grid == null:
			grid = Network._segment_grid(network.pieces, cell)
			track_grid = Network._segment_grid(network.tracks, cell)
			solid = buildings.filter(func(other): return other.bottom < 1.0*scale)
		var bounds = Network._box(building.points)
		var beside = solid.filter(func(other): return !is_same(other, building) and bounds.intersects(Network._box(other.points)))
		# Posts and pumps leave room for trains and people, and roofs over other buildings need none there
		var is_blocked = func(p): return track_grid.get(Vector2i((p*scale/cell).floor()), [ ]).any(func(entry): return Geometry2D.get_closest_point_to_segment(p*scale, entry[0].positions[entry[1]], entry[0].positions[entry[1]+1]).distance_to(p*scale) < TRACK_ROOM*scale) or grid.get(Vector2i((p*scale/cell).floor()), [ ]).any(func(entry): return entry[0].level == 0 and Geometry2D.get_closest_point_to_segment(p*scale, entry[0].positions[entry[1]], entry[0].positions[entry[1]+1]).distance_to(p*scale) < PATH_ROOM*scale) or beside.any(func(other): return Geometry2D.is_point_in_polygon(p*scale, other.points))
		# Aisles between the pumps are mapped as roads that look wider than they are
		var is_beside_aisles = func(p, _reach): return !is_blocked.call(p) and !grid.get(Vector2i((p*scale/cell).floor()), [ ]).any(func(entry): return _is_on_aisle(entry, p*scale, scale))
		var is_free = func(p, reach): return !is_blocked.call(p) and [ Vector2.ZERO, Vector2(reach, 0), Vector2(-reach, 0), Vector2(0, reach), Vector2(0, -reach) ].all(func(offset): return !Barriers._is_on_lanes((p+offset)*scale, grid, cell, network, scale))
		var polygon = PackedVector2Array(Array(building.points).map(func(p): return p/scale))
		var parts = _pumps(polygon, building.bottom/scale, [ is_free, is_beside_aisles ]) if landmark.kind == "fuel" else _posts(polygon, building.bottom/scale, is_free)
		if parts.is_empty():
			parts = _posts(polygon, building.bottom/scale, is_beside_aisles)
		for part in parts:
			result.append([ building, part ])
		if landmark.kind == "fuel":
			_pave(polygon if landmark.area.is_empty() else landmark.area, landmark.area.is_empty(), network, scale)
			if landmark.name != "":
				_name_canopy(building, landmark, network, scale)
	return result

static func _box(center: Vector2, along: Vector2, size: Vector2, bottom: float, top: float, colour: String) -> Dictionary:
	var corners = [ Vector2(-1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1) ].map(func(corner): return center+0.5*(size.x*corner.x*along+size.y*corner.y*along.orthogonal()))
	return { outer = _wind(PackedVector2Array(corners)), tags = { "building": "yes", "window": "no", "building:material": "plaster", "min_height": str(bottom), "height": str(top), "building:colour": colour, "roof:colour": colour } }

static func _is_on_aisle(entry: Array, p: Vector2, scale: float) -> bool:
	var place = Barriers._place_on(entry, p, scale)
	if place == null or entry[0].level <= Network.PATH:
		return false
	if place.lanes.y-place.lanes.x > WIDEST_AISLE*scale:
		return place.offset > place.lanes.x and place.offset < place.lanes.y
	return abs(place.offset-0.5*(place.lanes.x+place.lanes.y)) < AISLE_ROOM*scale

# Uses the first check that leaves room for pumps
static func _pumps(polygon: PackedVector2Array, height: float, checks: Array) -> Array:
	var along = Roofs.longest_direction(polygon)
	var side = along.orthogonal()
	var length = Roofs.extent(polygon, along)
	var across = Roofs.extent(polygon, side)
	var columns = clampi(roundi((length.y-length.x)/PUMP_SPACING), 1, 6)
	var rows = clampi(roundi((across.y-across.x)/ROW_SPACING), 1, 4)
	var best = [ ]
	for attempt in range(SHIFTS.size()*checks.size()):
		if attempt == SHIFTS.size() and !best.is_empty():
			break
		var is_free = checks[attempt/SHIFTS.size()]
		var shift = SHIFTS[attempt%SHIFTS.size()]
		var places = [ ]
		for i in range(columns):
			for j in range(rows):
				var p = (lerp(length.x, length.y, (i+0.5)/columns)+shift.x)*along+(lerp(across.x, across.y, (j+0.5)/rows)+shift.y)*side
				if Geometry2D.is_point_in_polygon(p, polygon) and is_free.call(p, 1.0):
					places.append(p)
		if places.size() > best.size():
			best = places
	var result = [ ]
	for p in best:
		result.append(_box(p, along, Vector2(4.2, 1.1), 0.0, 0.16, "#c9c6be"))
		result.append(_box(p, along, Vector2(0.35, 0.35), 0.0, height, "#e4e3df"))
		for end in [ -1.25, 1.25 ]:
			result.append(_box(p+end*along, along, Vector2(0.95, 0.55), 0.0, 1.55, "#e8e8e6"))
			result.append(_box(p+end*along, along, Vector2(0.8, 0.6), 0.95, 1.4, "#22262b"))
	return result

static func _posts(polygon: PackedVector2Array, height: float, is_free: Callable) -> Array:
	var inner = polygon
	for ring in Geometry2D.offset_polygon(polygon, -0.35):
		if inner == polygon or abs(Geometry.polygon_area(ring)) > abs(Geometry.polygon_area(inner)):
			inner = ring
	var places = [ ]
	for i in range(inner.size()):
		var count = max(1, ceili(inner[i-1].distance_to(inner[i])/POST_SPACING))
		for j in range(count):
			places.append(inner[i-1].lerp(inner[i], float(j)/count))
	var result = [ ]
	var last = null
	for p in places:
		if result.size() < MAX_POSTS and (last == null or p.distance_to(last) > 1.8) and is_free.call(p, 0.4):
			result.append(_box(p, Vector2.RIGHT, Vector2(0.22, 0.22), 0.0, height, "#8b8d8e"))
			last = p
	return result

# Stations without an area of their own get concrete around the canopy
static func _pave(polygon: PackedVector2Array, needs_room: bool, network: Dictionary, scale: float):
	var size = network.tile_size
	var tile = PackedVector2Array([ Vector2.ZERO, Vector2(size, 0), Vector2(size, size), Vector2(0, size) ])
	var pieces = [ ]
	for ring in Geometry2D.offset_polygon(polygon, PAVED_AROUND) if needs_room else [ polygon ]:
		for piece in Geometry2D.intersect_polygons(PackedVector2Array(Array(ring).map(func(p): return p*scale)), tile):
			pieces.append(_wind(piece))
	if !pieces.is_empty():
		network.lots.append({ pieces = pieces, surface = "concrete" })

# Both long sides of a canopy show the brand
static func _name_canopy(building: Dictionary, landmark: Dictionary, network: Dictionary, scale: float):
	var walls = _walls(building)
	walls.sort_custom(func(a, b): return a.length > b.length)
	for wall in walls.slice(0, 2):
		if wall.length > 4.0*scale:
			network.signs.append(_wall_sign(wall, 0.5*(building.bottom+building.eave)+building.get("base", 0.0), landmark, 0.62*(building.eave-building.bottom)/scale, scale))

# The name goes on the longest wall, and walls close to a road count more
static func _name_wall(building: Dictionary, landmark: Dictionary, network: Dictionary, scale: float):
	if building.eave < 3.0*scale or landmark.name == "" and landmark.symbol == "":
		return
	var best = null
	var best_score = 0.0
	for wall in _walls(building):
		var distance = INF
		for piece in network.pieces:
			if piece.level > Network.PATH and Network._box(piece.positions).grow(60.0*scale).has_point(wall.middle):
				for i in range(piece.positions.size()-1):
					var p = Geometry2D.get_closest_point_to_segment(wall.middle, piece.positions[i], piece.positions[i+1])
					if (p-wall.middle).dot(wall.normal) > 0:
						distance = min(distance, p.distance_to(wall.middle))
		var score = min(wall.length, 40.0*scale)*(2.0 if distance < 60.0*scale else 1.0)
		if wall.length > 5.0*scale and score > best_score:
			best = wall
			best_score = score
	if best != null:
		var size = clamp(0.1*building.eave/scale, 0.55, 1.6)
		if building.eave < 5.0*scale and landmark.name != "":
			landmark.symbol = ""
		network.signs.append(_wall_sign(best, building.eave+building.get("base", 0.0)-(0.9*size+0.35)*scale, landmark, size, scale))

static func _walls(building: Dictionary) -> Array:
	var result = [ ]
	for i in range(building.points.size()):
		var a = building.points[i-1]
		var b = building.points[i]
		if a.distance_to(b) < 0.01:
			continue
		var normal = (b-a).normalized().orthogonal()
		if Geometry2D.is_point_in_polygon(0.5*(a+b)+0.05*normal, building.points):
			normal = -normal
		result.append({ middle = 0.5*(a+b), normal = normal, length = a.distance_to(b) })
	return result

# Letters are as high as size in meters, and the height is absolute
static func _wall_sign(wall: Dictionary, height: float, landmark: Dictionary, size: float, scale: float) -> Dictionary:
	return { kind = "wall", position = wall.middle+0.04*scale*wall.normal, direction = -wall.normal, height = height, name = landmark.name, size = size, room = 0.9*wall.length/scale, plate = Color(landmark.plate), color = Color(landmark.get("color", "#f2f2f0")), symbol = landmark.get("symbol", ""), has_plate = landmark.kind == "named" }

static func _ring(center: Vector2, radius: float, count: int) -> PackedVector2Array:
	return _wind(PackedVector2Array(range(count).map(func(i): return center+radius*Vector2.from_angle(TAU*(i+0.5)/count))))

# Walls face outside when the outline runs this way around
static func _wind(polygon: PackedVector2Array) -> PackedVector2Array:
	if Geometry.polygon_area(polygon) > 0:
		polygon.reverse()
	return polygon
