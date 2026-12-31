extends RefCounted

# Builds the cars, cyclists and pedestrians. They look towards -Z, and sizes are in meters

const Shapes = preload("res://addons/openstreetmap/shapes.gd")

# The alpha of a color tells the shader to use the first or second tint of the instance, the skin tint, or to light up when braking
const TINT = Color(1, 1, 1, 0.8)
const SECOND_TINT = Color(1, 1, 1, 0.6)
const SKIN = Color(1, 1, 1, 0.4)
const BRAKE_LIGHT = Color(0.55, 0.03, 0.03, 0.2)
const GLASS = Color(0.07, 0.09, 0.11)
const BLACK = Color(0.05, 0.05, 0.055)
const GRAY = Color(0.62, 0.63, 0.65)
const LAMP = Color(0.93, 0.94, 0.9)
const REFLECTOR = Color(0.95, 0.5, 0.08)

# Motions of the shader, together with their strength in the UV. Limbs swing around the height in UV2.x, pedals turn from the angle in UV2.y, and wheels turn around the place in UV2.x
const STILL = 0.0
const SWING = 1.0
const PEDAL = 2.0
const WHEEL = 3.0

# Places on a bicycle, which looks towards -Z
const WHEEL_RADIUS = 0.34
const BACK_WHEEL = Vector3(0, WHEEL_RADIUS, 0.5)
const FRONT_WHEEL = Vector3(0, WHEEL_RADIUS, -0.52)
const CRANK = Vector3(0, 0.3, 0.08)
const PEDAL_RADIUS = 0.16
const HEAD = Vector3(0, 0.86, -0.36)
const GRIP = Vector3(0.24, 1.0, -0.36)
const SEAT = Vector3(0, 0.88, 0.2)

# Length, width and height, then the height of the hood and the belt line, and where the cabin begins and ends at its bottom and its roof as parts of the length from the front
const CARS = {
	"sedan": [ 4.6, 1.82, 1.45, 0.78, 0.92, 0.27, 0.86, 0.43, 0.7 ],
	"hatchback": [ 4.0, 1.76, 1.52, 0.86, 0.95, 0.22, 0.99, 0.4, 0.9 ],
	"suv": [ 4.7, 1.92, 1.78, 1.02, 1.12, 0.25, 0.99, 0.38, 0.93 ],
	"pickup": [ 5.5, 1.96, 1.85, 1.06, 1.14, 0.27, 0.62, 0.38, 0.59 ],
	"van": [ 5.2, 1.98, 2.15, 1.05, 1.15, 0.1, 0.99, 0.24, 0.97 ],
}

static func car(kind: String, material: Material) -> Mesh:
	var c = CARS[kind]
	var length = c[0]
	var half = 0.5*c[1]
	var shapes = Shapes.new()
	var z = func(part): return (part-0.5)*length
	# The lower body with rounded corners
	shapes.color = TINT
	var rings = [ ]
	for station in [ [ 0.0, c[3]-0.14, 0.86 ], [ 0.03, c[3]-0.04, 0.95 ], [ c[5], c[4], 1.0 ], [ 0.6, c[4], 1.0 ], [ 0.95, c[4]-0.02, 0.97 ], [ 1.0, c[4]-0.1, 0.9 ] ]:
		var w = half*station[2]
		var top = station[1]
		rings.append([ Vector3(-0.92*w, 0.22, z.call(station[0])), Vector3(-w, 0.42, z.call(station[0])), Vector3(-w, top-0.12, z.call(station[0])), Vector3(-0.92*w, top, z.call(station[0])), Vector3(0.92*w, top, z.call(station[0])), Vector3(w, top-0.12, z.call(station[0])), Vector3(w, 0.42, z.call(station[0])), Vector3(0.92*w, 0.22, z.call(station[0])) ])
	shapes.add_loft(rings)
	# Windows all around, with a roof and pillars on top of them
	var low = 0.9*half
	var high = 0.76*half
	var roof = c[2]-0.05
	var bottom = [ Vector3(-low, c[4]-0.02, z.call(c[5])), Vector3(low, c[4]-0.02, z.call(c[5])), Vector3(low, c[4]-0.02, z.call(c[6])), Vector3(-low, c[4]-0.02, z.call(c[6])) ]
	var top = [ Vector3(-high, roof, z.call(c[7])), Vector3(high, roof, z.call(c[7])), Vector3(high, roof, z.call(c[8])), Vector3(-high, roof, z.call(c[8])) ]
	shapes.color = GLASS
	shapes.add_loft([ bottom, top ])
	shapes.color = TINT
	shapes.add_loft([ top.map(func(p): return p*Vector3(1.04, 1, 1.02)), top.map(func(p): return p*Vector3(0.93, 1, 0.95)+Vector3(0, 0.05, 0)) ])
	for i in range(4):
		shapes.add_tube([ bottom[i], top[i] ], [ 0.045, 0.045 ], 4)
	for x in [ 0, 1 ]:
		var ends = [ bottom[0+x].lerp(bottom[3-x], 0.5), top[0+x].lerp(top[3-x], 0.45) ]
		shapes.add_tube(ends, [ 0.05, 0.05 ], 4)
		if kind == "van":
			# Vans only have windows in front
			var panel = [ ends[0], bottom[3-x], top[3-x], ends[1] ].map(func(p): return p+Vector3((-0.02 if x == 0 else 0.02), 0, 0))
			shapes.add_face(panel, Vector3.ZERO+Vector3(0, 1.5, 0))
	if kind == "pickup":
		# The open bed
		shapes.color = BLACK
		shapes.add_box(Vector3(0, c[4]+0.005, z.call(0.81)), Vector3(1.7*half, 0.02, 0.32*length))
	shapes.color = BLACK
	for x in [ -1, 1 ]:
		shapes.color = BLACK
		shapes.add_box(Vector3(x*(half+0.05), c[4]+0.06, z.call(c[5]+0.06)), Vector3(0.16, 0.13, 0.09))
		for part in [ 0.19, 0.81 ]:
			shapes.color = BLACK
			shapes.add_tube([ Vector3(x*(half-0.2), 0.33, z.call(part)), Vector3(x*(half+0.005), 0.33, z.call(part)) ], [ 0.33, 0.33 ], 14)
			shapes.color = GRAY
			shapes.add_tube([ Vector3(x*(half-0.02), 0.33, z.call(part)), Vector3(x*(half+0.09), 0.33, z.call(part)) ], [ 0.2, 0.17 ], 10)
		shapes.color = LAMP
		shapes.add_box(Vector3(x*0.66*half, c[3]-0.2, z.call(0.004)), Vector3(0.36, 0.13, 0.1))
		shapes.color = BRAKE_LIGHT
		shapes.add_box(Vector3(x*0.7*half, c[4]-0.24, z.call(0.997)), Vector3(0.32, 0.15, 0.08))
	shapes.color = BLACK
	shapes.add_box(Vector3(0, 0.42, z.call(0.0)), Vector3(1.1*half, 0.2, 0.06))
	shapes.add_box(Vector3(0, 0.32, z.call(0.995)), Vector3(1.7*half, 0.16, 0.08))
	shapes.color = LAMP
	shapes.add_box(Vector3(0, c[4]-0.3, z.call(1.0)), Vector3(0.36, 0.14, 0.04))
	return shapes.commit(material)

static func pedestrian(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.add_person({ }, func(part):
		var is_left = part.begins_with("left")
		shapes.uv = Vector2(STILL, 0)
		if part.ends_with("leg") or part.ends_with("shoe"):
			shapes.uv = Vector2(SWING, 0.4 if is_left else -0.4)
			shapes.uv2 = Vector2(0.92, 0)
		elif part.ends_with("arm") or part.ends_with("hand"):
			shapes.uv = Vector2(SWING, -0.35 if is_left else 0.35)
			shapes.uv2 = Vector2(1.42, 0)
		shapes.color = BLACK if part.ends_with("shoe") else SECOND_TINT if part.ends_with("leg") else SKIN if part.ends_with("hand") or part == "head" else TINT)
	shapes.uv = Vector2.ZERO
	shapes.color = Color(0.13, 0.09, 0.06)
	shapes.add_ball(Vector3(0, 1.71, 0.02), Vector3(0.09, 0.1, 0.1), 8)
	return shapes.commit(material)

# An empty bicycle, and a lower seat suits the player
static func bicycle(material: Material, seat: Vector3 = SEAT) -> Mesh:
	var shapes = Shapes.new()
	add_bicycle(shapes, seat)
	return shapes.commit(material)

static func add_bicycle(shapes, seat: Vector3 = SEAT):
	for hub in [ FRONT_WHEEL, BACK_WHEEL ]:
		shapes.uv = Vector2(WHEEL, 0)
		shapes.uv2 = Vector2(hub.z, 0)
		add_wheel(shapes, hub)
		shapes.uv = Vector2.ZERO
		shapes.uv2 = Vector2.ZERO
	add_frame(shapes, seat)
	add_fork(shapes)

# These make single parts for bicycles that move them one by one
static func bicycle_frame(material: Material, seat: Vector3) -> Mesh:
	var shapes = Shapes.new()
	add_frame(shapes, seat)
	return shapes.commit(material)

static func bicycle_fork(material: Material) -> Mesh:
	var shapes = Shapes.new()
	add_fork(shapes)
	return shapes.commit(material)

# The hub is at zero
static func bicycle_wheel(material: Material) -> Mesh:
	var shapes = Shapes.new()
	add_wheel(shapes, Vector3.ZERO)
	return shapes.commit(material)

# The axis is at zero, and the right pedal is in front
static func bicycle_crank(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = GRAY
	shapes.add_tube([ Vector3(-0.07, 0, 0), Vector3(0.07, 0, 0) ], [ 0.018, 0.018 ], 6)
	shapes.add_tube([ Vector3(0.035, 0, 0), Vector3(0.045, 0, 0) ], [ 0.08, 0.08 ], 12)
	for side in [ -1.0, 1.0 ]:
		shapes.add_tube([ Vector3(0.07*side, 0, 0), Vector3(0.07*side, 0, -PEDAL_RADIUS*side) ], [ 0.012, 0.012 ], 5)
	return shapes.commit(material)

static func bicycle_pedal(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = BLACK
	shapes.add_box(Vector3.ZERO, Vector3(0.1, 0.025, 0.09))
	return shapes.commit(material)

static func add_wheel(shapes, hub: Vector3):
	shapes.color = BLACK
	shapes.add_tube(range(17).map(func(i): return hub+0.32*Vector3(0, sin(TAU*i/16), cos(TAU*i/16))), range(17).map(func(_i): return 0.022), 5)
	shapes.color = GRAY
	for i in range(4):
		var spoke = 0.31*Vector3(0, sin(PI*i/4), cos(PI*i/4))
		shapes.add_tube([ hub-spoke, hub+spoke ], [ 0.005, 0.005 ], 3)
	# Reflectors show how fast the wheel turns
	shapes.color = REFLECTOR
	for side in [ -1.0, 1.0 ]:
		shapes.add_box(hub+side*0.21*Vector3(0, sin(PI/8), cos(PI/8)), Vector3(0.02, 0.05, 0.05))

static func add_frame(shapes, seat: Vector3):
	shapes.color = SECOND_TINT
	for line in [ [ BACK_WHEEL, CRANK ], [ BACK_WHEEL, seat ], [ CRANK, seat ], [ CRANK, HEAD ], [ seat-Vector3(0, 0.08, 0), HEAD ] ]:
		shapes.add_tube(line, [ 0.02, 0.02 ], 5)
	shapes.color = BLACK
	shapes.add_box(seat+Vector3(0, 0.04, 0.02), Vector3(0.14, 0.05, 0.26))

static func add_fork(shapes):
	shapes.color = SECOND_TINT
	shapes.add_tube([ HEAD+Vector3(0, 0.12, 0.03), FRONT_WHEEL ], [ 0.02, 0.02 ], 5)
	shapes.color = BLACK
	shapes.add_tube([ GRIP*Vector3(-1, 1, 1), GRIP ], [ 0.016, 0.016 ], 5)

static func cyclist(material: Material) -> Mesh:
	var shapes = Shapes.new()
	add_bicycle(shapes)
	# The rider leans ahead, and knees and feet follow the pedals
	shapes.color = TINT
	shapes.add_tube([ Vector3(0, 0.94, 0.2), Vector3(0, 1.18, 0.06), Vector3(0, 1.4, -0.12), Vector3(0, 1.48, -0.17) ], [ Vector2(0.15, 0.1), Vector2(0.15, 0.1), Vector2(0.18, 0.11), Vector2(0.08, 0.07) ], 8)
	for x in [ -1.0, 1.0 ]:
		shapes.color = TINT
		shapes.add_tube([ Vector3(0.18*x, 1.42, -0.12), Vector3(0.25*x, 1.2, -0.2), Vector3(0.2*x, 1.03, -0.35) ], [ 0.055, 0.045, 0.035 ], 6)
		shapes.uv2 = Vector2(0, 0.0 if x < 0 else PI)
		for part in [ [ Vector3(0.09*x, 0.94, 0.18), Vector3(0.1*x, 0.72, -0.2), 0.0, 0.55, 0.08, 0.06 ], [ Vector3(0.1*x, 0.72, -0.2), Vector3(0.1*x, 0.34, 0.06), 0.55, 1.0, 0.06, 0.042 ], [ Vector3(0.1*x, 0.31, 0.12), Vector3(0.1*x, 0.29, -0.1), 1.0, 1.0, 0.045, 0.035 ] ]:
			shapes.color = BLACK if part[2] == 1.0 else SECOND_TINT
			var first = shapes.vertices.size()
			shapes.add_tube([ part[0], part[1] ], [ part[4], part[5] ], 6)
			for i in range(first, shapes.vertices.size()):
				var t = clamp((shapes.vertices[i]-part[0]).dot(part[1]-part[0])/part[0].distance_squared_to(part[1]), 0.0, 1.0)
				shapes.uvs[i] = Vector2(PEDAL, lerp(part[2], part[3], t))
		shapes.uv2 = Vector2.ZERO
	shapes.color = SKIN
	shapes.add_tube([ Vector3(0, 1.46, -0.16), Vector3(0, 1.56, -0.2) ], [ 0.05, 0.05 ], 6)
	shapes.add_ball(Vector3(0, 1.63, -0.23), Vector3(0.08, 0.115, 0.1), 8)
	shapes.color = TINT
	shapes.add_ball(Vector3(0, 1.7, -0.21), Vector3(0.1, 0.09, 0.14), 8)
	return shapes.commit(material)
