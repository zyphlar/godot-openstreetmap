extends RefCounted

# Builds locomotives and railway cars with the material of traffic_models.gd. They look towards -Z, stand on the rails, and sizes are in meters

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const TrafficModels = preload("res://addons/openstreetmap/traffic_models.gd")

const TINT = TrafficModels.TINT
const GLASS = TrafficModels.GLASS
const BLACK = TrafficModels.BLACK
const GRAY = TrafficModels.GRAY
const LAMP = TrafficModels.LAMP
const RUST = Color(0.27, 0.2, 0.16)

# Length, width and height, whether the last one looks back, and whether all of a train share one color
const CARS = {
	"locomotive": [ 21.0, 3.1, 4.7, false, true ],
	"boxcar": [ 16.5, 3.1, 4.6, false, false ],
	"hopper": [ 15.5, 3.1, 4.4, false, false ],
	"tank": [ 15.0, 3.0, 4.3, false, false ],
	"container": [ 17.0, 2.8, 4.1, false, false ],
	"coach": [ 25.0, 3.05, 4.4, false, true ],
	"tram": [ 14.0, 2.65, 3.7, true, true ],
}
# Free space between two cars
const COUPLING = 1.0
const FLOOR = 1.15
# These have to match the signs in traffic_signs.gd
const LAMP_HEIGHT = 2.3
const ARM_HEIGHT = 1.05

# Returns the models of a random train from the front to the back
static func compose(kind: String, random: RandomNumberGenerator, has_stations: bool = false) -> Array:
	if kind != "rail":
		return [ "tram", "tram" ]
	if random.randf() < (0.7 if has_stations else 0.35):
		return [ "locomotive" ]+range(random.randi_range(4, 6)).map(func(_i): return "coach")
	var result = [ "locomotive", "locomotive" ]
	while result.size() < 14:
		# Cars of the same kind often travel together
		var model = [ "boxcar", "hopper", "tank", "container" ][random.randi()%4]
		for i in range(random.randi_range(1, 4)):
			result.append(model)
	return result

static func make(model: String, material: Material) -> Mesh:
	var shapes = Shapes.new()
	var size = CARS[model]
	add_wheels(shapes, size)
	match model:
		"locomotive": add_locomotive(shapes, size)
		"boxcar": add_boxcar(shapes, size)
		"hopper": add_hopper(shapes, size)
		"tank": add_tank(shapes, size)
		"container": add_container(shapes, size)
		"coach": add_coach(shapes, size, false)
		"tram": add_coach(shapes, size, true)
	return shapes.commit(material)

# One meter of a barrier
static func arm(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = TINT
	shapes.add_box(Vector3.ZERO, Vector3(1.0, 0.12, 0.05))
	return shapes.commit(material)

static func lamp(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = TrafficModels.BRAKE_LIGHT
	shapes.add_ball(Vector3.ZERO, Vector3(0.17, 0.17, 0.05), 10)
	return shapes.commit(material)

static func add_wheels(shapes, size):
	for end in [ -1, 1 ]:
		var middle = end*(0.5*size[0]-0.18*size[0])
		shapes.color = BLACK
		for side in [ -1, 1 ]:
			shapes.add_box(Vector3(0.95*side, 0.55, middle), Vector3(0.16, 0.35, 2.6))
			for axle in [ -0.9, 0.9 ]:
				shapes.color = RUST
				shapes.add_tube([ Vector3(0.68*side, 0.46, middle+axle), Vector3(0.8*side, 0.46, middle+axle) ], [ 0.46, 0.46 ], 12)
				shapes.color = BLACK
		shapes.add_box(Vector3(0, 0.85, end*(0.5*size[0]+0.3)), Vector3(0.25, 0.25, 1.0))
	shapes.color = BLACK
	shapes.add_box(Vector3(0, 0.95, 0), Vector3(0.8*size[1], 0.3, size[0]))

# A cab behind a short nose, with a long hood over the engine
static func add_locomotive(shapes, size):
	var half = 0.5*size[0]
	var wide = 0.5*size[1]
	shapes.color = TINT
	shapes.add_box(Vector3(0, FLOOR+0.12, 0), Vector3(size[1], 0.35, size[0]))
	shapes.add_loft([ Shapes.box_ring(Vector3(0, 2.0, -half+0.7), Vector3(1.7, 1.5, 0), 0), Shapes.box_ring(Vector3(0, 2.1, -half+2.2), Vector3(2.0, 1.8, 0), 0) ])
	shapes.add_loft([ [ Vector3(-0.95*wide, FLOOR, -half+2.1), Vector3(0.95*wide, FLOOR, -half+2.1), Vector3(0.95*wide, 3.2, -half+2.1), Vector3(0.8*wide, 4.4, -half+2.3), Vector3(-0.8*wide, 4.4, -half+2.3), Vector3(-0.95*wide, 3.2, -half+2.1) ],
		[ Vector3(-0.95*wide, FLOOR, -half+4.8), Vector3(0.95*wide, FLOOR, -half+4.8), Vector3(0.95*wide, 3.2, -half+4.8), Vector3(0.8*wide, 4.4, -half+4.8), Vector3(-0.8*wide, 4.4, -half+4.8), Vector3(-0.95*wide, 3.2, -half+4.8) ] ])
	shapes.add_box(Vector3(0, 2.6, 2.1), Vector3(2.0, 2.8, size[0]-6.4))
	shapes.color = GLASS
	for side in [ -1, 1 ]:
		shapes.add_box(Vector3(0.62*side, 3.55, -half+2.12), Vector3(0.95, 0.6, 0.12))
		shapes.add_box(Vector3(0.93*side*wide, 3.4, -half+3.5), Vector3(0.16, 0.7, 1.5))
	shapes.color = GRAY
	for z in [ -1.5, 3.0, 6.5 ]:
		shapes.add_box(Vector3(0, 4.08, z), Vector3(1.5, 0.25, 1.8))
	for side in [ -1, 1 ]:
		shapes.add_tube([ Vector3(0.97*side*wide, 2.35, -half+5.0), Vector3(0.97*side*wide, 2.35, half-0.3) ], [ 0.03, 0.03 ], 4)
		for z in range(6):
			shapes.add_box(Vector3(0.97*side*wide, 1.85, -half+5.2+z*3.0), Vector3(0.05, 1.0, 0.05))
	shapes.color = LAMP
	for x in [ -0.25, 0.25 ]:
		shapes.add_box(Vector3(x, 4.2, -half+2.2), Vector3(0.3, 0.25, 0.14))
		shapes.add_box(Vector3(3.6*x, 1.55, -half+0.62), Vector3(0.25, 0.2, 0.16))

static func add_boxcar(shapes, size):
	shapes.color = TINT
	shapes.add_box(Vector3(0, 0.5*(FLOOR+size[2]-0.15), 0), Vector3(0.96*size[1], size[2]-0.15-FLOOR, size[0]))
	for side in [ -1, 1 ]:
		for i in range(9):
			if i != 4:
				shapes.add_box(Vector3(0.485*side*size[1], 0.5*(FLOOR+size[2]-0.15), (i-4)*size[0]/9.2), Vector3(0.1, size[2]-0.3-FLOOR, 0.1))
		shapes.color = GRAY
		shapes.add_box(Vector3(0.49*side*size[1], 0.5*(FLOOR+size[2]-0.35), 0), Vector3(0.09, size[2]-0.6-FLOOR, 2.4))
		shapes.color = TINT
	shapes.color = GRAY
	shapes.add_box(Vector3(0, size[2]-0.08, 0), Vector3(0.9*size[1], 0.14, size[0]))

# The ends slope down to the outlets at the bottom
static func add_hopper(shapes, size):
	var half = 0.5*size[0]
	var wide = 0.48*size[1]
	shapes.color = TINT
	var rings = [ ]
	for station in [ [ -half, 3.2 ], [ -half+3.2, 1.0 ], [ half-3.2, 1.0 ], [ half, 3.2 ] ]:
		rings.append([ Vector3(-wide, station[1], station[0]), Vector3(wide, station[1], station[0]), Vector3(wide, 3.9, station[0]), Vector3(0.55*wide, size[2], station[0]), Vector3(-0.55*wide, size[2], station[0]), Vector3(-wide, 3.9, station[0]) ])
	shapes.add_loft(rings)
	shapes.color = GRAY
	for side in [ -1, 1 ]:
		for end in [ -1, 1 ]:
			shapes.add_box(Vector3(0.9*side*wide, 2.1, end*(half-0.15)), Vector3(0.12, 2.2, 0.12))
	for z in range(3):
		shapes.add_box(Vector3(0, size[2]+0.03, (z-1)*0.28*size[0]), Vector3(0.9, 0.08, 0.27*size[0]))

static func add_tank(shapes, size):
	var half = 0.5*size[0]-0.5
	var radius = 0.5*(size[2]-0.35-FLOOR)
	shapes.color = TINT
	shapes.add_tube([ Vector3(0, FLOOR+radius, -half), Vector3(0, FLOOR+radius, -half+0.5), Vector3(0, FLOOR+radius, half-0.5), Vector3(0, FLOOR+radius, half) ], [ 0.6*radius, radius, radius, 0.6*radius ], 14)
	shapes.color = GRAY
	shapes.add_tube([ Vector3(0, FLOOR+2.0*radius-0.1, 0), Vector3(0, size[2], 0) ], [ 0.5, 0.45 ], 10)
	shapes.add_box(Vector3(0, FLOOR+2.0*radius+0.02, 0), Vector3(1.3, 0.05, 3.0))

static func add_container(shapes, size):
	shapes.color = GRAY
	shapes.add_box(Vector3(0, FLOOR, 0), Vector3(size[1], 0.2, size[0]))
	shapes.color = TINT
	shapes.add_box(Vector3(0, FLOOR+1.45, 0), Vector3(2.44, 2.6, 12.2))
	for side in [ -1, 1 ]:
		for i in range(20):
			shapes.add_box(Vector3(1.22*side, FLOOR+1.45, (i-9.5)*0.6), Vector3(0.07, 2.3, 0.25))

static func add_coach(shapes, size, is_front: bool):
	var half = 0.5*size[0]
	var wide = 0.5*size[1]
	var top = size[2]
	var low = 0.45 if is_front else FLOOR-0.2
	var ring = func(z, w, t): return [ Vector3(-w, low, z), Vector3(w, low, z), Vector3(w, t-0.6, z), Vector3(0.7*w, t, z), Vector3(-0.7*w, t, z), Vector3(-w, t-0.6, z) ]
	shapes.color = Color(0.82, 0.83, 0.84)
	shapes.add_loft([ ring.call(-half, 0.8*wide, top-0.5), ring.call(-half+1.3, wide, top), ring.call(half, wide, top) ] if is_front else [ ring.call(-half, wide, top), ring.call(half, wide, top) ])
	var windows = 5 if is_front else 11
	var step = (size[0]-3.2)/windows
	for side in [ -1, 1 ]:
		shapes.color = TINT
		shapes.add_box(Vector3(side*wide, low+0.45, 0.6 if is_front else 0.0), Vector3(0.04, 0.5, size[0]-(1.4 if is_front else 0.1)))
		shapes.color = GLASS
		for i in range(windows):
			shapes.add_box(Vector3(side*wide, 2.55, -half+2.0+(i+0.5)*step), Vector3(0.05, 0.95, 0.78*step))
	if is_front:
		shapes.color = GLASS
		shapes.add_face([ Vector3(-0.72*wide, 1.75, -half-0.02), Vector3(0.72*wide, 1.75, -half-0.02), Vector3(0.72*wide, top-1.15, -half-0.02), Vector3(-0.72*wide, top-1.15, -half-0.02) ], Vector3(0, 2, 0))
		shapes.color = LAMP
		for x in [ -1, 1 ]:
			shapes.add_box(Vector3(0.6*x*wide, 1.1, -half), Vector3(0.3, 0.18, 0.1))
