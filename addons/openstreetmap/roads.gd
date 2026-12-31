extends MeshInstance3D

# Draws the road network of a tile with its lanes, markings, curbs, sidewalks and crossings

const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Parking = preload("res://addons/openstreetmap/parking.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

@export var material : Material
# Raise this when the ground of your scene hides the roads
@export var base_height : float = 0.01
@export var draw_markings : bool = true

# The alpha of a color tells the shader how to texture it
const PLAIN = 0.0
const SLABS = 0.5
const PAINT = 1.0

const SURFACES = {
	"asphalt": Color(0.23, 0.23, 0.24, PLAIN),
	"concrete": Color(0.56, 0.55, 0.52, PLAIN),
	"paving": Color(0.5, 0.45, 0.41, SLABS),
	"unpaved": Color(0.5, 0.42, 0.31, PLAIN),
}
const SIDEWALK = Color(0.7, 0.69, 0.66, SLABS)
const BIKE_PATH = Color(0.2, 0.37, 0.28, PLAIN)
const BIKE_LANE = Color(0.16, 0.42, 0.28, PLAIN)
const CURB = Color(0.8, 0.79, 0.76, PLAIN)
const WHITE = Color(0.9, 0.9, 0.88, PAINT)
const YELLOW = Color(0.93, 0.68, 0.12, PAINT)
const BLUE = Color(0.12, 0.35, 0.8, PAINT)

# Higher parts hide lower ones, and that's how streets cut through sidewalks
const PARKING_LAYER = -0.005
# Runways cover taxiways, which cover aprons
const AIRFIELD_LAYER = 0.0015
const PATH_LAYER = 0.0
const PATH_MARKING_LAYER = 0.001
# Plazas and footways cover the bike paths they cross, and every surface has a height of its own because equal heights flicker
const PLAZA_LAYERS = { "unpaved": 0.002, "paving": 0.0024, "asphalt": 0.0028, "concrete": 0.0032 }
const FOOTWAY_LAYERS = { "unpaved": 0.0036, "paving": 0.0054, "asphalt": 0.0072, "concrete": 0.009 }
# Footways of one surface that overlap differ by this for every order, and FOOTWAY_ORDERS of them have to fit between two surfaces
const FOOTWAY_STEP = 0.0003
const SIDEWALK_LAYER = 0.012
const CURB_LAYER = 0.018
# Asphalt covers all other surfaces where two roads meet, and ramps stay below the road they join
const SERVICE_LAYERS = { "unpaved": 0.0205, "paving": 0.0212, "concrete": 0.022, "asphalt": 0.024 }
const RAMP_LAYERS = { "unpaved": 0.0252, "paving": 0.0256, "concrete": 0.026, "asphalt": 0.0264 }
const ROAD_LAYERS = { "unpaved": 0.027, "paving": 0.0277, "concrete": 0.0284, "asphalt": 0.03 }
const BIKE_LANE_LAYER = 0.032
# Barriers beside bike lanes, in meters
const BARRIER_WIDTH = 0.3
const POST_HEIGHT = 0.9
const POST_SPACING = 4.0
# Lane lines stop where they would move sideways by more than this per meter, and need this many meters to start again
const MAX_SWERVE = 0.15
const MIN_LINE = 6.0
const JUNCTION_LAYERS = { "unpaved": 0.0273, "paving": 0.028, "concrete": 0.0288, "asphalt": 0.034 }
const MARKING_LAYER = 0.04
const BRIDGE_LAYER = 0.046
# Helipads cover the roads and markings they lie on
const PAD_LAYER = 0.042
const PAD_MARKING_LAYER = 0.0445
# Pads on roofs are this many meters higher than the roof
const ROOF_GAP = 0.08

const LINE_WIDTH = 0.12
# Markings are never further than this from the middle of their road, in meters
const SLOPE_REACH = 12.0
# Curbs and the sidewalks behind them are this many meters higher than the road, and nothing collides with them
const CURB_HEIGHT = 0.12
const CURB_FACE = Color(0.52, 0.51, 0.49, PLAIN)
const ARROW_THROUGH = [ [ -0.09, 0.0, 0.09, 0.0, 0.09, 2.3, -0.09, 2.3 ], [ -0.4, 2.2, 0.4, 2.2, 0.0, 3.6 ] ]
const ARROW_LEFT = [ [ -0.09, 0.0, 0.09, 0.0, 0.09, 1.5, -0.09, 1.3 ], [ -0.09, 1.3, 0.09, 1.5, -0.45, 2.3, -0.45, 1.8 ], [ -0.45, 1.45, -0.45, 2.65, -1.05, 2.05 ] ]
const BIKE_FRAME = [ -0.35, 0.3, -0.12, 0.95, -0.12, 0.95, 0.2, 0.95, 0.2, 0.95, 0.35, 0.3, -0.12, 0.95, 0.0, 0.3, 0.0, 0.3, 0.2, 0.95, -0.35, 0.3, 0.0, 0.3, 0.2, 0.95, 0.16, 1.25, 0.16, 1.25, 0.32, 1.25, -0.12, 0.95, -0.16, 1.15, -0.26, 1.15, -0.06, 1.15 ]

var vertices : PackedVector3Array
var colors : PackedColorArray
var uvs : PackedVector2Array
var scale_factor = 1.0
var height = 0.0
# The shader sorts surfaces by their height above this, so set it for everything that has a height of its own
var ground = 0.0
var sort_layers
# Triangles of bridges and ramps stay straight, and all others follow the bends of the ground
var bend_kinds = PackedByteArray()
var is_bridge = false
# Set this to a raised piece, and everything that gets added follows its slope
var slope_piece = null
var slope_index = 0

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var network = data.road_network
	scale_factor = network.scale
	vertices = PackedVector3Array()
	colors = PackedColorArray()
	uvs = PackedVector2Array()
	sort_layers = PackedVector2Array()
	bend_kinds = PackedByteArray()
	is_bridge = false
	ground = base_height
	for lot in network.lots:
		height = base_height+PARKING_LAYER+AIRFIELD_LAYER*lot.get("order", 0)
		for piece in lot.pieces:
			var corners = Geometry2D.triangulate_polygon(piece)
			for i in range(0, corners.size(), 3):
				# Lots are a bit lighter than the aisles that lead through them
				add_triangle(piece[corners[i]], piece[corners[i+1]], piece[corners[i+2]], SURFACES[lot.surface].lightened(0.08))
	if draw_markings:
		height = base_height+MARKING_LAYER
		for space in network.spaces:
			for i in range(space.points.size()):
				add_line(space.points[i-1], space.points[i], 0.1*scale_factor, BLUE if space.disabled else WHITE)
			if space.disabled and space.points.size() == 4:
				add_wheelchair(space.points)
		for line in network.field_lines:
			add_line(line.from, line.to, line.width, YELLOW if line.is_yellow else WHITE)
		for aisle in network.access_aisles:
			add_access_aisle(aisle)
		for i in range(0, network.space_lines.size(), 2):
			add_line(network.space_lines[i], network.space_lines[i+1], 0.1*scale_factor, WHITE)
	for area in network.areas:
		height = base_height+PLAZA_LAYERS[area.surface]
		var indexes = Geometry2D.triangulate_polygon(area.points)
		for i in range(0, indexes.size(), 3):
			add_triangle(area.points[indexes[i]], area.points[indexes[i+1]], area.points[indexes[i+2]], SURFACES[area.surface])
	for piece in network.pieces:
		is_bridge = false
		slope_piece = piece if piece.is_raised else null
		slope_index = 0
		ground = base_height+piece.layer*BRIDGE_LAYER
		add_piece(piece)
		if draw_markings and piece.level != Network.PATH:
			height = base_height+MARKING_LAYER+piece.layer*BRIDGE_LAYER
			add_markings(piece, network.drive_on_left, network.yellow_center)
		elif draw_markings and is_bike_path(piece):
			height = base_height+PATH_MARKING_LAYER+piece.layer*BRIDGE_LAYER
			add_bike_path_markings(piece, YELLOW if network.yellow_center else WHITE)
	slope_piece = null
	for junction in network.junctions:
		ground = base_height+junction.layer*BRIDGE_LAYER
		is_bridge = junction.is_raised
		add_junction(junction)
	for pad in network.pads:
		add_pad(pad, data.terrain)
	if vertices.is_empty():
		return null
	var normals = PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var surface_array = []
	surface_array.resize(Mesh.ARRAY_MAX)
	surface_array[Mesh.ARRAY_VERTEX] = vertices
	surface_array[Mesh.ARRAY_NORMAL] = normals
	surface_array[Mesh.ARRAY_COLOR] = colors
	surface_array[Mesh.ARRAY_TEX_UV] = uvs
	surface_array[Mesh.ARRAY_TEX_UV2] = sort_layers
	surface_array = data.terrain.drape(surface_array, bend_kinds)
	var result = ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_array)
	result.surface_set_material(0, material)
	return result

func add_pad(pad, terrain):
	is_bridge = pad.roof > 0 or pad.has("level")
	ground = base_height
	var first = vertices.size()
	height = base_height+PAD_LAYER
	var corners = Geometry2D.triangulate_polygon(pad.circle)
	for i in range(0, corners.size(), 3):
		add_triangle(pad.circle[corners[i]], pad.circle[corners[i+1]], pad.circle[corners[i+2]], SURFACES[pad.surface])
	if draw_markings:
		height = base_height+PAD_MARKING_LAYER
		for line in pad.lines:
			add_line(line.from, line.to, line.width, YELLOW if line.is_yellow else WHITE)
	# Roofs and level pads have one height, and everything else follows the ground
	for i in range(first, vertices.size()) if is_bridge else [ ]:
		vertices[i].y += pad.get("level", pad.roof+ROOF_GAP*scale_factor)-terrain.ground_at(Vector2(vertices[i].x, vertices[i].z))
	height = base_height+PAD_LAYER
	var skirt = pad.get("skirt", PackedVector3Array())
	for i in range(0, skirt.size(), 3):
		var places = range(3).map(func(k): return Vector2(skirt[i+k].x, skirt[i+k].z))
		var raises = range(3).map(func(k): return skirt[i+k].y-terrain.ground_at(places[k]))
		add_triangle(places[0], places[1], places[2], SURFACES[pad.surface], Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector3(raises[0], raises[1], raises[2]))

# The first two corners are where cars drive in, and drivers see the symbol upright from there
func add_wheelchair(points: PackedVector2Array):
	var back = 0.5*(points[2]+points[3]-points[0]-points[1])
	var across = Network._normal(back.normalized())
	var size = min(1.6*scale_factor, 0.7*points[0].distance_to(points[1]), 0.5*back.length())
	var transform = Transform2D(size*across, -size*back.normalized(), 0.25*(points[0]+points[1]+points[2]+points[3])-0.5*size*across+0.5*size*back.normalized())
	var frame = [ Vector2(-0.12, -0.12), Vector2(1.12, -0.12), Vector2(1.12, 1.12), Vector2(-0.12, 1.12) ].map(func(p): return transform*p)
	add_triangle(frame[0], frame[1], frame[2], BLUE)
	add_triangle(frame[0], frame[2], frame[3], BLUE)
	height += 0.002
	for stroke in Parking.SYMBOL:
		for i in range(0, stroke.size()-2, 2):
			var a = transform*Vector2(stroke[i], stroke[i+1])
			var b = transform*Vector2(stroke[i+2], stroke[i+3])
			var overlap = 0.04*size*(b-a).normalized()
			add_line(a-overlap, b+overlap, 0.1*size, WHITE)
	height -= 0.002

# Keeps the space for ramps and doors beside a disabled space free
func add_access_aisle(points: PackedVector2Array):
	for i in range(4):
		add_line(points[i-1], points[i], 0.1*scale_factor, BLUE)
	var width = points[0].distance_to(points[1])
	var length = points[1].distance_to(points[2])
	var spacing = 0.9*scale_factor
	for i in range(1, int((length+width)/spacing)+1):
		# Stripes run at 45 degrees and end at the lines around them
		var from = i*spacing
		var a = points[0].lerp(points[3], from/length) if from < length else points[3].lerp(points[2], (from-length)/width)
		var b = points[0].lerp(points[1], from/width) if from < width else points[1].lerp(points[2], (from-width)/length)
		add_line(a, b, 0.1*scale_factor, BLUE)

# Pass raises for the height of every corner above the ground when it isn't that of the slope piece
func add_triangle(a: Vector2, b: Vector2, c: Vector2, color: Color, uv_a = Vector2.ZERO, uv_b = Vector2.ZERO, uv_c = Vector2.ZERO, raises = Vector3.ZERO):
	if slope_piece != null and raises == Vector3.ZERO:
		raises = Vector3(slope_height(a), slope_height(b), slope_height(c))
		is_bridge = !Network.is_low(slope_piece, slope_index)
	bend_kinds.append(Terrain.STIFF if is_bridge else Terrain.BENDS)
	vertices.append(Vector3(a.x, height+raises.x, a.y))
	uvs.append(uv_a)
	if (b-a).cross(c-a) > 0:
		vertices.append(Vector3(b.x, height+raises.y, b.y))
		vertices.append(Vector3(c.x, height+raises.z, c.y))
		uvs.append(uv_b)
		uvs.append(uv_c)
	else:
		vertices.append(Vector3(c.x, height+raises.z, c.y))
		vertices.append(Vector3(b.x, height+raises.y, b.y))
		uvs.append(uv_c)
		uvs.append(uv_b)
	for i in range(3):
		colors.append(color)
		sort_layers.append(Vector2(height-ground, 0))

func slope_height(p: Vector2) -> float:
	var positions = slope_piece.positions
	var last = positions.size()-2
	# Neighboring points usually lie on the same segment, and the search only looks further when they don't
	var i = min(slope_index, last)
	var nearest = segment_distance(positions, i, p)
	for step in [ -1, 1 ]:
		while i+step >= 0 and i+step <= last and segment_distance(positions, i+step, p) < nearest:
			i += step
			nearest = segment_distance(positions, i, p)
	if nearest > SLOPE_REACH*SLOPE_REACH*scale_factor*scale_factor:
		for j in range(last+1):
			if segment_distance(positions, j, p) < nearest:
				i = j
				nearest = segment_distance(positions, j, p)
	slope_index = i
	var a = positions[i]
	var along = positions[i+1]-a
	var t = clamp((p-a).dot(along)/along.length_squared(), 0.0, 1.0)
	var offset = (p-a-t*along).dot(Network._normal(along.normalized()))
	return lerp(slope_piece.heights[i]+offset*slope_piece.tilts[i], slope_piece.heights[i+1]+offset*slope_piece.tilts[i+1], t)+Network.slant_at(slope_piece, i, t, p)

func segment_distance(positions: PackedVector2Array, i: int, p: Vector2) -> float:
	return p.distance_squared_to(Geometry2D.get_closest_point_to_segment(p, positions[i], positions[i+1]))

func add_line(a: Vector2, b: Vector2, width: float, color: Color):
	var side = 0.5*width*(b-a).normalized().orthogonal()
	add_triangle(a-side, a+side, b+side, color)
	add_triangle(a-side, b+side, b-side, color)

# Fills the piece between two lane edges, each with an extra offset
func add_strip(piece, from: float, to: float, left: int, left_extra: float, right: int, right_extra: float, color: Color, needs_width = false):
	var s = piece.s
	for i in range(max(0, s.bsearch(from, false)-1), s.size()-1):
		if s[i] >= to:
			break
		if !piece.visible[i] or s[i+1] <= from:
			continue
		var t0 = max(0.0, (from-s[i])/(s[i+1]-s[i]))
		var t1 = min(1.0, (to-s[i])/(s[i+1]-s[i]))
		var bounds0 = piece.bounds[i]
		var bounds1 = piece.bounds[i+1]
		# Lines beside a lane that has barely opened up would run into each other
		if needs_width and min(bounds0[left+1]-bounds0[left], bounds0[left]-bounds0[left-1]) < 1.2*scale_factor:
			continue
		var p0 = piece.positions[i].lerp(piece.positions[i+1], t0)
		var p1 = piece.positions[i].lerp(piece.positions[i+1], t1)
		var n0 = piece.offsets[i].lerp(piece.offsets[i+1], t0)
		var n1 = piece.offsets[i].lerp(piece.offsets[i+1], t1)
		var l0 = lerp(bounds0[left], bounds1[left], t0)+left_extra
		var l1 = lerp(bounds0[left], bounds1[left], t1)+left_extra
		var r0 = lerp(bounds0[right], bounds1[right], t0)+right_extra
		var r1 = lerp(bounds0[right], bounds1[right], t1)+right_extra
		var u0 = lerp(s[i], s[i+1], t0)/scale_factor
		var u1 = lerp(s[i], s[i+1], t1)/scale_factor
		var v = (r0-l0)/scale_factor
		var h0 = lerp(piece.heights[i], piece.heights[i+1], t0)
		var h1 = lerp(piece.heights[i], piece.heights[i+1], t1)
		var tilt0 = lerp(piece.tilts[i], piece.tilts[i+1], t0)
		var tilt1 = lerp(piece.tilts[i], piece.tilts[i+1], t1)
		var corners = [ p0+n0*l0, p0+n0*r0, p1+n1*r1, p1+n1*l1 ]
		var raises = [ h0+l0*tilt0, h0+r0*tilt0, h1+r1*tilt1, h1+l1*tilt1 ]
		for j in range(4 if piece.is_raised else 0):
			raises[j] += Network.slant_at(piece, i, t0 if j < 2 else t1, corners[j])
		is_bridge = piece.is_raised and !Network.is_low(piece, i)
		add_triangle(corners[0], corners[1], corners[2], color, Vector2(u0, 0), Vector2(u0, v), Vector2(u1, v), Vector3(raises[0], raises[1], raises[2]))
		add_triangle(corners[0], corners[2], corners[3], color, Vector2(u0, 0), Vector2(u1, v), Vector2(u1, 0), Vector3(raises[0], raises[2], raises[3]))

func add_piece(piece):
	# Tucks both ends under the junctions so that no ground shows through the seams
	var start = max(0.0, piece.start_cut-0.4*scale_factor)
	var end = min(piece.length, piece.length-piece.end_cut+0.4*scale_factor)
	var bridge = base_height+piece.layer*BRIDGE_LAYER
	var first = piece.roadway.x
	var last = piece.roadway.y
	var curb = Network.CURB_WIDTH*scale_factor
	if piece.level != Network.PATH:
		for side in range(2):
			var edge = last if side == 1 else first
			var outer = piece.lanes.size() if side == 1 else 0
			var from = start
			var covered = piece.covered_curbs[side]
			for gap in curb_gaps(piece.curb_gaps[side]+covered, end):
				for is_raised in [ true, false ]:
					var to = min(gap.x if is_raised else gap.y, end)
					if to <= from:
						continue
					if !is_raised and covered.any(func(other): return other.x < 0.5*(from+to) and other.y > 0.5*(from+to)):
						from = to
						continue
					var rise = CURB_HEIGHT*scale_factor if is_raised and piece.curbs[side] else 0.0
					height = bridge+SIDEWALK_LAYER+rise
					if edge != outer:
						add_strip(piece, from, to, min(edge, outer), 0.0, max(edge, outer), 0.0, SIDEWALK)
					if piece.curbs[side]:
						height = bridge+CURB_LAYER+rise
						add_strip(piece, from, to, edge, -curb if side == 0 else 0.0, edge, curb if side == 1 else 0.0, CURB)
						if is_raised:
							height = bridge
							add_curb_faces(piece, from, to, edge, outer, 1.0 if side == 1 else -1.0, rise+CURB_LAYER)
					from = to
		height = bridge+(SERVICE_LAYERS if piece.level != Network.ROAD else RAMP_LAYERS if piece.is_link else ROAD_LAYERS)[piece.surface]
	else:
		height = bridge+(PATH_LAYER if is_bike_path(piece) else FOOTWAY_LAYERS[piece.surface]+piece.order*FOOTWAY_STEP)
	var color = SURFACES[piece.surface]
	if is_bike_path(piece) and !is_shared_path(piece):
		# People walk on a part of their own on some paths
		for i in range(first, last):
			add_strip(piece, start, end, i, 0.0, i+1, 0.0, SIDEWALK if piece.lanes[i].type == Lanes.FOOTWAY else BIKE_PATH)
		return
	if piece.level == Network.PATH and piece.surface == "concrete":
		color = SIDEWALK
	add_strip(piece, start, end, first, 0.0, last, 0.0, color)

# True for paved paths that are built for bicycles, even when people walk on them too
func is_bike_path(piece) -> bool:
	return piece.level == Network.PATH and piece.is_cycleway and piece.surface != "unpaved"

# True for paths where bicycles and people mix
func is_shared_path(piece) -> bool:
	return !piece.lanes.any(func(lane): return lane.type == Lanes.BIKING)

func add_bike_path_markings(piece, center_color: Color):
	var spacing = 40.0*scale_factor
	var s = 3.0*scale_factor
	var bike_lanes = range(piece.lanes.size()).filter(func(i): return piece.lanes[i].type != Lanes.FOOTWAY)
	if bike_lanes.is_empty():
		bike_lanes = [ 0 ]
	var is_two_way = piece.lanes.size() == 1 or piece.lanes[bike_lanes[0]].forward != piece.lanes[bike_lanes[-1]].forward
	while is_two_way and s < piece.length:
		var to = min(s+1.0*scale_factor, piece.length)
		if Network.is_visible_at(piece, s):
			var middle = 0.5*(edge_offset(piece, bike_lanes[0], s)+edge_offset(piece, bike_lanes[-1]+1, s))
			add_line(Network.point_at(piece, s, middle), Network.point_at(piece, to, middle), 0.1*scale_factor, center_color)
		s += 3.0*scale_factor
	for i in range(piece.lanes.size()):
		if i > 0 and (piece.lanes[i].type == Lanes.FOOTWAY) != (piece.lanes[i-1].type == Lanes.FOOTWAY):
			add_edge_line(piece, i, 0.0, WHITE, 0.0, piece.length, 0.0, 0.0, LINE_WIDTH, false)
		if piece.lanes.size() > 1 and piece.lanes[i].type == Lanes.BIKING:
			s = 6.0*scale_factor
			while s < piece.length-3.0*scale_factor:
				add_bike(piece, i, s)
				s += spacing

# Returns sorted gaps without overlaps, and an empty one at the end closes the last stretch
func curb_gaps(gaps: Array, end: float) -> Array:
	var sorted = gaps.duplicate()
	sorted.sort_custom(func(a, b): return a.x < b.x)
	var result = [ ]
	for gap in sorted:
		if !result.is_empty() and gap.x < result[-1].y+0.5*scale_factor:
			result[-1].y = max(result[-1].y, gap.y)
		else:
			result.append(gap)
	result.append(Vector2(end, end))
	return result

# Draws a vertical quad that can be seen from both sides
func add_face(a: Vector2, b: Vector2, raise_a: float, raise_b: float, top: float, color = CURB_FACE):
	var corners = [ Vector3(a.x, height+raise_a, a.y), Vector3(b.x, height+raise_b, b.y), Vector3(b.x, height+raise_b+top, b.y), Vector3(a.x, height+raise_a+top, a.y) ]
	bend_kinds.append_array([ Terrain.STIFF, Terrain.STIFF, Terrain.STIFF, Terrain.STIFF ] if is_bridge else [ Terrain.BENDS, Terrain.BENDS, Terrain.MIRRORED, Terrain.MIRRORED ])
	for i in [ 0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2 ]:
		vertices.append(corners[i])
		uvs.append(Vector2.ZERO)
		colors.append(color)
		sort_layers.append(Vector2.ZERO)

func add_curb_faces(piece, from: float, to: float, edge: int, outer: int, side: float, top: float):
	var behind = side*Network.CURB_WIDTH*scale_factor
	for i in range(max(0, piece.s.bsearch(from, false)-1), piece.s.size()-1):
		if piece.s[i] >= to:
			break
		if !piece.visible[i] or piece.s[i+1] <= from:
			continue
		var s0 = max(from, piece.s[i])
		var s1 = min(to, piece.s[i+1])
		var h0 = Network.height_at(piece, s0, piece.bounds[i][edge])
		var h1 = Network.height_at(piece, s1, piece.bounds[i+1][edge])
		is_bridge = piece.is_raised and !Network.is_low(piece, i)
		add_face(lane_edge(piece, i, edge, s0, 0.0), lane_edge(piece, i, edge, s1, 0.0), h0, h1, top)
		# The back shows behind the sidewalk, or behind the curb without one
		var back = behind if edge == outer else 0.0
		add_face(lane_edge(piece, i, outer, s0, back), lane_edge(piece, i, outer, s1, back), h0, h1, top)

# Stands a low curb or a row of posts in the buffer beside a bike lane, and leaves room at driveways and crossings. Cars can drive over both
func add_barrier(piece, lane: int, start: float, end: float):
	var barrier = piece.lanes[lane].barrier
	if barrier == "":
		return
	var marking_height = height
	var side = 1 if 2*lane+1 > piece.roadway.x+piece.roadway.y else 0
	var from = start+scale_factor
	for gap in curb_gaps(piece.curb_gaps[side]+piece.gaps, end-scale_factor):
		var to = min(gap.x, end-scale_factor)
		if barrier == "curb" and to-from > scale_factor:
			for i in range(piece.s.size()-1):
				var s0 = max(from, piece.s[i])
				var s1 = min(to, piece.s[i+1])
				if s1 <= s0 or !piece.visible[i]:
					continue
				var middle0 = lerp(piece.bounds[i][lane], piece.bounds[i][lane+1], 0.5)-piece.bounds[i][lane]
				var h0 = Network.height_at(piece, s0, piece.bounds[i][lane]+middle0)
				var h1 = Network.height_at(piece, s1, piece.bounds[i+1][lane]+middle0)
				is_bridge = piece.is_raised and !Network.is_low(piece, i)
				for across in [ middle0-0.5*BARRIER_WIDTH*scale_factor, middle0+0.5*BARRIER_WIDTH*scale_factor ]:
					add_face(lane_edge(piece, i, lane, s0, across), lane_edge(piece, i, lane, s1, across), h0, h1, CURB_HEIGHT*scale_factor)
				height = marking_height+CURB_HEIGHT*scale_factor
				add_strip(piece, s0, s1, lane, middle0-0.5*BARRIER_WIDTH*scale_factor, lane, middle0+0.5*BARRIER_WIDTH*scale_factor, CURB)
				height = marking_height
		elif barrier == "posts":
			var s = from+scale_factor
			while s < to:
				var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
				if piece.visible[i]:
					var h = Network.height_at(piece, s, 0.5*(piece.bounds[i][lane]+piece.bounds[i][lane+1]))
					is_bridge = piece.is_raised and !Network.is_low(piece, i)
					var transform = lane_transform(piece, lane, s)
					for k in range(4):
						var corner = Vector2(0.05, 0.05).rotated(0.5*PI*k)
						add_face(transform*corner, transform*corner.orthogonal(), h, h, POST_HEIGHT*scale_factor, WHITE)
				s += POST_SPACING*scale_factor
		from = gap.y

# Returns a point on a lane edge between two neighboring stations
func lane_edge(piece, i: int, edge: int, s: float, extra: float) -> Vector2:
	var t = (s-piece.s[i])/(piece.s[i+1]-piece.s[i])
	return piece.positions[i].lerp(piece.positions[i+1], t)+(lerp(piece.bounds[i][edge], piece.bounds[i+1][edge], t)+extra)*piece.offsets[i].lerp(piece.offsets[i+1], t)

func add_junction(junction):
	var bridge = base_height+junction.layer*BRIDGE_LAYER
	for corner in junction.corners:
		var rise = CURB_HEIGHT*scale_factor if corner.curb or corner.has_curb else 0.0
		for i in range(corner.inner.size()-1):
			var color = CURB if corner.curb else SIDEWALK
			var h0 = corner.inner_heights[i] if junction.is_raised else 0.0
			var h1 = corner.inner_heights[i+1] if junction.is_raised else 0.0
			var outer0 = corner.outer_heights[i] if junction.is_raised else 0.0
			var outer1 = corner.outer_heights[i+1] if junction.is_raised else 0.0
			if rise > 0:
				height = bridge
				if corner.curb:
					add_face(corner.inner[i], corner.inner[i+1], h0, h1, rise+CURB_LAYER)
				add_face(corner.outer[i], corner.outer[i+1], outer0, outer1, rise+(CURB_LAYER if corner.curb else SIDEWALK_LAYER))
			height = bridge+rise+(CURB_LAYER if corner.curb else SIDEWALK_LAYER)
			add_triangle(corner.inner[i], corner.outer[i], corner.outer[i+1], color, Vector2(i, 0), Vector2(i, 1.8), Vector2(i+1, 1.8), Vector3(h0, outer0, outer1))
			add_triangle(corner.inner[i], corner.outer[i+1], corner.inner[i+1], color, Vector2(i, 0), Vector2(i+1, 1.8), Vector2(i+1, 0), Vector3(h0, outer1, h1))
	height = bridge+JUNCTION_LAYERS[junction.surface]
	var count = junction.outline.size()
	var rings = junction.heights.size()-1 if junction.is_raised else 1
	for i in range(count):
		var j = (i+1)%count
		for ring in range(rings):
			var a = junction.center.lerp(junction.outline[i], float(ring)/rings)
			var b = junction.center.lerp(junction.outline[i], (ring+1.0)/rings)
			var c = junction.center.lerp(junction.outline[j], (ring+1.0)/rings)
			var d = junction.center.lerp(junction.outline[j], float(ring)/rings)
			var h = [ junction.heights[ring][i], junction.heights[ring+1][i], junction.heights[ring+1][j], junction.heights[ring][j] ] if junction.is_raised else [ 0.0, 0.0, 0.0, 0.0 ]
			add_triangle(a, b, c, SURFACES[junction.surface], Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector3(h[0], h[1], h[2]))
			if ring > 0:
				add_triangle(a, c, d, SURFACES[junction.surface], Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector3(h[0], h[2], h[3]))

# Returns the stretches of a piece where lane markings aren't interrupted by crossings
func marked_ranges(piece, from: float, to: float) -> Array:
	var ranges = [ ]
	var gaps = piece.gaps.duplicate()
	gaps.sort_custom(func(a, b): return a.x < b.x)
	for gap in gaps:
		if gap.x > from:
			ranges.append(Vector2(from, min(gap.x, to)))
		from = max(from, gap.y)
	if from < to:
		ranges.append(Vector2(from, to))
	return ranges

# Leaves out the stretches where a lane edge swerves, and the scraps of line between them
func calm_ranges(piece, edge: int, from: float, to: float) -> Array:
	var ranges = [ ]
	var start = from
	for i in range(piece.s.size()-1):
		if piece.s[i+1] <= from or piece.s[i] >= to:
			continue
		var length = piece.s[i+1]-piece.s[i]
		if length > 0 and abs(piece.bounds[i+1][edge]-piece.bounds[i][edge]) > MAX_SWERVE*length:
			ranges.append(Vector2(start, piece.s[i]))
			start = piece.s[i+1]
	if ranges.is_empty():
		return [ Vector2(from, to) ]
	ranges.append(Vector2(start, to))
	return ranges.filter(func(r): return r.y-r.x > MIN_LINE*scale_factor)

# Draws along a lane edge, and a dash of zero makes the line solid
func add_edge_line(piece, edge: int, offset: float, color: Color, from: float, to: float, dash = 0.0, gap = 0.0, width = LINE_WIDTH, needs_width = true):
	offset *= scale_factor
	var half = 0.5*width*scale_factor
	var inner = edge > 0 and edge < piece.lanes.size() and needs_width
	var ranges = marked_ranges(piece, from, to)
	if edge > piece.roadway.x and edge < piece.roadway.y:
		var calm = [ ]
		for r in ranges:
			calm.append_array(calm_ranges(piece, edge, r.x, r.y))
		ranges = calm
	for r in ranges:
		if dash == 0:
			add_strip(piece, r.x, r.y, edge, offset-half, edge, offset+half, color, inner)
			continue
		var s = r.x
		while s < r.y:
			add_strip(piece, s, min(s+dash*scale_factor, r.y), edge, offset-half, edge, offset+half, color, inner)
			s += (dash+gap)*scale_factor

func add_markings(piece, drive_on_left: bool, yellow_center: bool):
	var lanes = piece.lanes
	var first = piece.roadway.x
	var last = piece.roadway.y
	var start = piece.mark_start
	var end = piece.mark_end
	for crossing in piece.crossings:
		add_crossing(piece, crossing)
	for stop in piece.stops:
		add_stop_line(piece, stop)
	for i in range(first, last):
		if lanes[i].is_shared:
			for s in range(int(start+12*scale_factor), int(end-8*scale_factor), int(70*scale_factor)):
				add_sharrow(piece, i, s)
	if !piece.painted:
		return
	var center_color = YELLOW if yellow_center else WHITE
	for edge in range(first+1, last):
		add_lane_divider(piece, edge, lanes[edge-1], lanes[edge], start, end, center_color, yellow_center)
	var travel = Network._travel_range(piece)
	for side in range(2):
		var edge = travel[side]
		var has_shoulder = edge != piece.roadway[side]
		if piece.edge_lines or (has_shoulder and piece.marked):
			var offset = 0.0 if has_shoulder else 0.25 if side == 0 else -0.25
			var covered = piece.covered_lines[side]
			var from = ([ start ]+covered.filter(func(other): return other.x <= start).map(func(other): return other.y)).max()
			var to = ([ end ]+covered.filter(func(other): return other.y >= end).map(func(other): return other.x)).min()
			if from < to:
				add_edge_line(piece, edge, offset, center_color if piece.oneway and drive_on_left == (side == 1) else WHITE, from, to, 0.0, 0.0, LINE_WIDTH, !has_shoulder)
	for i in range(first, last):
		var lane = lanes[i]
		if lane.type == Lanes.PARKING:
			add_parking(piece, i, start, end)
		elif lane.type == Lanes.BIKING:
			var marking_height = height
			height += BIKE_LANE_LAYER-MARKING_LAYER
			for r in marked_ranges(piece, start, end):
				add_strip(piece, r.x, r.y, i, 0.0, i+1, 0.0, BIKE_LANE)
			height = marking_height
			for s in range(int(start+4*scale_factor), int(end-3*scale_factor), int(60*scale_factor)):
				add_bike(piece, i, s)
		elif lane.type == Lanes.BUFFER:
			for s in range(int(start+2*scale_factor), int(end-2*scale_factor), int(3*scale_factor)):
				add_line(lane_point(piece, i, s, 0.0), lane_point(piece, i, s+scale_factor, 1.0), 0.15*scale_factor, WHITE)
			add_barrier(piece, i, start, end)
		if !lane.turns.is_empty() and lane.type != Lanes.PARKING:
			for distance in [ 10.0, 32.0 ]:
				if end-start > (distance+6.0)*scale_factor:
					var s = end-distance*scale_factor if lane.forward else start+distance*scale_factor
					add_turn_arrows(piece, i, s)

func add_lane_divider(piece, edge, a, b, start, end, center_color, yellow_center):
	var dash = 3.0
	var gap = 6.0
	if a.type == Lanes.SHOULDER or b.type == Lanes.SHOULDER:
		return
	elif a.type == Lanes.BUFFER or b.type == Lanes.BUFFER:
		add_edge_line(piece, edge, 0.0, WHITE, start, end, 0.0, 0.0, LINE_WIDTH, false)
	elif a.type == Lanes.BIKING and b.type == Lanes.BIKING:
		add_edge_line(piece, edge, 0.0, center_color, start, end, 1.0, 2.0)
	elif a.type == Lanes.BIKING or b.type == Lanes.BIKING:
		add_edge_line(piece, edge, 0.0, WHITE, start, end)
	elif a.type == Lanes.PARKING or b.type == Lanes.PARKING or !piece.marked:
		return
	elif a.type == Lanes.SHARED_LEFT_TURN or b.type == Lanes.SHARED_LEFT_TURN:
		var inside = 0.12 if b.type == Lanes.SHARED_LEFT_TURN else -0.12
		add_edge_line(piece, edge, -inside, center_color, start, end)
		add_edge_line(piece, edge, inside, center_color, start, end, dash, gap)
	elif a.forward != b.forward:
		if piece.busy:
			add_edge_line(piece, edge, -0.12, center_color, start, end, 0.0, 0.0, LINE_WIDTH, false)
			add_edge_line(piece, edge, 0.12, center_color, start, end, 0.0, 0.0, LINE_WIDTH, false)
		else:
			add_edge_line(piece, edge, 0.0, center_color, start, end, dash, gap, LINE_WIDTH, false)
	elif a.type != b.type:
		add_edge_line(piece, edge, 0.0, WHITE, start, end)
	else:
		# Turn lanes get a solid line where drivers shouldn't change lanes anymore
		var solid = 0.0 if a.turns.is_empty() and b.turns.is_empty() else min(20.0*scale_factor, 0.5*(end-start))
		if a.forward:
			add_edge_line(piece, edge, 0.0, WHITE, start, end-solid, dash, gap)
			add_edge_line(piece, edge, 0.0, WHITE, end-solid, end)
		else:
			add_edge_line(piece, edge, 0.0, WHITE, start+solid, end, dash, gap)
			add_edge_line(piece, edge, 0.0, WHITE, start, start+solid)

# Returns a point in a lane where across goes from zero at its left edge to one at its right edge
func lane_point(piece, lane: int, s: float, across: float) -> Vector2:
	return Network.point_at(piece, s, lerp(edge_offset(piece, lane, s), edge_offset(piece, lane+1, s), across))

func edge_offset(piece, edge: int, s: float) -> float:
	var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
	return lerp(piece.bounds[i][edge], piece.bounds[i+1][edge], (s-piece.s[i])/(piece.s[i+1]-piece.s[i]))

func lane_width(piece, lane: int, s: float) -> float:
	return edge_offset(piece, lane+1, s)-edge_offset(piece, lane, s)

func add_crossing(piece, crossing):
	var s = crossing.position
	if !Network.is_visible_at(piece, s):
		return
	var half = 0.5*Network.CROSSING_WIDTH*scale_factor
	var from = max(0.0, s-half)
	var to = min(piece.length, s+half)
	var left = edge_offset(piece, piece.roadway.x, s)+0.2*scale_factor
	var right = edge_offset(piece, piece.roadway.y, s)-0.2*scale_factor
	if crossing.style == "lines":
		for end in [ from, to ]:
			add_line(Network.point_at(piece, end, left), Network.point_at(piece, end, right), 0.3*scale_factor, WHITE)
		return
	var count = max(1, roundi((right-left)/(1.1*scale_factor)))
	for i in range(count):
		var offset = lerp(left, right, (i+0.5)/count)
		add_line(Network.point_at(piece, from, offset), Network.point_at(piece, to, offset), 0.5*scale_factor, WHITE)

func add_stop_line(piece, stop):
	if !Network.is_visible_at(piece, stop.position):
		return
	for i in range(piece.roadway.x, piece.roadway.y):
		var lane = piece.lanes[i]
		if !(lane.type in [ Lanes.DRIVING, Lanes.BUS, Lanes.BIKING ]) or (lane.forward != stop.forward and !(piece.roadway.y-piece.roadway.x == 1)):
			continue
		var steps = 5 if stop.dashed else 1
		for step in range(steps):
			var from = float(step)/steps
			var to = from+(0.6 if stop.dashed else 1.0)/steps
			add_line(lane_point(piece, i, stop.position, from), lane_point(piece, i, stop.position, to), 0.45*scale_factor, WHITE)

func add_parking(piece, lane: int, start: float, end: float):
	var orientation = piece.lanes[lane].orientation
	var spacing = { parallel = 6.0, diagonal = 3.8, perpendicular = 2.7 }[orientation]*scale_factor
	var slant = 0.0
	if orientation == "diagonal":
		slant = 4.0*scale_factor*(-1 if piece.lanes[lane].forward else 1)
	var curb = 0.0 if lane == piece.roadway.x else 1.0
	for r in marked_ranges(piece, start+4*scale_factor, end-4*scale_factor):
		var s = r.x
		while s < r.y:
			if Network.is_visible_at(piece, s) and s+slant > 0 and s+slant < piece.length and min(lane_width(piece, lane, s), lane_width(piece, lane, s+slant)) > 0.9*piece.lanes[lane].width*scale_factor:
				add_line(lane_point(piece, lane, s, curb), lane_point(piece, lane, s+slant, 1.0-curb), 0.1*scale_factor, WHITE)
			s += spacing

# Returns a transform from meters in a lane, with the direction of travel as y, to the tile
func lane_transform(piece, lane: int, s: float) -> Transform2D:
	var center = lane_point(piece, lane, s, 0.5)
	var ahead = (lane_point(piece, lane, min(s+1.0, piece.length), 0.5)-center).normalized()
	if !piece.lanes[lane].forward:
		ahead = -ahead
	return Transform2D(Vector2(-ahead.y, ahead.x)*scale_factor, ahead*scale_factor, center)

func add_turn_arrows(piece, lane: int, s: float):
	if !Network.is_visible_at(piece, s):
		return
	var transform = lane_transform(piece, lane, s)
	var turns = piece.lanes[lane].turns
	if turns.has("through"):
		add_shape(ARROW_THROUGH, transform, 1.0)
	if turns.any(func(turn): return turn in [ "left", "slight_left", "sharp_left", "reverse" ]):
		add_shape(ARROW_LEFT, transform, 1.0)
	if turns.any(func(turn): return turn in [ "right", "slight_right", "sharp_right" ]):
		add_shape(ARROW_LEFT, transform, -1.0)

func add_shape(shape, transform: Transform2D, mirror: float):
	for polygon in shape:
		var points = [ ]
		for i in range(0, polygon.size(), 2):
			points.append(transform*Vector2(polygon[i]*mirror, polygon[i+1]))
		for i in range(1, points.size()-1):
			add_triangle(points[0], points[i], points[i+1], WHITE)

# A bicycle below two chevrons marks lanes that bicycles share with cars
func add_sharrow(piece, lane: int, s: float):
	if !Network.is_visible_at(piece, s):
		return
	add_bike(piece, lane, s)
	var transform = lane_transform(piece, lane, s)
	for ahead in [ 2.6, 3.3 ]:
		for side in [ -1, 1 ]:
			add_line(transform*Vector2(side*0.5, ahead), transform*Vector2(-side*0.04, ahead+0.5), 0.14*scale_factor, WHITE)

func add_bike(piece, lane: int, s: float):
	if !Network.is_visible_at(piece, s):
		return
	# Stretched so that it reads well from a low viewpoint
	var transform = lane_transform(piece, lane, s)*Transform2D(0.0, Vector2(1.2, 2.0), 0.0, Vector2.ZERO)
	for i in range(0, BIKE_FRAME.size(), 4):
		add_line(transform*Vector2(BIKE_FRAME[i], BIKE_FRAME[i+1]), transform*Vector2(BIKE_FRAME[i+2], BIKE_FRAME[i+3]), 0.07*scale_factor, WHITE)
	for x in [ -0.35, 0.35 ]:
		for i in range(10):
			var center = Vector2(x, 0.3)
			add_line(transform*(center+Vector2(0.24, 0).rotated(TAU*i/10)), transform*(center+Vector2(0.24, 0).rotated(TAU*(i+1)/10)), 0.07*scale_factor, WHITE)
