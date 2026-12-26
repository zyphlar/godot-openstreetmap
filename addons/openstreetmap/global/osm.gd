extends Node

const ZOOM = 16
const TILE_SIZE = 256 * 156412.0 / (1 << ZOOM)

const TWM_ID      = 7938
# Increase this whenever the tile layout changes and cached tiles will be rebuilt
const TWM_VERSION = 9

# White with zero alpha marks a building part that has no color in OSM
const UNKNOWN_COLOR = Color(1, 1, 1, 0)

# CSS values for names that Godot maps to different X11 shades
const CSS_COLORS = {
	"gray": Color.WEB_GRAY,
	"green": Color.WEB_GREEN,
	"maroon": Color.WEB_MAROON,
	"purple": Color.WEB_PURPLE,
}

# Typical colors for OSM materials, used when a building has no color tag
const MATERIAL_COLORS = {
	"brick": Color("a8553a"),
	"concrete": Color("b0aca4"),
	"copper": Color("6fa58d"),
	"eternit": Color("9a9a96"),
	"glass": Color("9fc0d0"),
	"metal": Color("a5a9ad"),
	"plaster": Color("e8dfcc"),
	"roof_tiles": Color("b5523b"),
	"sandstone": Color("d3b683"),
	"slate": Color("5a6068"),
	"stone": Color("a59c8c"),
	"tar_paper": Color("4a4a4a"),
	"wood": Color("946b45"),
}

const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")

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

# Pass "building" or "roof" as the part to get its color from the tags of a way
func part_color(tags, part: String) -> Color:
	var color = parse_color(tags.get(part+":colour", ""))
	if color == UNKNOWN_COLOR:
		return MATERIAL_COLORS.get(tags.get(part+":material", ""), UNKNOWN_COLOR)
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
	parser.open(f)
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

func gen_twm(in_file, out_file, x, y):
	var parser = XMLParser.new()
	parser.open(in_file)
	var nodes = { }
	var node_tags = { }
	var ways = { }
	var building_relations = [ ]
	var building_ways = { }
	var buildings = [ ]
	var houses = [ ]
	var grasslands = [ ]
	var water = [ ]
	var roads = [ ]
	var trees = [ ]
	var rocks = [ ]
	var post_boxes = [ ]
	var fountains = [ ]
	var stack = [ ]
	var count = 0
	var last_node
	var last_node2
	var rect = Rect2(Vector2(0, 0), Vector2(osm.TILE_SIZE, osm.TILE_SIZE))
	while parser.read() == 0:
		var pop_item = false
		var type = parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			if parser.is_empty():
				pop_item = true
			var name = parser.get_node_name()
			stack.append( { name = name } )
			# Operations that must be executed when entering an XML node
			if name == "node":
				var pos = pos_in_tile(float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")), x, y)
				var id = parser.get_named_attribute_value("id")
				if nodes.has(id):
					print("Duplicate node "+id)
				nodes[id] = pos
				stack.back().pos = pos
				stack.back().id = id
			elif name == "way":
				stack.back().id = parser.get_named_attribute_value("id")
				stack.back().nodes = [ ]
				stack.back().type = "none"
				stack.back().tags = { }
				stack.back().refs = [ ]
				last_node = null
				last_node2 = null
			elif name == "relation":
				stack.back().tags = { }
				stack.back().members = [ ]
			elif name == "member":
				if parser.get_named_attribute_value("type") == "way":
					stack[stack.size()-2].members.append({ id = parser.get_named_attribute_value("ref"), role = parser.get_named_attribute_value("role") })
			elif name == "nd":
				var node = nodes[parser.get_named_attribute_value("ref")]
				stack[stack.size()-2].refs.append(parser.get_named_attribute_value("ref"))
				if last_node == null || (node-last_node).length() > 2:
					if last_node2 != null && abs((last_node - last_node2).angle_to(node-last_node)) < 0.1:
						stack[stack.size()-2].nodes.pop_back()
					else:
						last_node2 = last_node
					last_node = node
					stack[stack.size()-2].nodes.append(node)
			elif name == "tag":
				var stack_size = stack.size()
				var k = parser.get_named_attribute_value("k")
				var v = parser.get_named_attribute_value("v")
				if stack[stack_size-2].has("pos"):
					var id = stack[stack_size-2].id
					if !node_tags.has(id):
						node_tags[id] = { }
					node_tags[id][k] = v
					var pos = stack[stack_size-2].pos
					if rect.has_point(pos):
						if k == "natural" && v == "tree":
							add_item(trees, pos, 0.05)
						elif k == "crossing" && v == "traffic_signals":
							add_item(rocks, pos, 0.05)
						elif k == "amenity":
							if v == "post_box":
								add_item(post_boxes, pos, 0.5)
							elif v == "fountain":
								add_item(fountains, pos, 0.5)
				if stack[stack_size-2].has("tags"):
					stack[stack_size-2].tags[k] = v
				if k == "building" && v != "no":
					stack[stack.size()-2].type = "building"
				elif k == "landuse" && v == "grass" || k == "natural" && v == "grassland":
					stack[stack.size()-2].type = "grassland"
				elif k == "natural" && v == "water" || k == "waterway" || k == "water":
					stack[stack.size()-2].type = "water"
				elif k == "highway":
					stack[stack.size()-2].type = "road"
		elif type == XMLParser.NODE_ELEMENT_END:
			pop_item = true
		if pop_item:
			# Operations that must be executed when exiting an XML node
			if stack.back().name == "relation":
				if stack.back().tags.get("type") == "multipolygon" and !stack.back().tags.has("building:part"):
					building_relations.append(stack.back())
			elif stack.back().name == "way":
				var way_nodes = stack.back().nodes
				ways[stack.back().id] = { refs = stack.back().refs, tags = stack.back().tags }
				if stack.back().type == "building":
					building_ways[stack.back().id] = true
				elif stack.back().type == "grassland":
					var grassland_nodes = geometry.fix_polygon(way_nodes)
					if true || rect.has_point(way_center(grassland_nodes)):
						if geometry.polygon_has_problems(grassland_nodes) == 0:
							grasslands.append(grassland_nodes)
						else:
							print("grassland polygon has problems")
				elif stack.back().type == "water":
					var water_nodes = stack.back().nodes
					if water_nodes.front() == water_nodes.back():
						water_nodes = geometry.clamp_polygon(water_nodes, rect)
						if water_nodes.size() > 0:
							water.append(water_nodes)
				elif stack.back().type == "road":
					roads.append(ways[stack.back().id])
			stack.pop_back()
	for relation in building_relations:
		add_building_relation(buildings, relation, ways, building_ways, nodes, rect)
	for id in building_ways:
		add_building(buildings, simplify_ring(ways[id].refs, nodes), [ ], ways[id].tags, rect)
	var out = FileAccess.open(out_file,FileAccess.WRITE)
	out.store_16(TWM_ID)
	out.store_8(TWM_VERSION)
	out.store_16(buildings.size())
	for b in buildings:
		out.store_8(b.height)
		out.store_32(b.wall_color.to_rgba32())
		out.store_32(b.roof_color.to_rgba32())
		store_polygon(out, b.polygon)
		out.store_16(b.holes.size())
		for hole in b.holes:
			store_polygon(out, hole)
	out.store_16(grasslands.size())
	for g in grasslands:
		out.store_16(g.size())
		for v in g:
			out.store_float(v.x)
			out.store_float(v.y)
	out.store_16(water.size())
	for w in water:
		out.store_16(w.size())
		for v in w:
			out.store_float(v.x)
			out.store_float(v.y)
	var position = tile2pos(x+0.5, y+0.5)
	var network = RoadNetwork.build(roads, nodes, node_tags, rect, 1.0/cos(deg_to_rad(position.y)), drives_on_left(position.x, position.y))
	# Center lines are yellow in the Americas and white almost everywhere else
	network.yellow_center = position.x < -30
	out.store_var(network)
	store_list(out, trees)
	store_list(out, rocks)
	store_list(out, post_boxes)
	store_list(out, fountains)
	out.close()

func store_polygon(out, polygon):
	out.store_16(polygon.size())
	for v in polygon:
		out.store_float(v.x)
		out.store_float(v.y)

# Joins ways end to end into closed rings of node ids, and leaves out rings with members missing from this tile
func assemble_rings(way_refs: Array) -> Array:
	var rings = [ ]
	var remaining = way_refs.filter(func(refs): return refs.size() > 1)
	while !remaining.is_empty():
		var ring = remaining.pop_back().duplicate()
		var extended = true
		while ring[0] != ring[-1] and extended:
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
		if ring[0] == ring[-1] and ring.size() > 3:
			rings.append(ring)
	return rings

# Drops corners that are too close or too flat to matter
func simplify_ring(refs: Array, nodes: Dictionary) -> PackedVector2Array:
	var points = PackedVector2Array()
	for ref in refs:
		var p = nodes[ref]
		if points.is_empty() or (p-points[-1]).length() > 2:
			if points.size() > 1 and abs((points[-1]-points[-2]).angle_to(p-points[-1])) < 0.1:
				points.remove_at(points.size()-1)
			points.append(p)
	if points.size() > 1:
		points = geometry.fix_polygon(points)
	return points

# Adds one building per outer ring, and claims the member ways so they aren't drawn a second time
func add_building_relation(buildings, relation, ways, building_ways, nodes, rect):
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
				if !tags.has("building") and building_ways.has(member.id):
					tags = ways[member.id].tags
	if tags.get("building", "no") == "no":
		return
	var outer_rings = assemble_rings(outer)
	if outer_rings.is_empty():
		return
	for member in relation.members:
		if member.role != "inner":
			building_ways.erase(member.id)
	var holes = [ ]
	for ring in assemble_rings(inner):
		var hole = simplify_ring(ring, nodes)
		if hole.size() > 2:
			holes.append(hole)
	for ring in outer_rings:
		var polygon = simplify_ring(ring, nodes)
		add_building(buildings, polygon, holes.filter(func(hole): return Geometry2D.is_point_in_polygon(way_center(hole), polygon)), tags, rect)

func add_building(buildings, polygon, holes, tags, rect):
	if polygon.size() < 3 or !rect.has_point(way_center(polygon)) or geometry.polygon_has_problems(polygon) > 0:
		return
	var area = geometry.polygon_area(polygon)
	if area > 0:
		geometry.reverse_polygon(polygon)
	for hole in holes:
		area = abs(area)-abs(geometry.polygon_area(hole))
		# Holes wind the other way so that their walls face the courtyard
		if geometry.polygon_area(hole) < 0:
			geometry.reverse_polygon(hole)
	var height = int(tags.get("building:levels", "0"))
	if height < 1:
		height = int(0.75*sqrt(sqrt(abs(area))))
	if height < 1:
		return
	# A tiny offset keeps the roof algorithm away from exact ties
	var fixed_nodes = PackedVector2Array()
	for p in polygon:
		fixed_nodes.append(p+0.1*Vector2(randf(), randf()))
	buildings.append({ height = min(height, 255), polygon = fixed_nodes, holes = holes, wall_color = part_color(tags, "building"), roof_color = part_color(tags, "roof") })

func way_center(points):
	var c = Vector2(0, 0)
	for p in points:
		c += p
	return c / points.size()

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
