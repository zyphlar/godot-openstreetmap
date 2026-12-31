extends RefCounted

# Finds the places for a biplane, a jet and a helicopter at every airport. Mapped parking positions come first, then aprons, the parking lots of small airfields and the grass beside the middle of a runway

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Airfields = preload("res://addons/openstreetmap/airfields.gd")

enum { NOTHING = -1, RUNWAY, LOT, APRON, STAND }
# Tiles whose apron has the control tower win against all others
const TOWER_BONUS = 4
const TOWER_TYPES = [ "airport_control", "aircraft_control", "air_traffic_control" ]
const HALLS = [ "terminal", "hangar" ]

# These are in meters
const WING_ROOM = 8.0
const LOT_ROOM = 5.0
# The two aircraft stand at least this far apart
const SPACING = 15.0
const STEP = 9.0
const RUNWAY_DISTANCE = 11.0
# Jets have longer wings, and stand as close to the biplane as these allow
const JET_ROOM = 9.0
const JET_DISTANCES = [ 15.0, 20.0, 26.0, 34.0, 45.0, 60.0 ]
# Aircraft only stand on the parking lots of airfields that are smaller than this
const SMALL_AIRFIELD = 1500.0

# Pass the map of a tile and those of its neighbors. Only the best tile among them gets aircraft, and all of them come to the same result
static func build(map: Dictionary, neighbors: Array, size: float, scale_at: Callable) -> Array:
	var own = _find(map, size, scale_at.call(map.y))
	if own.rank == NOTHING:
		return [ ]
	for neighbor in neighbors:
		var other = _find(neighbor, size, scale_at.call(neighbor.y))
		if other.rank > own.rank or (other.rank == own.rank and hash([ neighbor.x, neighbor.y ]) > hash([ map.x, map.y ])):
			return [ ]
	_add_jet(own.places, map, size, scale_at.call(map.y))
	for i in range(own.places.size()):
		own.places[i].id = "%s/airport/%d/%d" % [ own.places[i].kind, map.x, map.y ]
	return own.places

static func _find(map: Dictionary, size: float, scale: float) -> Dictionary:
	var aeroways = map.ways.values().filter(func(way): return way.tags.has("aeroway") and way.refs.size() > 1)
	var points = map.node_tags.keys().filter(func(id): return map.node_tags[id].has("aeroway"))
	if aeroways.is_empty() and points.is_empty():
		return { rank = NOTHING, places = [ ] }
	var site = _find_site(map, size, scale)
	var bonus = TOWER_BONUS if site.tower != null else 0
	var stands = _find_stands(aeroways, points, map, site)
	if stands.size() > 1:
		return { rank = STAND+bonus, places = _pair(stands[0], stands[1]) }
	var aprons = _rings(map, func(tags): return tags.get("aeroway", "") == "apron")
	var spots = _find_spots(aprons, WING_ROOM, site)
	if spots.size() > 1:
		return { rank = APRON+bonus, places = _pair(spots[0], spots[1]) }
	var fields = aeroways.filter(func(way): return way.tags.aeroway in [ "aerodrome", "heliport" ] and way.refs.size() > 3 and way.refs[0] == way.refs[-1])
	var small_fields = fields.map(func(way): return _points(way.refs.slice(1), map.nodes)).filter(func(ring): return _extent(ring) < SMALL_AIRFIELD*scale)
	var centers = points.filter(func(id): return map.node_tags[id].aeroway == "aerodrome").map(func(id): return map.nodes[id])
	if !small_fields.is_empty() or !centers.is_empty():
		var lots = _rings(map, func(tags): return tags.get("amenity", "") == "parking" and tags.get("parking", "surface") == "surface").filter(func(ring):
			return small_fields.any(func(field): return Geometry2D.is_point_in_polygon(ring[0], field)) or centers.any(func(center): return center.distance_to(ring[0]) < 0.3*SMALL_AIRFIELD*scale))
		spots = _find_spots(lots, LOT_ROOM, site)
		if spots.size() > 1:
			return { rank = LOT, places = _pair(spots[0], spots[1]) }
	var runways = aeroways.filter(func(way): return way.tags.aeroway == "runway" and way.refs[0] != way.refs[-1])
	for way in runways:
		var places = _beside_runway(way, map.nodes, site)
		if !places.is_empty():
			return { rank = RUNWAY, places = places }
	if !runways.is_empty():
		return { rank = NOTHING, places = [ ] }
	# Small airfields are often a single point
	for center in centers:
		if site.rect.has_point(center) and _is_free(center, WING_ROOM, site):
			return { rank = RUNWAY, places = _pair({ position = center, direction = Vector2.UP }, { position = center+SPACING*scale*Vector2.RIGHT, direction = Vector2.UP }) }
	if !points.any(func(id): return map.node_tags[id].aeroway == "helipad") and !aeroways.any(func(way): return way.tags.aeroway == "helipad"):
		for field in small_fields:
			var center = _middle(field)
			if site.rect.has_point(center) and _is_free(center, WING_ROOM, site):
				return { rank = RUNWAY, places = [ { kind = "helicopter", position = center, direction = Vector2.UP } ] }
	return { rank = NOTHING, places = [ ] }

# Collects what matters for places on an airfield
static func _find_site(map: Dictionary, size: float, scale: float) -> Dictionary:
	var site = { rect = Rect2(Vector2.ZERO, size*Vector2.ONE), scale = scale, buildings = [ ], tower = null, hall = null }
	for way in map.ways.values():
		if way.refs.size() < 4 or way.refs[0] != way.refs[-1]:
			continue
		if way.tags.get("building", "no") != "no" or way.tags.get("aeroway", "") in HALLS:
			site.buildings.append(_points(way.refs.slice(1), map.nodes))
			if way.tags.get("building", "") in HALLS or way.tags.get("aeroway", "") in HALLS:
				site.hall = Airfields.center_of(way.refs.slice(1), map.nodes)
		if _is_tower(way.tags):
			site.tower = Airfields.center_of(way.refs.slice(1), map.nodes)
	for id in map.node_tags:
		if _is_tower(map.node_tags[id]):
			site.tower = map.nodes[id]
	if site.tower != null and !site.rect.has_point(site.tower):
		site.tower = null
	return site

# Adds a jet beside the biplane, on the same apron if there's room
static func _add_jet(places: Array, map: Dictionary, size: float, scale: float):
	var biplanes = places.filter(func(place): return place.kind == "biplane")
	if biplanes.is_empty():
		return
	var biplane = biplanes[0]
	var site = _find_site(map, size, scale)
	var aprons = _rings(map, func(tags): return tags.get("aeroway", "") == "apron").filter(func(ring): return Geometry2D.is_point_in_polygon(biplane.position, ring))
	var waters = _rings(map, func(tags): return tags.get("natural", "") == "water")
	var runways = map.ways.values().filter(func(way): return way.tags.get("aeroway", "") == "runway" and way.refs.size() > 1)
	for is_on_apron in [ true, false ] if !aprons.is_empty() else [ false ]:
		for distance in JET_DISTANCES:
			for i in range(16):
				# Both sides come first, and places before and behind the biplane last
				var angle = (1 if i%2 == 0 else -1)*(0.5*PI-(i/4)*PI/8*(1 if i%4 < 2 else -1))
				var place = biplane.position+distance*scale*biplane.direction.rotated(angle)
				if !site.rect.grow(-JET_ROOM*scale).has_point(place) or !_is_free(place, JET_ROOM, site) or places.any(func(other): return other.position.distance_to(place) < 0.95*SPACING*scale):
					continue
				if is_on_apron and !aprons.any(func(ring): return Geometry2D.is_point_in_polygon(place, ring)) or waters.any(func(ring): return Geometry2D.is_point_in_polygon(place, ring)):
					continue
				if runways.any(func(way): return range(way.refs.size()-1).any(func(j): return Geometry2D.get_closest_point_to_segment(place, map.nodes[way.refs[j]], map.nodes[way.refs[j+1]]).distance_to(place) < (0.5*Airfields.width_of(way.tags)+JET_ROOM)*scale)):
					continue
				places.append({ kind = "jet", position = place, direction = biplane.direction })
				return

static func _is_tower(tags: Dictionary) -> bool:
	return "control_tower" in [ tags.get("aeroway", ""), tags.get("building", "") ] or tags.get("service", "") == "aircraft_control" or tags.get("tower:type", "") in TOWER_TYPES

static func _pair(first: Dictionary, second: Dictionary) -> Array:
	return [ { kind = "biplane", position = first.position, direction = first.direction }, { kind = "helicopter", position = second.position, direction = second.direction } ]

static func _points(refs: Array, nodes: Dictionary) -> PackedVector2Array:
	return PackedVector2Array(refs.map(func(ref): return nodes[ref]))

static func _middle(ring: PackedVector2Array) -> Vector2:
	return Array(ring).reduce(func(sum, p): return sum+p, Vector2.ZERO)/ring.size()

static func _extent(ring: PackedVector2Array) -> float:
	var box = Rect2(ring[0], Vector2.ZERO)
	for p in ring:
		box = box.expand(p)
	return max(box.size.x, box.size.y)

# Returns the outlines of all areas that the callable accepts
static func _rings(map: Dictionary, accepts: Callable) -> Array:
	var result = [ ]
	for way in map.ways.values():
		if accepts.call(way.tags) and way.refs.size() > 3 and way.refs[0] == way.refs[-1]:
			result.append(_points(way.refs.slice(1), map.nodes))
	for relation in map.relations:
		if accepts.call(relation.tags):
			for ring in BuildingParts.assemble_rings(relation.members.filter(func(member): return member.role != "inner" and map.ways.has(member.id)).map(func(member): return map.ways[member.id].refs)):
				if ring.size() > 3:
					result.append(_points(ring.slice(1), map.nodes))
	return result

static func _distance_to(point: Vector2, ring: PackedVector2Array) -> float:
	var nearest = INF
	for i in range(ring.size()):
		nearest = min(nearest, point.distance_to(Geometry2D.get_closest_point_to_segment(point, ring[i-1], ring[i])))
	return nearest

static func _is_free(point: Vector2, room: float, site: Dictionary) -> bool:
	return !site.buildings.any(func(ring): return Geometry2D.is_point_in_polygon(point, ring) or _distance_to(point, ring) < room*site.scale)

# Lists two mapped parking positions, and aircraft look back to where they came from
static func _find_stands(aeroways: Array, points: Array, map: Dictionary, site: Dictionary) -> Array:
	var stands = [ ]
	for way in aeroways:
		if way.tags.aeroway != "parking_position" or way.refs[0] == way.refs[-1]:
			continue
		var line = _points(way.refs, map.nodes)
		var out = line[-2]-line[-1]
		if out.length() > 0.01:
			# The line may end right at the wall of a terminal
			for step in range(4):
				var position = line[-1]+min(step*0.5*WING_ROOM*site.scale, out.length())*out.normalized()
				if site.rect.has_point(position) and _is_free(position, WING_ROOM, site):
					stands.append({ position = position, direction = out.normalized() })
					break
	for id in points:
		var position = map.nodes[id]
		if map.node_tags[id].aeroway == "parking_position" and site.rect.has_point(position) and _is_free(position, WING_ROOM, site):
			stands.append({ position = position, direction = _away_from_buildings(position, site) })
	var goal = site.tower if site.tower != null else site.rect.get_center()
	stands.sort_custom(func(a, b): return a.position.distance_to(goal) < b.position.distance_to(goal))
	return _apart(stands, site)

# Keeps the first place and the next one that leaves enough room
static func _apart(places: Array, site: Dictionary) -> Array:
	for i in range(1, places.size()):
		if places[i].position.distance_to(places[0].position) > SPACING*site.scale:
			return [ places[0], places[i] ]
	return places.slice(0, 1)

static func _away_from_buildings(point: Vector2, site: Dictionary) -> Vector2:
	var nearest = INF
	var away = Vector2.UP
	for ring in site.buildings:
		for i in range(ring.size()):
			var wall = Geometry2D.get_closest_point_to_segment(point, ring[i-1], ring[i])
			if wall.distance_to(point) < nearest and wall != point:
				nearest = wall.distance_to(point)
				away = (point-wall).normalized()
	return away

# Finds two free places on areas such as aprons, as close as possible to the tower or a hall
static func _find_spots(rings: Array, room: float, site: Dictionary) -> Array:
	var step = STEP*site.scale
	var candidates = [ ]
	for ring in rings:
		var goal = site.tower if site.tower != null else site.hall if site.hall != null else _middle(ring)
		var box = Rect2(ring[0], Vector2.ZERO)
		for p in ring:
			box = box.expand(p)
		box = box.intersection(site.rect)
		for x in range(ceili(box.position.x/step), floori(box.end.x/step)+1):
			for y in range(ceili(box.position.y/step), floori(box.end.y/step)+1):
				candidates.append({ position = step*Vector2(x, y), ring = ring, distance = goal.distance_to(step*Vector2(x, y)) })
	candidates.sort_custom(func(a, b): return a.distance < b.distance)
	var result = [ ]
	for candidate in candidates:
		if !site.rect.has_point(candidate.position) or result.any(func(other): return other.position.distance_to(candidate.position) < SPACING*site.scale):
			continue
		if Geometry2D.is_point_in_polygon(candidate.position, candidate.ring) and _distance_to(candidate.position, candidate.ring) > room*site.scale and _is_free(candidate.position, room, site):
			result.append({ position = candidate.position, direction = _away_from_buildings(candidate.position, site) })
			if result.size() == 2:
				break
	return result

# Returns places on the freer side of a runway when its middle is in the tile
static func _beside_runway(way: Dictionary, nodes: Dictionary, site: Dictionary) -> Array:
	var line = _points(way.refs, nodes)
	var rest = 0.0
	for i in range(line.size()-1):
		rest += 0.5*line[i].distance_to(line[i+1])
	for i in range(line.size()-1):
		var length = line[i].distance_to(line[i+1])
		if rest <= length and length > 0:
			var middle = line[i].lerp(line[i+1], rest/length)
			if !site.rect.has_point(middle):
				return [ ]
			var ahead = (line[i+1]-line[i]).normalized()
			for side in [ 1, -1 ]:
				var place = middle+side*(0.5*Airfields.width_of(way.tags)+RUNWAY_DISTANCE)*site.scale*ahead.orthogonal()
				var second = place-SPACING*site.scale*ahead
				if _is_free(place, WING_ROOM, site) and _is_free(second, WING_ROOM, site):
					return _pair({ position = place, direction = ahead }, { position = second, direction = ahead })
			return [ ]
		rest -= length
	return [ ]
