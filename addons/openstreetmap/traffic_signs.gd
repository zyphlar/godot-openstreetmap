extends MeshInstance3D

# Draws the traffic lights, stop signs, one-way signs, street names and overhead signs of a tile from the signs of its road network

@export var material : Material
@export var text_material : Material
@export var dark_text_material : Material

const Parking = preload("res://addons/openstreetmap/parking.gd")
const Text = preload("res://addons/openstreetmap/letters.gd")
const SignNames = preload("res://addons/openstreetmap/sign_names.gd")

const POLE = Color(0.42, 0.44, 0.45)
const HOUSING = Color(0.09, 0.09, 0.08)
const SIGN_RED = Color(0.72, 0.06, 0.08)
const SIGN_WHITE = Color(0.94, 0.94, 0.92)
const SIGN_BLACK = Color(0.03, 0.03, 0.03)
const SIGN_BLUE = Color(0.02, 0.2, 0.6)
const SIGN_YELLOW = Color(0.98, 0.75, 0.05)
const NAME_GREEN = Color(0.0, 0.36, 0.22)
const NAME_BLUE = Color(0.05, 0.17, 0.42)
const LAMPS = [ Color(1.0, 0.12, 0.08), Color(1.0, 0.7, 0.05), Color(0.1, 0.95, 0.45) ]

# These are in meters
const SIGN_HEIGHT = 2.4
const SIGN_RADIUS = 0.42
const PLATE_SIZE = Vector2(1.3, 0.46)
const NO_ENTRY_SIZE = 0.9
const MAST_HEIGHT = 6.3
const WALK_SIGNAL_HEIGHT = 2.55
const CROSS_HEIGHT = 3.3
const LAMP_HEIGHT = 2.3
const ARM_HEIGHT = 1.05
const WALK_SIGNAL_SIZE = 0.44
const WALK_WHITE = Color(0.95, 0.97, 1.0)
const WALK_ORANGE = Color(1.0, 0.36, 0.05)
# Strokes from the top left corner, with one as the full width and height
const WALKING = [ [ 0.52, 0.06, 0.52, 0.12 ], [ 0.5, 0.26, 0.48, 0.58, 0.3, 0.95 ], [ 0.48, 0.58, 0.66, 0.74, 0.74, 0.95 ], [ 0.27, 0.52, 0.34, 0.34, 0.5, 0.27, 0.62, 0.42, 0.78, 0.48 ] ]
const STANDING = [ [ 0.5, 0.06, 0.5, 0.12 ], [ 0.5, 0.26, 0.5, 0.58 ], [ 0.42, 0.3, 0.42, 0.95 ], [ 0.58, 0.3, 0.58, 0.95 ], [ 0.29, 0.32, 0.29, 0.6 ], [ 0.71, 0.32, 0.71, 0.6 ] ]
const HAND = [ [ 0.32, 0.18, 0.32, 0.6 ], [ 0.44, 0.08, 0.44, 0.6 ], [ 0.56, 0.08, 0.56, 0.6 ], [ 0.68, 0.16, 0.68, 0.6 ], [ 0.14, 0.44, 0.34, 0.72 ], [ 0.36, 0.64, 0.64, 0.64 ], [ 0.38, 0.76, 0.62, 0.76 ], [ 0.42, 0.88, 0.6, 0.88 ] ]
const HEAD_SIZE = Vector3(0.56, 1.6, 0.3)
const LAMP_RADIUS = 0.2
# Overhead signs keep this much space below, and rows of text are this high
const GUIDE_HEIGHT = 5.6
const ROW_HEIGHT = 0.78
const GUIDE_TEXT_SIZE = 1.25
# Corners with one as the full width and height
const SHIELD = [ Vector2(-0.45, 0.5), Vector2(0.45, 0.5), Vector2(0.5, 0.1), Vector2(0.46, -0.2), Vector2(0.28, -0.42), Vector2(0, -0.56), Vector2(-0.28, -0.42), Vector2(-0.46, -0.2), Vector2(-0.5, 0.1) ]
const NAME_HEIGHT = 2.6
# Letters on long street names get narrower down to this part of their width
const NARROWEST = 0.7
const BLADE_HEIGHT = 0.64
const LETTER_SIZE = Vector2(0.12, 0.26)
# Strokes from the top left corner of a letter, with one as its full width and height
const LETTERS = {
	"A": [ 0, 1, 0, 0.3, 0.5, 0, 1, 0.3, 1, 1, 1, 0.62, 0, 0.62 ],
	"D": [ 0, 0, 0, 1, 0.7, 1, 1, 0.8, 1, 0.2, 0.7, 0, 0, 0 ],
	"E": [ 1, 0, 0, 0, 0, 0.5, 0.8, 0.5, 0, 0.5, 0, 1, 1, 1 ],
	"N": [ 0, 1, 0, 0, 1, 1, 1, 0 ],
	"O": [ 0, 0.15, 0.2, 0, 0.8, 0, 1, 0.15, 1, 0.85, 0.8, 1, 0.2, 1, 0, 0.85, 0, 0.15 ],
	"P": [ 0, 1, 0, 0, 0.8, 0, 1, 0.12, 1, 0.42, 0.8, 0.54, 0, 0.54 ],
	"R": [ 0, 1, 0, 0, 0.8, 0, 1, 0.12, 1, 0.42, 0.8, 0.54, 0, 0.54, 0.5, 0.54, 1, 1 ],
	"S": [ 1, 0.15, 0.8, 0, 0.2, 0, 0, 0.15, 0, 0.35, 1, 0.65, 1, 0.85, 0.8, 1, 0.2, 1, 0, 0.85 ],
	"T": [ 0, 0, 1, 0, 0.5, 0, 0.5, 1 ],
	"W": [ 0, 0, 0.25, 1, 0.5, 0.3, 0.75, 1, 1, 0 ],
	"Y": [ 0, 0, 0.5, 0.5, 1, 0, 0.5, 0.5, 0.5, 1 ],
}

var vertices : PackedVector3Array
var normals : PackedVector3Array
var colors : PackedColorArray
var uvs : PackedVector2Array
# How far the corners of a lamp are from its center, and the shader enlarges lit lamps in the distance with them
var lamp_corners : PackedVector2Array
# Meters with x to the right and z towards the driver
var frame : Transform3D

# Collects the letters of all signs that share a color
class Letters:
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()

	func add(text, place: Transform3D):
		vertices.append_array(place*text.vertices)
		normals.append_array(Transform3D(place.basis.orthonormalized())*text.normals)

	func add_to_mesh(result: ArrayMesh, letter_material: Material):
		if vertices.is_empty():
			return
		var surface_array = []
		surface_array.resize(Mesh.ARRAY_MAX)
		surface_array[Mesh.ARRAY_VERTEX] = vertices
		surface_array[Mesh.ARRAY_NORMAL] = normals
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_array)
		result.surface_set_material(result.get_surface_count()-1, letter_material)

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var network = data.road_network
	vertices = PackedVector3Array()
	normals = PackedVector3Array()
	colors = PackedColorArray()
	uvs = PackedVector2Array()
	lamp_corners = PackedVector2Array()
	var text = Letters.new()
	var dark_text = Letters.new()
	for traffic_sign in network.signs:
		if traffic_sign.kind == "street_name":
			add_name_sign(text, traffic_sign, network.scale, network.yellow_center, data.terrain.ground_at(traffic_sign.position))
			continue
		if traffic_sign.kind == "wall":
			add_wall_sign(text, traffic_sign, network.scale)
			continue
		var ahead = Vector3(traffic_sign.direction.x, 0, traffic_sign.direction.y)
		frame = Transform3D(Basis(ahead.cross(Vector3.UP), Vector3.UP, -ahead).scaled(network.scale*Vector3.ONE), Vector3(traffic_sign.position.x, traffic_sign.height+data.terrain.ground_at(traffic_sign.position), traffic_sign.position.y))
		if traffic_sign.kind == "stop":
			add_stop_sign()
		elif traffic_sign.kind == "walk_signal":
			add_walk_signal(traffic_sign.phase, network.yellow_center)
		elif traffic_sign.kind == "disabled_parking":
			add_disabled_parking_sign()
		elif traffic_sign.kind == "guide":
			add_guide_sign(text, dark_text, traffic_sign, network.yellow_center)
		elif traffic_sign.kind == "railway":
			add_railway_sign(traffic_sign, network.yellow_center)
		elif traffic_sign.kind == "exit":
			add_exit_sign(text, traffic_sign, network.yellow_center)
		elif traffic_sign.kind == "advised_speed":
			add_advised_speed(text, dark_text, traffic_sign, network.yellow_center)
		elif traffic_sign.kind == "bridge_name":
			add_bridge_name(text, traffic_sign, network.yellow_center)
		elif traffic_sign.kind == "one_way":
			add_one_way_sign(traffic_sign.turn, traffic_sign.stack, network.yellow_center)
		elif traffic_sign.kind == "no_entry":
			add_no_entry_sign(traffic_sign.stack, network.yellow_center)
		else:
			add_traffic_light(traffic_sign.reaches.map(func(reach): return reach/network.scale), traffic_sign.has_pole, traffic_sign.phase)
	if vertices.is_empty():
		return null
	var surface_array = []
	surface_array.resize(Mesh.ARRAY_MAX)
	surface_array[Mesh.ARRAY_VERTEX] = vertices
	surface_array[Mesh.ARRAY_NORMAL] = normals
	surface_array[Mesh.ARRAY_COLOR] = colors
	surface_array[Mesh.ARRAY_TEX_UV] = uvs
	surface_array[Mesh.ARRAY_TEX_UV2] = lamp_corners
	var result = ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_array)
	result.surface_set_material(0, material)
	text.add_to_mesh(result, text_material)
	dark_text.add_to_mesh(result, dark_text_material)
	return result

# The points have to form a flat convex polygon, and lamp is the uv that tells the shader when it's lit. Lamps with several faces pass the center they share
func add_face(points: Array, normal: Vector3, color: Color, lamp = Vector2.ZERO, lamp_center = null):
	var is_flipped = (points[1]-points[0]).cross(points[2]-points[0]).dot(normal) > 0
	var world_normal = (frame.basis*normal).normalized()
	var center = lamp_center if lamp_center != null else points.reduce(func(sum, p): return sum+p, Vector3.ZERO)/points.size()
	for i in range(1, points.size()-1):
		for p in [ points[0], points[i+1], points[i] ] if is_flipped else [ points[0], points[i], points[i+1] ]:
			vertices.append(frame*p)
			normals.append(world_normal)
			colors.append(color)
			uvs.append(lamp)
			lamp_corners.append(frame.basis.get_scale().x*Vector2(p.x-center.x, p.y-center.y) if lamp.x > 0 else Vector2.ZERO)

func add_box(center: Vector3, size: Vector3, color: Color):
	for axis in range(3):
		var u = Vector3.ZERO
		var v = Vector3.ZERO
		u[(axis+1)%3] = 0.5*size[(axis+1)%3]
		v[(axis+2)%3] = 0.5*size[(axis+2)%3]
		for side in [ -1, 1 ]:
			var normal = Vector3.ZERO
			normal[axis] = side
			var middle = center+0.5*normal*size[axis]
			add_face([ middle-u-v, middle+u-v, middle+u+v, middle-u+v ], normal, color)

func add_disc(center: Vector3, radius: float, sides: int, color: Color, normal = Vector3.BACK, lamp = Vector2.ZERO):
	var points = [ ]
	for i in range(sides):
		points.append(center+Vector3(radius, 0, 0).rotated(Vector3.BACK, TAU*(i+0.5)/sides))
	add_face(points, normal, color, lamp)

func add_stop_sign():
	var center = Vector3(0, SIGN_HEIGHT, 0.05)
	add_box(Vector3(0, 0.5*(SIGN_HEIGHT+SIGN_RADIUS), 0), Vector3(0.07, SIGN_HEIGHT+SIGN_RADIUS, 0.07), POLE)
	add_disc(center, SIGN_RADIUS, 8, POLE, Vector3.FORWARD)
	add_disc(center, SIGN_RADIUS, 8, SIGN_WHITE)
	add_disc(center+Vector3(0, 0, 0.006), 0.93*SIGN_RADIUS, 8, SIGN_RED)
	add_words("STOP", center+Vector3(0, 0, 0.012), LETTER_SIZE, SIGN_WHITE)

func add_disabled_parking_sign():
	var center = Vector3(0, 1.9, 0.05)
	var size = 0.46
	add_box(Vector3(0, 0.5*(center.y+0.5*size), 0), Vector3(0.06, center.y+0.5*size, 0.06), POLE)
	add_plate(center, 1.12*size*Vector2.ONE, SIGN_WHITE)
	add_rectangle(center+Vector3(0, 0, 0.018), size*Vector2.ONE, SIGN_BLUE)
	add_symbol(Parking.SYMBOL, center+Vector3(0, 0, 0.024), 0.84*size, 0.06, SIGN_WHITE)

func add_symbol(strokes: Array, center: Vector3, size: float, thickness: float, color: Color, lamp = Vector2.ZERO):
	var corner = center+0.5*size*Vector3(-1, 1, 0)
	for stroke in strokes:
		for i in range(0, stroke.size()-2, 2):
			add_stroke(corner+size*Vector3(stroke[i], -stroke[i+1], 0), corner+size*Vector3(stroke[i+2], -stroke[i+3], 0), thickness*size, color, lamp, center)

# American ones show a hand and a walking figure in one box, and others have a red and a green figure
func add_walk_signal(phase: int, is_american: bool):
	var size = WALK_SIGNAL_SIZE
	var count = 1 if is_american else 2
	var center = Vector3(0, WALK_SIGNAL_HEIGHT+0.5*size, 0.16)
	add_box(Vector3(0, 0.5*(WALK_SIGNAL_HEIGHT+size), 0), Vector3(0.11, WALK_SIGNAL_HEIGHT+size, 0.11), POLE)
	add_box(Vector3(0, 1.05, 0.08), Vector3(0.1, 0.16, 0.07), HOUSING)
	add_box(center+Vector3(0, 0.5*(count-1)*size, 0), Vector3(size, count*size, 0.2), HOUSING)
	var front = center+Vector3(0, 0, 0.105)
	if is_american:
		add_symbol(HAND, front, 0.8*size, 0.055, WALK_ORANGE, Vector2(4, phase))
		add_symbol(WALKING, front+Vector3(0, 0, 0.004), 0.8*size, 0.055, WALK_WHITE, Vector2(5, phase))
	else:
		add_symbol(STANDING, front+Vector3(0, size, 0), 0.8*size, 0.055, LAMPS[0], Vector2(4, phase))
		add_symbol(WALKING, front, 0.8*size, 0.055, LAMPS[2], Vector2(5, phase))

func add_stroke(a: Vector3, b: Vector3, half_width: float, color: Color, lamp = Vector2.ZERO, lamp_center = null):
	var along = half_width*(b-a).normalized()
	var side = Vector3(-along.y, along.x, 0)
	add_face([ a-along-side, b+along-side, b+along+side, a-along+side ], Vector3.BACK, color, lamp, lamp_center)

# Only knows the characters in LETTERS
func add_words(words: String, center: Vector3, size: Vector2, color: Color):
	for i in range(words.length()):
		var letter = LETTERS.get(words[i], [ ])
		var corner = center+Vector3((i-0.5*(words.length()-1))*1.45*size.x-0.5*size.x, 0.5*size.y, 0)
		for j in range(0, letter.size()-2, 2):
			var a = corner+Vector3(letter[j]*size.x, -letter[j+1]*size.y, 0)
			var b = corner+Vector3(letter[j+2]*size.x, -letter[j+3]*size.y, 0)
			add_stroke(a, b, 0.07*size.y, color)

# Returns where the center of a sign goes when this many others hang below it
func add_post(stack: int) -> Vector3:
	var height = SIGN_HEIGHT+stack*(0.5*(NO_ENTRY_SIZE+PLATE_SIZE.y)+0.04)
	add_box(Vector3(0, 0.5*height, 0), Vector3(0.07, height, 0.07), POLE)
	return Vector3(0, height, 0.05)

func add_plate(center: Vector3, size: Vector2, color: Color):
	add_box(center, Vector3(size.x, size.y, 0.02), POLE)
	var corner = Vector3(0.5*size.x, 0.5*size.y, 0)
	add_face([ center-corner+Vector3(0, 0, 0.013), center+Vector3(corner.x, -corner.y, 0.013), center+corner+Vector3(0, 0, 0.013), center+Vector3(-corner.x, corner.y, 0.013) ], Vector3.BACK, color)

# The arrow points right for a turn of 1 and left for -1
func add_one_way_sign(turn: float, stack: int, is_american: bool):
	var center = add_post(stack)
	add_plate(center, PLATE_SIZE, SIGN_BLACK if is_american else SIGN_BLUE)
	var front = center+Vector3(0, 0, 0.02)
	var tip = 0.46*PLATE_SIZE.x*turn
	var neck = 0.26*PLATE_SIZE.x*turn
	var half = 0.25*PLATE_SIZE.y if is_american else 0.1*PLATE_SIZE.y
	add_face([ front+Vector3(-tip, -half, 0), front+Vector3(neck, -half, 0), front+Vector3(neck, half, 0), front+Vector3(-tip, half, 0) ], Vector3.BACK, SIGN_WHITE)
	add_face([ front+Vector3(neck, -0.42*PLATE_SIZE.y, 0), front+Vector3(tip, 0, 0), front+Vector3(neck, 0.42*PLATE_SIZE.y, 0) ], Vector3.BACK, SIGN_WHITE)
	if is_american:
		add_words("ONE WAY", front+Vector3(-0.07*PLATE_SIZE.x*turn, 0, 0.006), Vector2(0.085, 0.14), SIGN_BLACK)

func add_no_entry_sign(stack: int, is_american: bool):
	var center = add_post(stack)
	var radius = 0.46*NO_ENTRY_SIZE
	if is_american:
		add_plate(center, NO_ENTRY_SIZE*Vector2.ONE, SIGN_WHITE)
	else:
		add_disc(center, 1.06*radius, 24, POLE, Vector3.FORWARD)
		add_disc(center+Vector3(0, 0, 0.01), 1.06*radius, 24, SIGN_WHITE)
	var front = center+Vector3(0, 0, 0.02)
	add_disc(front, radius, 24, SIGN_RED)
	var bar = Vector2(0.78*radius, 0.13*radius)
	add_face([ front+Vector3(-bar.x, -bar.y, 0.006), front+Vector3(bar.x, -bar.y, 0.006), front+Vector3(bar.x, bar.y, 0.006), front+Vector3(-bar.x, bar.y, 0.006) ], Vector3.BACK, SIGN_WHITE)
	if is_american:
		add_words("DO NOT", front+Vector3(0, 0.45*radius, 0.006), Vector2(0.065, 0.12), SIGN_WHITE)
		add_words("ENTER", front+Vector3(0, -0.45*radius, 0.006), Vector2(0.065, 0.12), SIGN_WHITE)

# Every name runs along its own street away from the intersection and can be read from both sides
func add_name_sign(text: Letters, name_sign, units_per_meter: float, is_american: bool, ground: float):
	var origin = Vector3(name_sign.position.x, name_sign.height+ground, name_sign.position.y)
	for i in range(name_sign.names.size()):
		var along = Vector3(name_sign.directions[i].x, 0, name_sign.directions[i].y)
		frame = Transform3D(Basis(along, Vector3.UP, along.cross(Vector3.UP)).scaled(units_per_meter*Vector3.ONE), origin)
		if i == 0:
			var height = NAME_HEIGHT+BLADE_HEIGHT*name_sign.names.size()
			add_box(Vector3(0, 0.5*height, 0), Vector3(0.07, height, 0.07), POLE)
		var street_name = SignNames.shorten(name_sign.names[i]) if is_american else name_sign.names[i]
		var letters = Text.get_text(street_name)
		var narrowness = clamp(float(SignNames.PLATE_LENGTH)/street_name.length(), NARROWEST, 1.0)
		var width = narrowness*letters.width+0.4
		var center = Vector3(0.5*width-0.1, NAME_HEIGHT+(i+0.5)*(BLADE_HEIGHT+0.03), 0)
		add_box(center, Vector3(width, BLADE_HEIGHT, 0.08), NAME_GREEN if is_american else NAME_BLUE)
		for turn in [ 0.0, PI ]:
			text.add(letters, frame*Transform3D(Basis(Vector3.UP, turn).scaled_local(Vector3(narrowness, 1, 1)), center+Vector3(0, 0, 0.045).rotated(Vector3.UP, turn)))

# Names on buildings get smaller until they fit the wall
func add_wall_sign(text: Letters, wall_sign, units_per_meter: float):
	var ahead = Vector3(wall_sign.direction.x, 0, wall_sign.direction.y)
	frame = Transform3D(Basis(ahead.cross(Vector3.UP), Vector3.UP, -ahead).scaled(units_per_meter*Vector3.ONE), Vector3(wall_sign.position.x, wall_sign.height, wall_sign.position.y))
	var size = wall_sign.size
	if wall_sign.symbol != "":
		var side = 2.2*size
		var middle = Vector3(0, -0.5*(side+size) if wall_sign.name != "" else 0.0, 0.05)
		if wall_sign.symbol == "clock":
			add_clock(middle, 0.5*side)
		else:
			add_rectangle(middle, side*Vector2(1.1, 1.1), SIGN_WHITE)
			add_rectangle(middle+Vector3(0, 0, 0.02), side*Vector2.ONE, wall_sign.plate)
			for bar in [ Vector4(-0.22, 0, 0.13, 0.64), Vector4(0.22, 0, 0.13, 0.64), Vector4(0, 0, 0.4, 0.13) ]:
				add_rectangle(middle+Vector3(side*bar.x, side*bar.y, 0.04), side*Vector2(bar.z, bar.w), SIGN_WHITE)
	if wall_sign.name == "":
		return
	var letters = Text.get_text(wall_sign.name)
	# Capital letters are this high at their usual size
	var enlargement = min(size/0.39, (wall_sign.room-0.6)/max(letters.width, 0.1))
	if enlargement < 0.6:
		return
	if wall_sign.has_plate:
		add_rectangle(Vector3(0, 0, 0.05), Vector2(enlargement*letters.width+0.5, enlargement*0.62), wall_sign.plate)
	var place = frame*Transform3D(Basis().scaled(enlargement*Vector3.ONE), Vector3(0, 0, 0.09))
	if wall_sign.color.get_luminance() > 0.7:
		text.add(letters, place)
	else:
		for i in range(0, letters.vertices.size(), 3):
			for j in range(3):
				vertices.append(place*letters.vertices[i+j])
				normals.append((frame.basis*Vector3.BACK).normalized())
				colors.append(wall_sign.color)
				uvs.append(Vector2.ZERO)
				lamp_corners.append(Vector2.ZERO)

func add_clock(center: Vector3, radius: float):
	for ring in [ [ 1.0, 0.0, HOUSING ], [ 0.88, 0.02, SIGN_WHITE ] ]:
		add_face(range(20).map(func(i): return center+Vector3(ring[0]*radius*cos(TAU*i/20.0), ring[0]*radius*sin(TAU*i/20.0), ring[1])), Vector3.BACK, ring[2])
	# Ten past ten
	for hand in [ [ TAU/6.0+0.08, 0.5, 0.1 ], [ -TAU/6.0, 0.75, 0.07 ] ]:
		var along = Vector3(-sin(hand[0]), cos(hand[0]), 0)
		var side = 0.5*hand[2]*radius*Vector3(along.y, -along.x, 0)
		var start = center+Vector3(0, 0, 0.04)
		add_face([ start-side, start+side, start+side+hand[1]*radius*along, start-side+hand[1]*radius*along ], Vector3.BACK, HOUSING)

# Every lane gets its own head on the arm, and a negative reach points left
func add_traffic_light(reaches: Array, has_pole: bool, phase: int):
	if reaches.is_empty():
		return
	var from = reaches.min()
	var to = reaches.max()
	if has_pole:
		from = min(from, 0.0)
		to = max(to, 0.0)
		add_box(Vector3(0, 0.5*MAST_HEIGHT, 0), Vector3(0.2, MAST_HEIGHT, 0.2), POLE)
	add_box(Vector3(0.5*(from+to), MAST_HEIGHT-0.1, 0), Vector3(to-from+0.2, 0.12, 0.12), POLE)
	for reach in reaches:
		add_head(Vector3(reach, MAST_HEIGHT-0.4, 0.21), phase)

func add_head(center: Vector3, phase: int):
	add_box(center, HEAD_SIZE, HOUSING)
	for i in range(3):
		add_disc(center+Vector3(0, 0.5*(1-i), 0.5*HEAD_SIZE.z+0.01), LAMP_RADIUS, 12, LAMPS[i], Vector3.BACK, Vector2(i+1, phase))

# Splits a route such as "OR 99E Business North" into its network, number and the rest
static func split_route(route: String, is_american: bool) -> Array:
	var words = route.split(" ", false)
	if is_american and words.size() > 1 and words[1].left(1).is_valid_int():
		return [ words[0], words[1], " ".join(words.slice(2)).to_upper() ]
	return [ "", route, "" ]

static func get_shield_items(parts: Array) -> Array:
	var items = [ { text = parts[1], shield = "interstate" if parts[0] == "I" else "us" if parts[0] == "US" else "route" } ]
	return items+([ { text = parts[2], shield = "" } ] if parts[2] != "" else [ ])

# Returns the rows of a panel as lists of shields and words with their widths
func get_guide_rows(panel, is_american: bool) -> Array:
	var rows = [ ]
	for routes in [ panel.refs, panel.to ]:
		var row = [ ]
		if is_same(routes, panel.to) and !routes.is_empty():
			row.append({ text = "TO", shield = "" })
		for route in routes:
			row.append_array(get_shield_items(split_route(route, is_american)))
		rows.append(row)
	for place in panel.streets+panel.places:
		for line in SignNames.get_lines(place) if is_american else SignNames.split_name(place):
			rows.append([ { text = line, shield = "" } ])
	for entry in panel.get("list", [ ]):
		var parts = split_route(entry[0], is_american)
		if parts[0] != "" and parts[0].length() < 3 and parts[0] == parts[0].to_upper():
			rows.append(get_shield_items(parts)+[ { text = entry[1], shield = "" } ])
		else:
			rows.append([ { text = SignNames.shorten(entry[0]) if is_american else entry[0], shield = "" }, { text = entry[1], shield = "" } ])
	if !panel.get("services", [ ]).is_empty():
		rows.append(panel.services.map(func(service): return { text = service, shield = "service" }))
	if panel.has("distance"):
		rows.append([ { text = panel.distance, shield = "" } ])
	rows = rows.filter(func(row): return !row.is_empty())
	for row in rows:
		for item in row:
			item.letters = Text.get_text(item.text)
			item.width = GUIDE_TEXT_SIZE*item.letters.width+(0.5 if item.shield != "" else 0.0)
	return rows

# Hangs one panel for every destination from a frame across the road
func add_guide_sign(text: Letters, dark_text: Letters, guide, is_american: bool):
	var color = NAME_GREEN if is_american else NAME_BLUE
	var panels = [ ]
	for panel in guide.panels:
		var rows = get_guide_rows(panel, is_american)
		var width = 1.0*panel.arrows.size()
		for row in rows:
			width = max(width, row.reduce(func(sum, item): return sum+item.width+0.25, -0.25))
		var is_only = is_american and panel.get("is_only", false)
		var last_row = 1.5 if !panel.arrows.is_empty() else 1.2 if is_only else 0.0
		if is_only:
			var count = panel.arrows.size()-panel.get("options", 0)
			width = max(width, (6.2 if count < 2 else 6.8 if count == 2 else 8.0)+1.1*panel.get("options", 0))
		panels.append({ rows = rows, size = Vector2(width+0.7, (rows.size()+last_row)*ROW_HEIGHT+0.3), center = panel.center, exit = panel.exit, arrows = panel.arrows, is_only = is_only, options = panel.get("options", 0), is_left = is_american and panel.get("is_left", false), side = panel.get("side", 0.0) })
	# Wide panels push the next ones aside
	var excess = 0.0
	for i in range(1, panels.size()):
		var shift = panels[i-1].center+0.5*(panels[i-1].size.x+panels[i].size.x)+0.2-panels[i].center
		if shift > 0:
			panels[i].center += shift
			excess = max(excess, shift)
	var from = guide.posts.min()
	var to = guide.posts.max()
	for panel in panels:
		panel.center -= 0.5*excess
		from = min(from, panel.center-0.5*panel.size.x)
		to = max(to, panel.center+0.5*panel.size.x)
	for y in [ GUIDE_HEIGHT+0.5, GUIDE_HEIGHT+1.7 ]:
		add_box(Vector3(0.5*(from+to), y, -0.3), Vector3(to-from, 0.16, 0.16), POLE)
	for post in guide.posts:
		add_box(Vector3(post, 0.5*(GUIDE_HEIGHT+1.8), -0.3), Vector3(0.36, GUIDE_HEIGHT+1.8, 0.36), POLE)
	for panel in panels:
		var middle = Vector3(panel.center, GUIDE_HEIGHT+0.5*panel.size.y, 0)
		add_guide_plate(middle, panel.size, color)
		if panel.exit != "":
			var exit_letters = Text.get_text(("EXIT " if is_american else "")+panel.exit)
			var size = Vector2(GUIDE_TEXT_SIZE*exit_letters.width+0.4, ROW_HEIGHT+0.15)
			var warning = left_plate_width() if panel.is_left else 0.0
			var side = panel.side if panel.side != 0 else sign(panel.arrows[0]) if !panel.arrows.is_empty() and panel.arrows[0] != PI else 1.0
			var place = middle+Vector3(side*0.5*(panel.size.x-size.x)+warning, 0.5*(panel.size.y+size.y), 0)
			add_guide_plate(place, size, color)
			add_guide_text(text, exit_letters, place)
		if panel.is_left:
			add_left_plate(dark_text, panel, middle)
		var y = GUIDE_HEIGHT+panel.size.y-0.15-0.5*ROW_HEIGHT
		for row in panel.rows:
			var x = panel.center-0.5*row.reduce(func(sum, item): return sum+item.width+0.25, -0.25)
			for item in row:
				var place = Vector3(x+0.5*item.width, y, 0)
				if item.shield != "":
					add_shield(place, item.shield, item.width, is_american)
				add_guide_text(dark_text if item.shield in [ "us", "route" ] else text, item.letters, place)
				x += item.width+0.25
			y -= ROW_HEIGHT
		if panel.is_only:
			add_exit_only(dark_text, panel)
			continue
		for i in range(panel.arrows.size()):
			add_arrow(Vector3(panel.center+(i-0.5*(panel.arrows.size()-1))*min(3.0, panel.size.x/panel.arrows.size()), GUIDE_HEIGHT+0.15+0.75*ROW_HEIGHT, 0.09), panel.arrows[i])

# Stands on top of a panel, before the number of its exit
func add_left_plate(dark_text: Letters, panel, middle: Vector3):
	var size = Vector2(left_plate_width(), ROW_HEIGHT+0.15)
	var place = middle+Vector3(-0.5*(panel.size.x-size.x), 0.5*(panel.size.y+size.y), 0)
	add_guide_plate(place, size, SIGN_YELLOW)
	add_guide_text(dark_text, Text.get_text("LEFT"), place)

func left_plate_width() -> float:
	return GUIDE_TEXT_SIZE*Text.get_text("LEFT").width+0.4

# Lanes that also go on have white arrows beside the yellow part
func add_exit_only(dark_text: Letters, panel):
	var height = (1.4 if !panel.arrows.is_empty() else 1.1)*ROW_HEIGHT
	var side = -1.0 if panel.side < 0 else 1.0
	var beside = 1.1*panel.options
	var center = Vector3(panel.center+0.5*side*beside, GUIDE_HEIGHT+0.1+0.5*height, 0)
	var width = panel.size.x-beside
	for i in range(panel.options):
		add_arrow(Vector3(panel.center-side*(0.5*panel.size.x-0.65-1.1*i), center.y, 0.09), panel.arrows[0])
	add_rectangle(center+Vector3(0, 0, 0.085), Vector2(width-0.2, height), SIGN_YELLOW)
	if panel.arrows.is_empty():
		add_guide_text(dark_text, Text.get_text("EXIT ONLY"), center)
		return
	var count = panel.arrows.size()-panel.options
	# A single arrow stands between the words, and two of them stand on both sides
	for i in range(count):
		add_arrow(center+Vector3(0.0 if count == 1 else (float(i)/(count-1)-0.5)*(width-1.2), 0, 0.09), panel.arrows[-1], SIGN_BLACK)
	if count%2 == 0:
		add_guide_text(dark_text, Text.get_text("EXIT ONLY"), center)
		return
	for end in [ -1, 1 ]:
		add_guide_text(dark_text, Text.get_text("EXIT" if end < 0 else "ONLY"), center+Vector3(end*(0.27*width if count == 1 else 1.9), 0, 0))

# The arms point up here, and trains.gd draws moving ones when there's traffic
func add_railway_sign(railway_sign, is_american: bool):
	add_box(Vector3(0, 0.5*CROSS_HEIGHT+0.2, 0), Vector3(0.12, CROSS_HEIGHT+0.4, 0.12), POLE)
	if !railway_sign.is_far:
		for turn in [ -1, 1 ]:
			var along = Vector3(0.6, turn*(0.6 if is_american else 0.42), 0)
			add_stroke(Vector3(0, CROSS_HEIGHT, 0.09+0.012*turn)-along, Vector3(0, CROSS_HEIGHT, 0.09+0.012*turn)+along, 0.13, SIGN_WHITE)
			if !is_american:
				for end in [ -1, 1 ]:
					add_stroke(Vector3(0, CROSS_HEIGHT, 0.1+0.012*turn)+0.62*end*along, Vector3(0, CROSS_HEIGHT, 0.1+0.012*turn)+end*along, 0.13, SIGN_RED)
	if railway_sign.has_lights:
		add_box(Vector3(0, LAMP_HEIGHT, 0.02), Vector3(0.9, 0.08, 0.08), POLE)
		for x in [ -0.42, 0.42 ]:
			add_disc(Vector3(x, LAMP_HEIGHT, 0.06), 0.3, 12, HOUSING)
			add_disc(Vector3(x, LAMP_HEIGHT, 0.08), 0.15, 10, Color(0.25, 0.03, 0.03))
	if railway_sign.reach > 0:
		add_box(Vector3(0, ARM_HEIGHT, -0.12), Vector3(0.34, 0.5, 0.3), POLE)
		for i in range(ceili(railway_sign.reach) if !osm.traffic else 0):
			add_box(Vector3(0.05*i*railway_sign.side, ARM_HEIGHT+i+0.5, -0.12), Vector3(0.12, 1.0, 0.05), SIGN_RED if i%2 == 0 else SIGN_WHITE)

# Stands in the corner between a highway and its exit
func add_exit_sign(text: Letters, exit_sign, is_american: bool):
	var color = NAME_GREEN if is_american else NAME_BLUE
	var letters = [ Text.get_text("EXIT" if is_american else "") ]
	if exit_sign.exit != "":
		letters.append(Text.get_text(exit_sign.exit))
	letters = letters.filter(func(line): return line.width > 0)
	var width = letters.reduce(func(widest, line): return max(widest, GUIDE_TEXT_SIZE*line.width), 0.9)+0.4
	var size = Vector2(width, (letters.size()+1.1)*ROW_HEIGHT+0.15)
	var middle = Vector3(0, 1.5+0.5*size.y, 0)
	for x in [ -0.3*width, 0.3*width ]:
		add_box(Vector3(x, 0.5*(1.5+size.y), -0.1), Vector3(0.08, 1.5+size.y, 0.08), POLE)
	add_guide_plate(middle, size, color)
	for i in range(letters.size()):
		add_guide_text(text, letters[i], middle+Vector3(0, 0.5*size.y-0.075-(i+0.5)*ROW_HEIGHT, 0))
	add_arrow(middle+Vector3(0, -0.5*size.y+0.075+0.55*ROW_HEIGHT, 0.09), exit_sign.side*0.25*PI)

# American ones are yellow and tell exits apart from curves, and others are blue
func add_advised_speed(text: Letters, dark_text: Letters, speed_sign, is_american: bool):
	var lines = [ [ speed_sign.speed.number, 1.7 ] ]
	if is_american:
		lines.append([ "MPH" if speed_sign.speed.is_miles else "km/h", 0.8 ])
		if speed_sign.is_exit:
			lines.push_front([ "EXIT", 1.0 ])
	var width = 0.0
	var height = 0.25
	for line in lines:
		line.append(Text.get_text(line[0]))
		width = max(width, line[1]*line[2].width)
		height += 0.62*line[1]
	var size = Vector2(width+0.35, height)
	var middle = Vector3(0, 1.8+0.5*height, 0)
	add_box(Vector3(0, 0.5*(1.8+height), -0.1), Vector3(0.09, 1.8+height, 0.09), POLE)
	add_box(middle, Vector3(size.x, size.y, 0.06), POLE)
	add_rectangle(middle+Vector3(0, 0, 0.04), size, SIGN_BLACK if is_american else SIGN_WHITE)
	add_rectangle(middle+Vector3(0, 0, 0.05), size-Vector2(0.08, 0.08), SIGN_YELLOW if is_american else SIGN_BLUE)
	var y = middle.y+0.5*height-0.12
	for line in lines:
		(dark_text if is_american else text).add(line[2], frame*Transform3D(Basis().scaled(line[1]*Vector3.ONE), Vector3(0, y-0.31*line[1], 0.09)))
		y -= 0.62*line[1]

# Hangs on the railing of a bridge above a freeway
func add_bridge_name(text: Letters, name_sign, is_american: bool):
	var letters = Text.get_text(SignNames.shorten(name_sign.name) if is_american else name_sign.name)
	add_guide_plate(Vector3.ZERO, Vector2(GUIDE_TEXT_SIZE*letters.width+0.6, ROW_HEIGHT+0.25), NAME_GREEN if is_american else NAME_BLUE)
	add_guide_text(text, letters, Vector3.ZERO)

# Interstates and US highways have pointed shields, and other American routes have ovals
func add_shield(center: Vector3, kind: String, width: float, is_american: bool):
	var size = Vector2(width, ROW_HEIGHT-0.04)
	if kind == "service":
		add_rectangle(center+Vector3(0, 0, 0.087), size, SIGN_WHITE)
		add_rectangle(center+Vector3(0, 0, 0.093), size-Vector2(0.07, 0.07), SIGN_BLUE)
		return
	if !is_american:
		add_rectangle(center+Vector3(0, 0, 0.09), size, SIGN_WHITE)
		return
	if kind == "route":
		var points = range(16).map(func(i): return center+Vector3(0.5*size.x*clamp(1.25*cos(TAU*i/16.0), -1, 1), 0.5*size.y*sin(TAU*i/16.0), 0.09))
		add_face(points, Vector3.BACK, SIGN_WHITE)
		return
	var outline = func(grow, z): return SHIELD.map(func(p): return center+Vector3((size.x+grow)*p.x, (size.y+grow)*p.y, z))
	add_face(outline.call(0.0, 0.09), Vector3.BACK, SIGN_WHITE)
	if kind == "interstate":
		add_face(outline.call(-0.07, 0.093), Vector3.BACK, SIGN_BLUE)
		add_rectangle(center+Vector3(0, 0.5*size.y-0.08, 0.096), Vector2(0.9*(size.x-0.07), 0.09), SIGN_RED)

func add_guide_text(text: Letters, letters: Dictionary, place: Vector3):
	text.add(letters, frame*Transform3D(Basis().scaled(GUIDE_TEXT_SIZE*Vector3.ONE), place+Vector3(0, 0, 0.11)))

# The back stays gray
func add_guide_plate(center: Vector3, size: Vector2, color: Color):
	add_box(center, Vector3(size.x, size.y, 0.1), POLE)
	add_rectangle(center+Vector3(0, 0, 0.06), size, SIGN_WHITE)
	add_rectangle(center+Vector3(0, 0, 0.075), size-Vector2(0.12, 0.12), color)

func add_rectangle(center: Vector3, size: Vector2, color: Color):
	var right = Vector3(0.5*size.x, 0, 0)
	var up = Vector3(0, 0.5*size.y, 0)
	add_face([ center-right-up, center+right-up, center+right+up, center-right+up ], Vector3.BACK, color)

# The angle turns to the right from straight up
func add_arrow(center: Vector3, angle: float, color = SIGN_WHITE):
	var turn = func(points): return points.map(func(p): return center+Vector3(p.x, p.y, 0).rotated(Vector3.BACK, -angle))
	add_face(turn.call([ Vector2(-0.1, -0.5), Vector2(0.1, -0.5), Vector2(0.1, 0.08), Vector2(-0.1, 0.08) ]), Vector3.BACK, color)
	add_face(turn.call([ Vector2(-0.36, 0.05), Vector2(0.36, 0.05), Vector2(0, 0.55) ]), Vector3.BACK, color)
