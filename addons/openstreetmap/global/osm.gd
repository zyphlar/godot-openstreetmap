extends Node

const ZOOM = 16
const TILE_SIZE = 256 * 156412.0 / (1 << ZOOM)

const TWM_ID      = 7938
# Increase this whenever the tile layout changes and cached tiles will be rebuilt
const TWM_VERSION = 26

# White with zero alpha marks a building part that has no color or material in OSM
const UNKNOWN_COLOR = Color(1, 1, 1, 0)

# CSS values for names that Godot maps to different X11 shades
const CSS_COLORS = {
	"gray": Color.WEB_GRAY,
	"green": Color.WEB_GREEN,
	"maroon": Color.WEB_MAROON,
	"purple": Color.WEB_PURPLE,
}

# Kinds of materials that look different, in the order that building_tint.gdshaderinc expects
const MATERIAL_KINDS = [ "", "brick", "stone", "wood", "metal", "glass", "concrete", "smooth", "tiles", "plants" ]

# The kind of every OSM material, and a typical color for buildings without a color tag
const MATERIALS = {
	"adobe": [ "smooth", Color("c09a6b") ],
	"aluminium": [ "metal", Color("c3c7ca") ],
	"asphalt": [ "smooth", Color("4a4a4a") ],
	"asphalt_shingle": [ "tiles", Color("5c5a58") ],
	"bamboo": [ "wood", Color("b99f5f") ],
	"brick": [ "brick", Color("a8553a") ],
	"cement_block": [ "stone", Color("a9a59d") ],
	"clay": [ "smooth", Color("b9875f") ],
	"concrete": [ "concrete", Color("b0aca4") ],
	"copper": [ "metal", Color("6fa58d") ],
	"eternit": [ "tiles", Color("9a9a96") ],
	"glass": [ "glass", Color("9fc0d0") ],
	"granite": [ "stone", Color("8f8a88") ],
	"grass": [ "plants", Color("6f8f4a") ],
	"gravel": [ "smooth", Color("8d8880") ],
	"limestone": [ "stone", Color("d8ccb0") ],
	"log": [ "wood", Color("7d5836") ],
	"marble": [ "smooth", Color("ece9e2") ],
	"masonry": [ "stone", Color("a59c8c") ],
	"metal": [ "metal", Color("a5a9ad") ],
	"metal_plates": [ "metal", Color("a5a9ad") ],
	"metal_sheet": [ "metal", Color("a5a9ad") ],
	"mirror": [ "glass", Color("a9b7c2") ],
	"mud": [ "smooth", Color("8f6b48") ],
	"plants": [ "plants", Color("6f8f4a") ],
	"plaster": [ "smooth", Color("e8dfcc") ],
	"plastic": [ "smooth", Color("d5d5d0") ],
	"roof_tiles": [ "tiles", Color("b5523b") ],
	"sandstone": [ "stone", Color("d3b683") ],
	"shingle": [ "tiles", Color("5c5a58") ],
	"slate": [ "tiles", Color("5a6068") ],
	"solar_panels": [ "glass", Color("2b3a5c") ],
	"steel": [ "metal", Color("9aa0a6") ],
	"stone": [ "stone", Color("a59c8c") ],
	"stucco": [ "smooth", Color("e3d6bd") ],
	"tar_paper": [ "smooth", Color("4a4a4a") ],
	"thatch": [ "plants", Color("9b8455") ],
	"tile": [ "tiles", Color("b5523b") ],
	"timber_framing": [ "smooth", Color("e6dcc4") ],
	"tin": [ "metal", Color("a5a9ad") ],
	"vinyl": [ "wood", Color("dcd8cc") ],
	"wood": [ "wood", Color("946b45") ],
	"zinc": [ "metal", Color("8f969b") ],
}
const MATERIAL_KEYS = {
	"building": [ "building:facade:material", "building:cladding", "building:material" ],
	"roof": [ "roof:material" ],
}

# Turn this off in the project settings to guess heights and roofs instead of using one level and a flat roof
var literal_buildings : bool = ProjectSettings.get_setting("openstreetmap/literal_buildings", true)

const Areas = preload("res://addons/openstreetmap/areas.gd")
const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Parking = preload("res://addons/openstreetmap/parking.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")

# The map that was read last, because checking for missing downloads and converting both need it
var last_map = { }
var area_cache = { }

# Rough boxes of the regions that drive on the left, as west, south, east and north
const LEFT_DRIVING_REGIONS = [
	[ -11, 49.9, 1.8, 61 ], [ 14.1, 35.7, 14.6, 36.1 ], [ 32.2, 34.5, 34.6, 35.7 ],
	[ 66.5, 5, 92.5, 30 ], [ 70, 30, 77, 37 ],
	[ 97.5, -11, 102.2, 19.5 ], [ 102.2, 12.5, 104.8, 17.5 ], [ 102.2, -11, 117, 7.3 ], [ 117, -11, 141, 4.5 ], [ 113.5, 22.1, 114.5, 22.5 ],
	[ 129.4, 30, 139, 41 ], [ 139, 34, 146, 45.7 ], [ 122.9, 24, 131.4, 30 ],
	[ 112, -48, 180, -1 ],
	[ 11.5, -35, 41, -17.5 ], [ 22, -17.5, 41, -13 ], [ 30.8, -13, 41, -1 ], [ 34, -5, 42, 4.5 ], [ 29.8, -1, 35, 4 ],
	[ -78.5, 17.6, -76, 18.6 ], [ -79.5, 23.5, -72.7, 27.3 ], [ -62, 10, -60.5, 11.4 ], [ -61, 1, -54, 8.6 ],
]

func _ready():
	print(TILE_SIZE)
	pass

func pos2tile(lon, lat):
	var n = 1 << ZOOM
	var x = n * (lon / 360.0 + 0.5)
	var a = lat * PI / 180.0
	var y = n * (1 - (log(tan(a) + 1.0/cos(a)) / PI)) * 0.5
	return Vector2(x, y)

# Use this for map data because a Vector2 of tile numbers is only precise to a few meters
func pos_in_tile(lon: float, lat: float, x: int, y: int) -> Vector2:
	var n = 1 << ZOOM
	var a = lat * PI / 180.0
	var tile_x = n * (lon / 360.0 + 0.5) - x
	var tile_y = n * (1 - (log(tan(a) + 1.0/cos(a)) / PI)) * 0.5 - y
	return Vector2(tile_x*TILE_SIZE, tile_y*TILE_SIZE)

func tile2pos(x, y):
	var n = 1 << ZOOM
	var lon_deg = x * 360.0 / n - 180.0
	var lat_rad = atan(sinh(PI * (1.0 - 2.0 * y / n)))
	var lat_deg = lat_rad * 180.0 / PI
	return Vector2(lon_deg, lat_deg)

# Accepts the hex codes and CSS names used by OSM color tags, and returns UNKNOWN_COLOR for anything else
func parse_color(value: String) -> Color:
	var color_name = value.get_slice(";", 0).strip_edges().to_lower().replace("grey", "gray")
	if CSS_COLORS.has(color_name):
		return CSS_COLORS[color_name]
	var color = Color.from_string(color_name, UNKNOWN_COLOR)
	return UNKNOWN_COLOR if color.a == 0 else Color(color, 1)

# Pass "building" or "roof" as the part to get its color from the tags of a way, with its material in the alpha
func part_color(tags, part: String) -> Color:
	var color = parse_color(tags.get(part+":colour", ""))
	for key in MATERIAL_KEYS[part]:
		var material = tags.get(key, "").get_slice(";", 0).strip_edges().to_lower().replace(" ", "_")
		if !MATERIALS.has(material):
			material = material.trim_suffix("s")
		if MATERIALS.has(material):
			if color == UNKNOWN_COLOR:
				color = MATERIALS[material][1]
			return Color(color, 1.0-MATERIAL_KINDS.find(MATERIALS[material][0])/51.0)
	return color

func drives_on_left(lon: float, lat: float) -> bool:
	for region in LEFT_DRIVING_REGIONS:
		if lon > region[0] and lat > region[1] and lon < region[2] and lat < region[3]:
			return true
	return false

func is_valid(f):
	if !FileAccess.file_exists(f):
		return false
	var parser = XMLParser.new()
	if parser.open(f) != OK:
		return false
	while parser.read() == 0:
		var type = parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name = parser.get_node_name()
			if name == "html":
				break
			elif name == "osm":
				return true
	print("Incorrect OSM file "+f)
	DirAccess.remove_absolute(f)
	return false

func is_twm_current(twm_file: String) -> bool:
	var file = FileAccess.open(twm_file, FileAccess.READ)
	return file != null and file.get_16() == TWM_ID and file.get_8() == TWM_VERSION and file.get_8() == int(literal_buildings)

# Reads everything the converters need from an OSM file, with nodes in units from the corner of a tile
func read_map(in_file: String, x: int, y: int) -> Dictionary:
	if last_map.get("file", "") == in_file and last_map.x == x and last_map.y == y:
		return last_map
	last_map = parse_map(in_file, x, y)
	return last_map

func parse_map(in_file: String, x: int, y: int) -> Dictionary:
	var map = { file = in_file, x = x, y = y, nodes = { }, node_tags = { }, ways = { }, relations = [ ] }
	var parser = XMLParser.new()
	parser.open(in_file)
	var id = ""
	var tags = { }
	var refs = [ ]
	var members = [ ]
	while parser.read() == 0:
		if parser.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		match parser.get_node_name():
			"node":
				id = parser.get_named_attribute_value("id")
				map.nodes[id] = pos_in_tile(float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")), x, y)
				tags = { }
				if !parser.is_empty():
					map.node_tags[id] = tags
			"way":
				tags = { }
				refs = [ ]
				id = parser.get_named_attribute_value("id")
				map.ways[id] = { id = id, refs = refs, tags = tags }
			"relation":
				tags = { }
				members = [ ]
				map.relations.append({ id = parser.get_named_attribute_value("id"), tags = tags, members = members })
			"nd":
				refs.append(parser.get_named_attribute_value("ref"))
			"member":
				if parser.get_named_attribute_value("type") == "way":
					members.append({ id = parser.get_named_attribute_value("ref"), role = parser.get_named_attribute_value("role") })
			"tag":
				tags[parser.get_named_attribute_value("k")] = parser.get_named_attribute_value("v")
	map.relations = map.relations.filter(func(relation): return relation.tags.get("type", "") == "multipolygon")
	return map

func map_file(x: int, y: int) -> String:
	return "user://tiles3d/osm/tile_"+str(ZOOM)+"_"+str(x)+"_"+str(y)+".osm"

func map_url(x: int, y: int) -> String:
	var corner = tile2pos(x, y)
	var opposite = tile2pos(x+1, y+1)
	return "https://api.openstreetmap.org/api/0.6/map?bbox="+str(corner.x)+","+str(opposite.y)+","+str(opposite.x)+","+str(corner.y)

func area_file(id: String) -> String:
	return "user://tiles3d/osm/area_"+id+".osm"

# Lists what else has to be downloaded before a tile can be converted, without the downloads that failed
func missing_downloads(in_file: String, x: int, y: int) -> Array:
	var map = read_map(in_file, x, y)
	var downloads = [ ]
	for id in Areas.incomplete_relations(map.relations, map.ways):
		downloads.append({ url = "https://api.openstreetmap.org/api/0.6/relation/"+id+"/full", file = area_file(id) })
	for tile in add_bridge_maps(map).missing:
		downloads.append({ url = map_url(x+tile.x, y+tile.y), file = map_file(x+tile.x, y+tile.y) })
	return downloads.filter(func(download): return !http.failed.has(download.url) and !is_valid(download.file))

# Collects the ways and nodes of a tile and of the neighbors that its bridges need, and lists missing neighbors
func add_bridge_maps(map: Dictionary) -> Dictionary:
	if map.has("bridge_map") and map.bridge_map.missing.all(func(tile): return !FileAccess.file_exists(map_file(map.x+tile.x, map.y+tile.y))):
		return map.bridge_map
	var rect = Rect2(0, 0, TILE_SIZE, TILE_SIZE)
	var scale = units_per_meter(map.y)
	var result = { ways = map.ways.duplicate(), nodes = map.nodes.duplicate(), missing = [ ] }
	var done = { }
	var is_growing = true
	while is_growing:
		is_growing = false
		for tile in Elevation.neighbors_with_bridges(result.ways, result.nodes, rect, scale):
			if done.has(tile):
				continue
			done[tile] = true
			var file = map_file(map.x+tile.x, map.y+tile.y)
			if !is_valid(file):
				result.missing.append(tile)
				continue
			var neighbor = parse_map(file, map.x, map.y)
			for way in neighbor.ways.values():
				# Only helps to get junctions right, and the neighbor draws it
				way.is_foreign = true
			result.ways.merge(neighbor.ways)
			result.nodes.merge(neighbor.nodes)
			is_growing = true
	map.bridge_map = result
	return result

# Tiles have the same size everywhere, and that makes a meter grow with latitude
func units_per_meter(y: int) -> float:
	return 1.0/cos(deg_to_rad(tile2pos(0, y+0.5).y))

# Returns the outer and inner rings of a downloaded relation in units from the corner of a tile
func area_rings(id: String, x: int, y: int) -> Dictionary:
	if !area_cache.has(id):
		# Rivers span many tiles, and geographic coordinates serve all of them
		var parser = XMLParser.new()
		parser.open(area_file(id))
		var nodes = { }
		var ways = { }
		var refs = [ ]
		var members = { inner = [ ], outer = [ ] }
		while parser.read() == 0:
			if parser.get_node_type() != XMLParser.NODE_ELEMENT:
				continue
			match parser.get_node_name():
				"node":
					nodes[parser.get_named_attribute_value("id")] = [ float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")) ]
				"way":
					refs = [ ]
					ways[parser.get_named_attribute_value("id")] = refs
				"nd":
					refs.append(parser.get_named_attribute_value("ref"))
				"member":
					if ways.has(parser.get_named_attribute_value("ref")):
						members["inner" if parser.get_named_attribute_value("role") == "inner" else "outer"].append(ways[parser.get_named_attribute_value("ref")])
		area_cache[id] = { }
		for role in members:
			area_cache[id][role] = BuildingParts.assemble_rings(members[role]).map(func(ring): return ring.slice(1).map(func(ref): return nodes[ref]))
	var rings = { }
	for role in area_cache[id]:
		rings[role] = area_cache[id][role].map(func(ring): return PackedVector2Array(ring.map(func(p): return pos_in_tile(p[0], p[1], x, y))))
	return rings

# Returns false when a download is missing and the tile should be converted again another time
func gen_twm(in_file, out_file, x, y) -> bool:
	var map = read_map(in_file, x, y)
	var nodes = map.nodes
	var rect = Rect2(Vector2(0, 0), Vector2(osm.TILE_SIZE, osm.TILE_SIZE))
	var trees = [ ]
	var rocks = [ ]
	var post_boxes = [ ]
	var fountains = [ ]
	for id in map.node_tags:
		var tags = map.node_tags[id]
		var pos = nodes[id]
		if !rect.has_point(pos):
			continue
		if tags.get("natural", "") == "tree":
			add_item(trees, pos, 0.05)
		if tags.get("crossing", "") == "traffic_signals":
			add_item(rocks, pos, 0.05)
		if tags.get("amenity", "") == "post_box":
			add_item(post_boxes, pos, 0.5)
		elif tags.get("amenity", "") == "fountain":
			add_item(fountains, pos, 0.5)
	var position = tile2pos(x+0.5, y+0.5)
	var scale = units_per_meter(y)
	var bridge_map = add_bridge_maps(map)
	var is_complete = bridge_map.missing.is_empty()
	var rings = { }
	for id in Areas.incomplete_relations(map.relations, map.ways):
		if is_valid(area_file(id)):
			rings[id] = area_rings(id, x, y)
		else:
			is_complete = false
	var out = FileAccess.open(out_file,FileAccess.WRITE)
	out.store_16(TWM_ID)
	out.store_8(TWM_VERSION)
	out.store_8(int(literal_buildings))
	out.store_var(BuildingParts.build(map.ways, map.relations, nodes, rect, scale, literal_buildings, part_color))
	out.store_var(Areas.build(map.ways, map.relations, nodes, rect, rings))
	var roads = bridge_map.ways.values().filter(func(way): return way.tags.has("highway"))
	var network = RoadNetwork.build(roads, bridge_map.nodes, map.node_tags, rect, scale, drives_on_left(position.x, position.y), Elevation.build(bridge_map.ways, bridge_map.nodes, TILE_SIZE, scale))
	network.merge(Parking.build(map.ways, map.relations, nodes, rect, scale))
	# Center lines are yellow in the Americas and white almost everywhere else
	network.yellow_center = position.x < -30
	out.store_var(network)
	store_list(out, trees)
	store_list(out, rocks)
	store_list(out, post_boxes)
	store_list(out, fountains)
	out.close()
	return is_complete

func add_item(list, item, min_dist):
	for i in list:
		if (i - item).length() < min_dist:
			return
	list.append(item)

func store_list(out, l):
	out.store_16(l.size())
	for t in l:
		out.store_float(t.x)
		out.store_float(t.y)
