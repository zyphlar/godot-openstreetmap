extends MeshInstance3D

# Draws the traffic lights, stop signs, one-way signs and street names of a tile from the signs of its road network

@export var material : Material
@export var text_material : Material

const POLE = Color(0.42, 0.44, 0.45)
const HOUSING = Color(0.09, 0.09, 0.08)
const SIGN_RED = Color(0.72, 0.06, 0.08)
const SIGN_WHITE = Color(0.94, 0.94, 0.92)
const SIGN_BLACK = Color(0.03, 0.03, 0.03)
const SIGN_BLUE = Color(0.02, 0.2, 0.6)
const NAME_GREEN = Color(0.0, 0.36, 0.22)
const NAME_BLUE = Color(0.05, 0.17, 0.42)
const LAMPS = [ Color(1.0, 0.12, 0.08), Color(1.0, 0.7, 0.05), Color(0.1, 0.95, 0.45) ]

# These are in meters
const SIGN_HEIGHT = 2.4
const SIGN_RADIUS = 0.42
const PLATE_SIZE = Vector2(1.3, 0.46)
const NO_ENTRY_SIZE = 0.9
const MAST_HEIGHT = 6.3
const HEAD_SIZE = Vector3(0.56, 1.6, 0.3)
const LAMP_RADIUS = 0.2
const NAME_HEIGHT = 2.6
const BLADE_HEIGHT = 0.64
const STREET_TYPES = {
	"Alley": "Aly", "Avenue": "Ave", "Boulevard": "Blvd", "Circle": "Cir", "Court": "Ct", "Crescent": "Cres", "Drive": "Dr", "Expressway": "Expy", "Freeway": "Fwy",
	"Highway": "Hwy", "Lane": "Ln", "Parkway": "Pkwy", "Place": "Pl", "Plaza": "Plz", "Road": "Rd", "Square": "Sq", "Street": "St", "Terrace": "Ter", "Trail": "Trl",
}
const DIRECTIONS = { "North": "N", "South": "S", "East": "E", "West": "W", "Northeast": "NE", "Northwest": "NW", "Southeast": "SE", "Southwest": "SW" }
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

# Many signs share a name, and all tiles share these meshes
static var text_meshes = { }

var vertices : PackedVector3Array
var normals : PackedVector3Array
var colors : PackedColorArray
var uvs : PackedVector2Array
# How far the corners of a lamp are from its center, and the shader enlarges lit lamps in the distance with them
var lamp_corners : PackedVector2Array
# Meters with x to the right and z towards the driver
var frame : Transform3D

func update_data(data):
	var network = data.road_network
	vertices = PackedVector3Array()
	normals = PackedVector3Array()
	colors = PackedColorArray()
	uvs = PackedVector2Array()
	lamp_corners = PackedVector2Array()
	var text = SurfaceTool.new()
	text.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_text = false
	for traffic_sign in network.signs:
		if traffic_sign.kind == "street_name":
			add_name_sign(text, traffic_sign, network.scale, network.yellow_center)
			has_text = true
			continue
		var ahead = Vector3(traffic_sign.direction.x, 0, traffic_sign.direction.y)
		frame = Transform3D(Basis(ahead.cross(Vector3.UP), Vector3.UP, -ahead).scaled(network.scale*Vector3.ONE), Vector3(traffic_sign.position.x, traffic_sign.height, traffic_sign.position.y))
		if traffic_sign.kind == "stop":
			add_stop_sign()
		elif traffic_sign.kind == "one_way":
			add_one_way_sign(traffic_sign.turn, traffic_sign.stack, network.yellow_center)
		elif traffic_sign.kind == "no_entry":
			add_no_entry_sign(traffic_sign.stack, network.yellow_center)
		else:
			add_traffic_light(traffic_sign.reaches.map(func(reach): return reach/network.scale), traffic_sign.has_pole, traffic_sign.phase)
	mesh = null
	if vertices.is_empty():
		return
	var surface_array = []
	surface_array.resize(Mesh.ARRAY_MAX)
	surface_array[Mesh.ARRAY_VERTEX] = vertices
	surface_array[Mesh.ARRAY_NORMAL] = normals
	surface_array[Mesh.ARRAY_COLOR] = colors
	surface_array[Mesh.ARRAY_TEX_UV] = uvs
	surface_array[Mesh.ARRAY_TEX_UV2] = lamp_corners
	mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_array)
	mesh.surface_set_material(0, material)
	if has_text:
		text.commit(mesh)
		mesh.surface_set_material(1, text_material)

# The points have to form a flat convex polygon, and lamp is the uv that tells the shader when it's lit
func add_face(points: Array, normal: Vector3, color: Color, lamp = Vector2.ZERO):
	var is_flipped = (points[1]-points[0]).cross(points[2]-points[0]).dot(normal) > 0
	var world_normal = (frame.basis*normal).normalized()
	var center = points.reduce(func(sum, p): return sum+p, Vector3.ZERO)/points.size()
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

# Only knows the characters in LETTERS
func add_words(words: String, center: Vector3, size: Vector2, color: Color):
	for i in range(words.length()):
		var letter = LETTERS.get(words[i], [ ])
		var corner = center+Vector3((i-0.5*(words.length()-1))*1.45*size.x-0.5*size.x, 0.5*size.y, 0)
		for j in range(0, letter.size()-2, 2):
			var a = corner+Vector3(letter[j]*size.x, -letter[j+1]*size.y, 0)
			var b = corner+Vector3(letter[j+2]*size.x, -letter[j+3]*size.y, 0)
			var along = 0.07*size.y*(b-a).normalized()
			var side = Vector3(-along.y, along.x, 0)
			add_face([ a-along-side, b+along-side, b+along+side, a-along+side ], Vector3.BACK, color)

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

static func get_text_mesh(text: String) -> TextMesh:
	if !text_meshes.has(text):
		var text_mesh = TextMesh.new()
		text_mesh.text = text
		text_mesh.font_size = 32
		text_mesh.pixel_size = 0.017
		text_mesh.depth = 0.0
		text_mesh.curve_step = 5.0
		text_meshes[text] = text_mesh
	return text_meshes[text]

# Shortens names the way American signs do, but keeps names like North Street from losing their only word
static func abbreviate(street_name: String) -> String:
	var words = Array(street_name.split(" ", false))
	var last = words.size()-1
	if last > 0 and DIRECTIONS.has(words[last]):
		words[last] = DIRECTIONS[words[last]]
		last -= 1
	if last > 0 and STREET_TYPES.has(words[last]) and words[0] != "The":
		words[last] = STREET_TYPES[words[last]]
	if last > 1 and DIRECTIONS.has(words[0]):
		words[0] = DIRECTIONS[words[0]]
	return " ".join(words)

# Every name runs along its own street away from the intersection and can be read from both sides
func add_name_sign(text: SurfaceTool, name_sign, units_per_meter: float, is_american: bool):
	var origin = Vector3(name_sign.position.x, name_sign.height, name_sign.position.y)
	for i in range(name_sign.names.size()):
		var along = Vector3(name_sign.directions[i].x, 0, name_sign.directions[i].y)
		frame = Transform3D(Basis(along, Vector3.UP, along.cross(Vector3.UP)).scaled(units_per_meter*Vector3.ONE), origin)
		if i == 0:
			var height = NAME_HEIGHT+BLADE_HEIGHT*name_sign.names.size()
			add_box(Vector3(0, 0.5*height, 0), Vector3(0.07, height, 0.07), POLE)
		var text_mesh = get_text_mesh(abbreviate(name_sign.names[i]) if is_american else name_sign.names[i])
		var width = text_mesh.get_aabb().size.x+0.4
		var center = Vector3(0.5*width-0.1, NAME_HEIGHT+(i+0.5)*(BLADE_HEIGHT+0.03), 0)
		add_box(center, Vector3(width, BLADE_HEIGHT, 0.08), NAME_GREEN if is_american else NAME_BLUE)
		for turn in [ 0.0, PI ]:
			text.append_from(text_mesh, 0, frame*Transform3D(Basis(Vector3.UP, turn), center+Vector3(0, 0, 0.045).rotated(Vector3.UP, turn)))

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
