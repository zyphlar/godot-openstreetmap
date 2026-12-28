extends MeshInstance3D

# Finds statues, sculptures, murals, memorials and other artwork in the tags of a tile, and draws them

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")

@export var material : Material

# The shape of every artwork_type and memorial tag, and add new ones here
const KINDS = {
	"statue": "statue", "bust": "bust", "sculpture": "sculpture", "installation": "sculpture", "architecture": "sculpture", "sculptures": "sculpture", "fountain": "sculpture",
	"mural": "mural", "mosaic": "mural", "painting": "mural", "graffiti": "mural", "street_art": "mural", "azulejo": "mural", "tilework": "mural", "tile_art": "mural", "relief": "relief",
	"stone": "stone", "megalith": "stone", "rune_stone": "stone", "obelisk": "obelisk", "column": "obelisk", "stele": "stele", "war_memorial": "stele", "monument": "obelisk",
	"plaque": "plaque", "plate": "plaque", "totem": "totem", "totem_pole": "totem", "cross": "cross", "crucifix": "cross",
}
# Heights in meters when OSM has none, including the base
const DEFAULT_HEIGHTS = { "statue": 3.4, "bust": 2.2, "sculpture": 2.6, "mural": 3.0, "relief": 2.5, "stone": 1.3, "obelisk": 7.0, "stele": 1.7, "plaque": 1.0, "totem": 6.0, "cross": 3.0 }
const PANELS = [ "mural", "relief", "plaque" ]
const PANEL_WIDTHS = { "mural": 6.0, "relief": 3.0, "plaque": 0.6 }
# Panels hang on a wall that is closer than this many meters
const WALL_DISTANCE = 6.0

# Body, leg and neck length, thickness and tail of the animals that names and subjects mention
const ANIMALS = {
	"beaver": [ 0.75, 0.12, 0.12, 0.2, "flat" ], "bear": [ 1.5, 0.6, 0.2, 0.42, "" ], "lion": [ 1.5, 0.7, 0.25, 0.3, "long" ], "wolf": [ 0.95, 0.5, 0.25, 0.17, "long" ], "dog": [ 0.75, 0.42, 0.2, 0.14, "long" ],
	"horse": [ 1.6, 1.0, 0.75, 0.3, "long" ], "mule": [ 1.5, 0.95, 0.65, 0.28, "long" ], "deer": [ 1.2, 0.8, 0.55, 0.2, "" ], "elk": [ 1.6, 1.05, 0.65, 0.29, "" ], "cow": [ 1.7, 0.75, 0.25, 0.36, "long" ], "bull": [ 1.8, 0.75, 0.25, 0.4, "long" ],
	"pig": [ 1.0, 0.3, 0.1, 0.26, "" ], "cat": [ 0.4, 0.2, 0.1, 0.09, "long" ], "goat": [ 0.85, 0.5, 0.3, 0.17, "" ], "animal": [ 1.1, 0.55, 0.3, 0.22, "long" ],
}
const COLORS = { "gold": Color("ffc93c"), "golden": Color("ffc93c"), "bronze": Color("84603c"), "brass": Color("b5953f"), "copper": Color("5f9a83"), "iron": Color("4a4644"), "cast_iron": Color("3d3b3a"), "corten_steel": Color("8a4b2b") }
const METALS = [ "gold", "golden", "bronze", "brass", "copper", "iron", "cast_iron", "corten_steel", "steel", "stainless_steel", "metal", "aluminium", "tin", "zinc", "silver" ]
const BASE_COLOR = Color("a8a39a")

# Returns the artwork of a tile in tile units, and the buildings need to be converted before
static func find(map: Dictionary, rect: Rect2, scale: float, buildings: Array, get_color: Callable) -> Array:
	var result = [ ]
	for id in map.node_tags:
		if rect.has_point(map.nodes[id]):
			_add(result, map.node_tags[id], map.nodes[id], [ ], map, scale, buildings, get_color)
	for id in map.ways:
		var way = map.ways[id]
		if kind_of(way.tags) == "" or way.tags.has("building") or way.tags.has("building:part") or way.refs.is_empty():
			continue
		var points = way.refs.map(func(ref): return map.nodes[ref])
		if points.size() > 1 and points[0] == points[-1]:
			points.pop_back()
		var center = points.reduce(func(sum, p): return sum+p)/points.size()
		if rect.has_point(center):
			_add(result, way.tags, center, points, map, scale, buildings, get_color)
	return result

# Returns the shape of a tagged object, or nothing when it isn't artwork
static func kind_of(tags: Dictionary) -> String:
	if tags.get("amenity", "") == "fountain" or tags.get("tunnel", "no") == "yes" or tags.get("location", "") in [ "underground", "indoor" ] or tags.get("indoor", "no") != "no":
		return ""
	if tags.get("tourism", "") == "artwork":
		var type = tags.get("artwork_type", "").get_slice(";", 0).strip_edges().to_lower().replace(" ", "_")
		return "" if type in [ "land_art", "landscape", "digital" ] else KINDS.get(type, "sculpture")
	var historic = tags.get("historic", "")
	if historic in [ "memorial", "monument" ]:
		return KINDS.get(tags.get("memorial", tags.get("memorial:type", "")), "stele" if historic == "memorial" else "obelisk")
	return "obelisk" if tags.get("man_made", "") == "obelisk" else "statue" if historic == "statue" else ""

static func _add(result, tags, position, points, map, scale, buildings, get_color):
	var kind = kind_of(tags)
	if kind == "":
		return
	var words = " ".join([ "name", "alt_name", "subject", "artwork_subject", "description" ].map(func(key): return tags.get(key, "").to_lower()))
	var artwork = { kind = kind, position = position, bottom = 0.0, height = DEFAULT_HEIGHTS[kind]*scale, width = PANEL_WIDTHS.get(kind, 0.0)*scale, on_wall = false, has_base = true, figure = figure_of(words), seed = absi(hash(Vector2i((position*10.0).round()))), color = Color.WHITE, is_metal = false, points = PackedVector2Array(points) }
	var bottom = Heights.parse_length(tags.get("min_height", ""))
	var top = Heights.parse_length(tags.get("height", ""))
	if bottom < 0 and tags.get("location", "") in [ "roof", "rooftop" ]:
		bottom = 0.0
		for building in buildings:
			bottom = max(bottom, BuildingParts.roof_height(building.roof_vertices, position)/scale)
	if bottom > 0:
		artwork.bottom = bottom*scale
		artwork.has_base = false
	if top > max(bottom, 0.0)+0.2:
		artwork.height = clamp(top-max(bottom, 0.0), 0.3, 120.0)*scale
	elif bottom > 0:
		artwork.height *= 0.65
	_set_color(artwork, tags, get_color)
	_face_somewhere(artwork, tags, map, scale)
	if kind in PANELS and bottom < 0:
		_hang_on_wall(artwork, buildings, scale)
	result.append(artwork)

static func figure_of(words: String) -> String:
	for word in [ "horse and rider", "equestrian", "rider", "horseback" ]:
		if words.contains(word):
			return "rider"
	for animal in ANIMALS:
		# Short names also begin or end other words
		if (" "+words+" ").replace("s ", " ").contains(" "+animal+" "):
			return animal
	return "pioneer" if words.contains("pioneer") else ""

static func _set_color(artwork, tags, get_color):
	var name = tags.get("material", "").get_slice(";", 0).strip_edges().to_lower().replace(" ", "_")
	var color_name = tags.get("colour", "").strip_edges().to_lower()
	artwork.is_metal = name in METALS or color_name in METALS
	var color = get_color.call({ "roof:colour": tags.get("colour", ""), "roof:material": name }, "roof")
	if COLORS.has(color_name):
		color = COLORS[color_name]
	elif COLORS.has(name) and !tags.has("colour"):
		color = COLORS[name]
	elif color.a == 0:
		var defaults = [ Color("84603c"), Color("5d7d6c"), Color("8f8a82") ] if artwork.kind in [ "statue", "bust", "sculpture" ] else [ Color("9b958c"), Color("8a8a88"), Color("a89f8f") ]
		var index = artwork.seed%defaults.size()
		color = Color("7d5836") if artwork.kind == "totem" else defaults[index]
		artwork.is_metal = artwork.kind in [ "statue", "bust", "sculpture" ] and index < 2
	artwork.color = Color(color, 1.0)

# Artwork without a direction looks at the closest street
static func _face_somewhere(artwork, tags, map, scale):
	var direction = tags.get("direction", tags.get("artwork:direction", ""))
	var compass = [ "n", "nne", "ne", "ene", "e", "ese", "se", "sse", "s", "ssw", "sw", "wsw", "w", "wnw", "nw", "nnw" ].find(direction.to_lower())
	if direction.is_valid_float() or compass >= 0:
		var angle = deg_to_rad(float(direction) if compass < 0 else compass*22.5)
		artwork.direction = Vector2(sin(angle), -cos(angle))
		return
	artwork.direction = Vector2(0, 1)
	var closest = 250.0*scale
	var address = _address_at(artwork.position, map)
	for id in map.ways:
		var way = map.ways[id]
		if !way.tags.has("name") or !(way.tags.get("highway", "footway") in [ "primary", "secondary", "tertiary", "residential", "unclassified", "living_street", "trunk", "pedestrian" ]):
			continue
		for i in range(way.refs.size()-1):
			var point = Geometry2D.get_closest_point_to_segment(artwork.position, map.nodes[way.refs[i]], map.nodes[way.refs[i+1]])
			var distance = point.distance_to(artwork.position)
			if distance < 0.1:
				continue
			# The front of a building belongs to the street of its address
			var order = distance*(0.2 if way.tags.name == address else 1.0)
			if order < closest:
				closest = order
				artwork.direction = (point-artwork.position)/distance

# Returns the street name of the smallest building around a position
static func _address_at(position, map) -> String:
	var address = ""
	var smallest = INF
	var ways = map.ways.values().map(func(way): return [ way.tags, [ way ] ])
	for relation in map.relations:
		ways.append([ relation.tags, relation.members.filter(func(member): return map.ways.has(member.id)).map(func(member): return map.ways[member.id]) ])
	for building in ways:
		if !building[0].has("building") or !building[0].has("addr:street") or building[1].is_empty():
			continue
		var box = Rect2(map.nodes[building[1][0].refs[0]], Vector2.ZERO)
		for way in building[1]:
			for ref in way.refs:
				box = box.expand(map.nodes[ref])
		if box.has_point(position) and box.get_area() < smallest:
			smallest = box.get_area()
			address = building[0]["addr:street"]
	return address

static func _hang_on_wall(artwork, buildings, scale):
	var closest = WALL_DISTANCE*scale
	for building in buildings:
		if building.bottom > scale or building.eave < 2.0*scale:
			continue
		for polygon in [ building.points ]+building.holes:
			for i in range(polygon.size()):
				var from = polygon[i-1]
				var to = polygon[i]
				var point = Geometry2D.get_closest_point_to_segment(artwork.position, from, to)
				var distance = point.distance_to(artwork.position)
				if distance >= closest or from.distance_to(to) < 0.5*scale:
					continue
				closest = distance
				var along = (to-from).normalized()
				var width = min(artwork.width, 0.9*from.distance_to(to))
				var normal = Vector2(-along.y, along.x)
				# Walls of courtyards look into their hole
				if Geometry2D.is_point_in_polygon(0.5*(from+to)+0.05*normal, polygon) == is_same(polygon, building.points):
					normal = -normal
				var middle = clamp((point-from).dot(along), 0.5*width, from.distance_to(to)-0.5*width)
				artwork.on_wall = true
				artwork.wall = { position = from+along*middle, direction = normal, width = width, height = min(artwork.height, 0.75*building.eave) }
	if artwork.on_wall:
		artwork.merge(artwork.wall, true)
		artwork.bottom = min(1.3*scale if artwork.kind == "plaque" else 0.8*scale, 0.2*artwork.height+0.8*scale)
		if artwork.kind == "plaque":
			artwork.height = 0.45*scale

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var shapes = Shapes.new()
	for artwork in data.artworks:
		add_artwork(shapes, artwork, data.road_network.scale)
	return shapes.commit(material)

# The shader reads how metallic and how rough a shape is from the UV, and draws a picture where the alpha of the color is zero
static func add_artwork(shapes, artwork, scale: float):
	var back = -Vector3(artwork.direction.x, 0, artwork.direction.y)
	var place = Transform3D(Basis(Vector3.UP.cross(back), Vector3.UP, back), Vector3(artwork.position.x, artwork.bottom+artwork.get("base", 0.0), artwork.position.y))
	shapes.frame = place.scaled_local(scale*Vector3.ONE)
	shapes.color = artwork.color
	shapes.uv = Vector2(0.4, 0.42) if artwork.is_metal else Vector2(0.0, 0.8)
	var height = artwork.height/scale
	if artwork.kind in PANELS:
		add_panel(shapes, artwork, artwork.width/scale, height)
		return
	var random = RandomNumberGenerator.new()
	random.seed = artwork.seed
	if artwork.kind == "sculpture" and is_long(artwork.points):
		add_block(shapes, artwork, scale)
		return
	if artwork.has_base and artwork.kind in [ "statue", "bust", "sculpture", "obelisk", "cross" ]:
		var base = { "statue": 0.35, "bust": 0.62, "sculpture": 0.2, "obelisk": 0.14, "cross": 0.15 }[artwork.kind]*height
		var width = { "statue": 0.42, "bust": 0.24, "sculpture": 0.5, "obelisk": 0.3, "cross": 0.35 }[artwork.kind]*height
		if artwork.kind == "statue" and (artwork.figure == "rider" or ANIMALS.has(artwork.figure)):
			base = 0.3*height
		add_base(shapes, base, width, 0.95*height if artwork.figure == "rider" else width)
		shapes.frame = shapes.frame.translated_local(Vector3(0, base, 0))
		height -= base
	match artwork.kind:
		"statue":
			add_figure(shapes, artwork.figure, height, random)
		"bust":
			var size = height/0.5
			shapes.frame = shapes.frame.scaled_local(size*Vector3.ONE)
			shapes.add_tube([ Vector3(0, 0, 0), Vector3(0, 0.12, 0), Vector3(0, 0.2, 0), Vector3(0, 0.3, 0) ], [ Vector2(0.14, 0.09), Vector2(0.21, 0.12), Vector2(0.16, 0.09), Vector2(0.055, 0.055) ], 12)
			shapes.add_ball(Vector3(0, 0.38, -0.01), Vector3(0.085, 0.12, 0.1), 12)
		"sculpture":
			if ANIMALS.has(artwork.figure) or artwork.figure in [ "rider", "pioneer" ]:
				add_figure(shapes, artwork.figure, height, random)
			else:
				add_abstract(shapes, height, random)
		"stone":
			var width = height*random.randf_range(0.8, 1.3)
			shapes.add_ball(Vector3(0, 0.42*height, 0), Vector3(0.55*width, 0.58*height, 0.4*width), 7)
		"obelisk":
			var width = 0.09*height
			shapes.add_loft([ square(0.0, width), square(0.9*height, 0.65*width), square(height, 0.01) ])
		"stele":
			shapes.add_box(Vector3(0, 0.06*height, 0), Vector3(0.75*height, 0.12*height, 0.3*height))
			shapes.add_box(Vector3(0, 0.56*height, 0), Vector3(0.6*height, 0.88*height, 0.12*height))
		"cross":
			shapes.add_box(Vector3(0, 0.5*height, 0), Vector3(0.1*height, height, 0.1*height))
			shapes.add_box(Vector3(0, 0.7*height, 0), Vector3(0.55*height, 0.1*height, 0.1*height))
		"totem":
			add_totem(shapes, height, random)

static func square(y: float, half: float) -> Array:
	return [ Vector3(-half, y, -half), Vector3(half, y, -half), Vector3(half, y, half), Vector3(-half, y, half) ]

static func add_base(shapes, height: float, width: float, depth: float):
	var look = [ shapes.color, shapes.uv ]
	shapes.color = BASE_COLOR
	shapes.uv = Vector2(0.0, 0.85)
	var step = 0.18*height
	shapes.add_box(Vector3(0, 0.5*step, 0), Vector3(1.25*width, step, 1.25*depth))
	shapes.add_box(Vector3(0, 0.5*(step+height), 0), Vector3(width, height-step, depth))
	shapes.color = look[0]
	shapes.uv = look[1]

static func add_figure(shapes, figure: String, height: float, random):
	if figure == "rider":
		var size = height/2.55
		shapes.frame = shapes.frame.scaled_local(size*Vector3.ONE)
		add_animal(shapes, ANIMALS.horse)
		shapes.frame = shapes.frame.translated_local(Vector3(0, 0.62, 0.05))
		shapes.add_person({ left_knee = Vector3(-0.36, 0.72, -0.22), right_knee = Vector3(0.36, 0.72, -0.22), left_foot = Vector3(-0.38, 0.32, -0.05), right_foot = Vector3(0.38, 0.32, -0.05), left_hand = Vector3(-0.12, 1.08, -0.34), right_hand = Vector3(0.12, 1.08, -0.34) }, Callable(), 12)
		add_hat(shapes)
		return
	if ANIMALS.has(figure):
		var animal = ANIMALS[figure]
		shapes.frame = shapes.frame.scaled_local(height/animal_height(animal)*Vector3.ONE)
		add_animal(shapes, animal)
		return
	if figure == "pioneer":
		shapes.frame = shapes.frame.scaled_local(height/1.88*Vector3.ONE)
		# Stands with one foot ahead and an axe in the right hand, and the folded tarp hangs over the left shoulder
		shapes.add_tube([ Vector3(0, -0.02, 0), Vector3(0, 0.08, 0) ], [ 0.34, 0.3 ], 14)
		shapes.frame = shapes.frame.translated_local(Vector3(0, 0.08, 0))
		shapes.add_person({ left_knee = Vector3(-0.13, 0.52, -0.16), left_foot = Vector3(-0.15, 0.08, -0.16), right_foot = Vector3(0.14, 0.08, 0.1), right_elbow = Vector3(0.36, 1.18, 0.05), right_hand = Vector3(0.33, 0.97, -0.17), left_elbow = Vector3(-0.32, 1.17, -0.02), left_hand = Vector3(-0.15, 1.26, -0.2) }, Callable(), 12)
		shapes.add_tube([ Vector3(0.36, 0.1, -0.24), Vector3(0.31, 1.08, -0.15) ], [ 0.018, 0.018 ], 8)
		shapes.add_box(Vector3(0.36, 0.14, -0.3), Vector3(0.035, 0.1, 0.2))
		shapes.add_tube([ Vector3(-0.17, 1.5, 0.08), Vector3(-0.22, 1.2, 0.19), Vector3(-0.2, 0.7, 0.2), Vector3(-0.16, 0.3, 0.17) ], [ Vector2(0.13, 0.07), Vector2(0.19, 0.07), Vector2(0.22, 0.06), Vector2(0.2, 0.04) ], 10)
		shapes.add_tube([ Vector3(-0.16, 1.52, 0.1), Vector3(-0.17, 1.55, -0.04), Vector3(-0.16, 1.4, -0.16) ], [ Vector2(0.1, 0.05), Vector2(0.1, 0.05), Vector2(0.09, 0.05) ], 10)
		# Long hair and a beard
		shapes.add_ball(Vector3(0, 1.67, 0.03), Vector3(0.1, 0.13, 0.1), 12)
		shapes.add_ball(Vector3(0, 1.57, -0.06), Vector3(0.06, 0.09, 0.06), 10)
		return
	shapes.frame = shapes.frame.scaled_local(height/1.8*Vector3.ONE)
	var poses = [
		{ },
		{ right_elbow = Vector3(0.36, 1.2, -0.05), right_hand = Vector3(0.24, 1.3, -0.3) },
		{ left_elbow = Vector3(-0.34, 1.2, 0.08), left_hand = Vector3(-0.17, 1.08, -0.1), left_foot = Vector3(-0.13, 0.08, -0.14) },
	]
	shapes.add_person(poses[random.randi_range(0, 2)], Callable(), 12)
	# The long coat of an old statue
	shapes.add_tube([ Vector3(0, 1.25, 0.01), Vector3(0, 0.95, 0.02), Vector3(0, 0.5, 0.05) ], [ Vector2(0.19, 0.13), Vector2(0.2, 0.15), Vector2(0.25, 0.2) ], 12)

static func add_hat(shapes):
	shapes.add_tube([ Vector3(0, 1.74, 0), Vector3(0, 1.755, 0) ], [ 0.19, 0.18 ], 14)
	shapes.add_tube([ Vector3(0, 1.75, 0), Vector3(0, 1.87, 0) ], [ 0.1, 0.085 ], 12)

static func animal_height(animal: Array) -> float:
	return animal[1]+1.7*animal[3]+0.8*animal[2]+0.12

static func add_animal(shapes, animal: Array):
	var length = animal[0]
	var legs = animal[1]
	var neck = animal[2]
	var thick = animal[3]
	var y = legs+0.8*thick
	shapes.add_tube([ Vector3(0, y, 0.5*length), Vector3(0, y+0.05*thick, 0.25*length), Vector3(0, y-0.05*thick, 0), Vector3(0, y+0.05*thick, -0.3*length), Vector3(0, y+0.15*thick, -0.5*length) ], [ 0.6*thick, 0.95*thick, 0.95*thick, thick, 0.65*thick ], 12)
	for x in [ -0.55, 0.55 ]:
		for z in [ -0.36, 0.38 ]:
			var stride = 0.12*legs*(1 if x*z > 0 else -1)
			shapes.add_tube([ Vector3(x*thick, y-0.2*thick, z*length), Vector3(x*thick, 0.5*legs, z*length+0.5*stride), Vector3(x*thick, 0.03, z*length+stride) ], [ 0.36*thick, 0.2*thick, 0.17*thick ], 8)
	var head = Vector3(0, y+0.5*thick+0.8*neck, -0.55*length-0.45*neck)
	shapes.add_tube([ Vector3(0, y+0.1*thick, -0.42*length), head ], [ 0.65*thick, 0.36*thick ], 10)
	shapes.add_tube([ head+Vector3(0, 0.05*thick, 0.12*thick), head+Vector3(0, -0.25*thick, -0.95*thick) ], [ 0.46*thick, 0.24*thick ], 10)
	for x in [ -0.25, 0.25 ]:
		shapes.add_tube([ head+Vector3(x*thick, 0.25*thick, 0.1*thick), head+Vector3(1.3*x*thick, 0.7*thick, 0.12*thick) ], [ 0.12*thick, 0.03*thick ], 6)
	if animal[4] == "flat":
		shapes.add_tube([ Vector3(0, 0.6*y, 0.45*length), Vector3(0, 0.03, 1.1*length) ], [ Vector2(0.5*thick, 0.15*thick), Vector2(0.7*thick, 0.1*thick) ], 10)
	elif animal[4] == "long":
		shapes.add_tube([ Vector3(0, y+0.3*thick, 0.5*length), Vector3(0, y-0.1*thick, 0.62*length), Vector3(0, 0.45*legs, 0.62*length) ], [ 0.15*thick, 0.17*thick, 0.06*thick ], 8)

# Modern sculptures don't tell what they look like, and their position picks one of these
static func add_abstract(shapes, height: float, random):
	var turns = random.randf_range(0.0, TAU)
	match random.randi_range(0, 2):
		0:
			# A ribbon that winds around itself
			var points = [ ]
			var radii = [ ]
			for i in range(41):
				var angle = TAU*i/40
				points.append(height*(Vector3(0, 0.5, 0)+Vector3((0.24+0.12*cos(3*angle))*cos(2*angle+turns), 0.36*sin(3*angle), (0.24+0.12*cos(3*angle))*sin(2*angle+turns))))
				radii.append(0.05*height)
			shapes.add_tube(points, radii, 8)
			shapes.add_tube([ Vector3.ZERO, Vector3(0, 0.3*height, 0) ], [ 0.05*height, 0.03*height ], 8)
		1:
			var y = 0.0
			for part in [ 0.4, 0.32, 0.28 ]:
				var size = part*height
				shapes.frame = shapes.frame.rotated_local(Vector3.UP, random.randf_range(0.3, 1.2))
				shapes.add_box(Vector3(random.randf_range(-0.06, 0.06)*height, y+0.5*size, 0), Vector3(size, size, 0.6*size))
				y += size
		2:
			for i in range(3):
				var angle = turns+TAU*i/3
				var foot = 0.2*height*Vector3(cos(angle), 0, sin(angle))
				shapes.add_tube([ foot, 0.5*foot+Vector3(0, (0.5-0.08*i)*height, 0), Vector3(-0.8*foot.x, (1.0-0.17*i)*height, -0.8*foot.z) ], [ 0.05*height, 0.075*height, 0.012*height ], 10)

static func add_totem(shapes, height: float, random):
	var count = clampi(roundi(height/1.3), 2, 8)
	var size = height/count
	var paints = [ shapes.color, Color("8c3b2a"), Color("2f5d62"), Color("3a332c") ]
	for i in range(count):
		shapes.color = paints[(i+random.randi_range(0, 1))%paints.size()]
		shapes.add_tube([ Vector3(0, i*size, 0), Vector3(0, (i+0.5)*size, 0), Vector3(0, (i+0.98)*size, 0) ], [ 0.3, 0.38, 0.3 ], 12)
		shapes.add_box(Vector3(0, (i+0.55)*size, -0.38), Vector3(0.12, 0.2*size, 0.25))
	shapes.color = paints[1]
	shapes.add_box(Vector3(0, height-0.35*size, 0), Vector3(1.8, 0.22*size, 0.12))

static func add_panel(shapes, artwork, width: float, height: float):
	if artwork.on_wall:
		shapes.add_box(Vector3(0, 0.5*height, 0), Vector3(width, height, 0.1))
	elif artwork.kind == "plaque":
		# Plaques without a wall lean on a low stone
		shapes.add_tube([ Vector3.ZERO, Vector3(0, 0.75, 0) ], [ 0.09, 0.07 ], 8)
		shapes.frame = shapes.frame.translated_local(Vector3(0, 0.8, 0)).rotated_local(Vector3.RIGHT, 0.9)
		shapes.add_box(Vector3.ZERO, Vector3(0.6, 0.42, 0.05))
		return
	else:
		var look = shapes.color
		shapes.color = BASE_COLOR
		shapes.add_box(Vector3(0, 0.5*height, 0.08), Vector3(width+0.3, height+0.3, 0.25))
		shapes.color = look
	if artwork.kind == "mural":
		var z = -0.06
		var corners = [ Vector3(-0.5*width, 0, z), Vector3(0.5*width, 0, z), Vector3(0.5*width, height, z), Vector3(-0.5*width, height, z) ]
		shapes.color = Color(1, 1, 1, 0)
		shapes.uv = Vector2(artwork.seed%997, 0.0)
		for face in [ [ 0, 1, 2 ], [ 0, 2, 3 ] ]:
			shapes.add_face(face.map(func(i): return corners[i]), Vector3(0, 0, 1))
			# The shader paints by the position on the wall, in meters
			for i in range(3):
				var p = shapes.frame.affine_inverse()*shapes.vertices[shapes.vertices.size()-3+i]
				shapes.uv2s[shapes.uv2s.size()-3+i] = Vector2(p.x, p.y)
	elif artwork.kind == "relief":
		var count = maxi(1, int(width/0.8))
		for i in range(count):
			shapes.add_ball(Vector3((i+0.5)/count*width-0.5*width, 0.45*height, -0.06), Vector3(0.28, 0.36*height, 0.12), 8)
			shapes.add_ball(Vector3((i+0.5)/count*width-0.5*width, 0.86*height, -0.08), Vector3(0.13, 0.08*height, 0.1), 8)

static func is_long(points: PackedVector2Array) -> bool:
	if points.size() < 2:
		return false
	var length = 0.0
	for p in points:
		for q in points:
			length = max(length, p.distance_to(q))
	var area = 0.0
	for i in range(points.size()):
		area += 0.5*points[i-1].cross(points[i])
	return abs(area) < 0.4*length*length

# Long footprints are carved blocks or walls, and they stand where the outline says
static func add_block(shapes, artwork, scale: float):
	var points = artwork.points
	var from = points[0]
	var to = points[1]
	for p in points:
		for q in points:
			if p.distance_to(q) > from.distance_to(to):
				from = p
				to = q
	var along = (to-from).normalized()
	var normal = Vector2(-along.y, along.x)
	if normal.dot(artwork.direction) < 0:
		normal = -normal
	var depth = 0.0
	for p in points:
		depth = max(depth, 2.0*abs((p-artwork.position).dot(normal)))
	var back = -Vector3(normal.x, 0, normal.y)
	shapes.frame = Transform3D(Basis(Vector3.UP.cross(back), Vector3.UP, back), Vector3(artwork.position.x, artwork.bottom+artwork.get("base", 0.0), artwork.position.y)).scaled_local(scale*Vector3.ONE)
	var width = from.distance_to(to)/scale
	depth = clamp(depth/scale, 0.5, 0.5*width)
	var height = artwork.height/scale
	shapes.add_box(Vector3(0, 0.5*height, 0.1*depth), Vector3(width, height, 0.8*depth))
	shapes.frame = shapes.frame.translated_local(Vector3(0, 0, -0.3*depth))
	var count = maxi(1, int(width/1.1))
	for i in range(count):
		var x = (i+0.5)/count*width-0.5*width
		shapes.add_ball(Vector3(x, 0.42*height, 0), Vector3(0.34, 0.36*height, 0.2), 8)
		shapes.add_ball(Vector3(x, 0.83*height, -0.02), Vector3(0.15, 0.08*height, 0.14), 8)
