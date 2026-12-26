extends Node

const ZOOM = 16
const TILE_SIZE = 256 * 156412.0 / (1 << ZOOM)

const TWM_ID      = 7938
# Increase this whenever the tile layout changes and cached tiles will be rebuilt
const TWM_VERSION = 5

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

func _ready():
	print(TILE_SIZE)
	pass

func pos2tile(lon, lat):
	var n = 1 << ZOOM
	var x = n * (lon / 360.0 + 0.5)
	var a = lat * PI / 180.0
	var y = n * (1 - (log(tan(a) + 1.0/cos(a)) / PI)) * 0.5
	return Vector2(x, y)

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
	var ways = { }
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
				var pos = pos2tile(float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")))
				pos -= Vector2(x, y)
				pos *= osm.TILE_SIZE
				var id = parser.get_named_attribute_value("id")
				if nodes.has(id):
					print("Duplicate node "+id)
				nodes[id] = pos
				stack.back().pos = pos
			elif name == "way":
				stack.back().id = parser.get_named_attribute_value("id")
				stack.back().nodes = [ ]
				stack.back().type = "none"
				stack.back().tags = { }
				last_node = null
				last_node2 = null
			elif name == "nd":
				var node = nodes[parser.get_named_attribute_value("ref")]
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
					var pos = stack[stack_size-2].pos
					if rect.has_point(pos):
						if k == "natural" && v == "tree":
							add_item(trees, pos, 0.05)
						elif k == "crossing" && v == "traffic_signals":
							add_item(rocks, pos, 0.05)
						elif k == "amenity":
							if v == "post_box":
								add_item(post_boxes, pos, 0.5)
							elif v == "fountain" || v == "drinking_water":
								add_item(fountains, pos, 0.5)
				if stack[stack_size-2].has("tags"):
					stack[stack_size-2].tags[k] = v
				if k == "building":
					stack[stack.size()-2].type = "building"
				elif k == "landuse" && v == "grass" || k == "natural" && v == "grassland":
					stack[stack.size()-2].type = "grassland"
				elif k == "natural" && v == "water" || k == "waterway" || k == "water":
					stack[stack.size()-2].type = "water"
				elif k == "highway":
					stack[stack.size()-2].type = "road"
				elif k == "lanes":
					stack[stack.size()-2].lanes = int(v)
				elif k == "building:levels":
					stack[stack.size()-2].height = int(v)
		elif type == XMLParser.NODE_ELEMENT_END:
			pop_item = true
		if pop_item:
			# Operations that must be executed when exiting an XML node
			if stack.back().name == "way":
				var way_nodes = stack.back().nodes
				if stack.back().type == "building":
					var building_nodes = geometry.fix_polygon(way_nodes)
					if rect.has_point(way_center(building_nodes)):
						var area = geometry.polygon_area(way_nodes)
						if area < 0:
							area = -area
						else:
							geometry.reverse_polygon(way_nodes)
						var height = 0
						if stack.back().has("height"):
							height = stack.back().height
						if int(height) < 1:
							height = floor(0.75*sqrt(sqrt(area)))
						if height > 0 && geometry.polygon_has_problems(building_nodes) == 0:
							var fixed_nodes
							for i in range(10):
								var retry = false
								fixed_nodes = [ ]
								for n in building_nodes:
									fixed_nodes.append(n+0.1*Vector2(randf(), randf()))
								var skeleton = geometry.create_straight_skeleton(building_nodes)
								for p in skeleton:
									if Geometry2D.triangulate_polygon(p).size() == 0:
										retry = true
								if !retry:
									break
							var tags = stack.back().tags
							buildings.append({ height = height, polygon = fixed_nodes, wall_color = part_color(tags, "building"), roof_color = part_color(tags, "roof") })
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
					var road_nodes = way_nodes
					var visible = false
					for n in road_nodes:
						if rect.has_point(n):
							visible = true
							break
					if visible:
						var lanes = 1
						if stack.back().has("lanes"):
							lanes = stack.back().lanes
						roads.append( { nodes = road_nodes, lanes = lanes } )
			stack.pop_back()
	var out = FileAccess.open(out_file,FileAccess.WRITE)
	out.store_16(TWM_ID)
	out.store_8(TWM_VERSION)
	out.store_16(buildings.size())
	for b in buildings:
		out.store_8(b.height)
		out.store_32(b.wall_color.to_rgba32())
		out.store_32(b.roof_color.to_rgba32())
		out.store_16(b.polygon.size())
		for v in b.polygon:
			out.store_float(v.x)
			out.store_float(v.y)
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
	out.store_16(roads.size())
	for r in roads:
		out.store_8(r.lanes)
		out.store_16(r.nodes.size())
		for v in r.nodes:
			out.store_float(v.x)
			out.store_float(v.y)
	store_list(out, trees)
	store_list(out, rocks)
	store_list(out, post_boxes)
	store_list(out, fountains)
	out.close()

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
