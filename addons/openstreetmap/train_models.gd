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

# Heights of cars that people can enter above the rails, the middle of each door along the car, and how much the cab in front takes of the length
const INTERIORS = {
	"coach": { floor = 1.2, low = 1.0, sill = 2.0, lintel = 3.05, eave = 3.75, door_top = 3.35, doors = [ -7.2, 7.2 ], cab = 0.0 },
	"tram": { floor = 0.5, low = 0.38, sill = 1.35, lintel = 2.5, eave = 3.05, door_top = 2.6, doors = [ -1.9, 1.9 ], cab = 2.0 },
}
const WALL = 0.1
const DOOR_WIDTH = 1.5
const WINDOW_STEP = 1.9
const PILLAR = 0.24
const SEAT_STEP = 1.0
const SEAT_HEIGHT = 0.46
# Stairs outside of the doors have steps of up to this height, and this depth
const STAIR_RISE = 0.2
const STAIR_DEPTH = 0.28
# Half of the width of the aisle and of the openings between cars, and where the poles beside the doors stand
const AISLE = 0.5
const PASSAGE = 0.5
const POLE_OFFSET = 0.62
const BODY = Color(0.82, 0.83, 0.84)
const FLOOR_GRAY = Color(0.3, 0.31, 0.33)
const SEAT_BLUE = Color(0.13, 0.25, 0.42)
const YELLOW = Color(0.9, 0.68, 0.1)
const PANE = preload("res://addons/openstreetmap/materials/train_window.tres")

# Returns the models of a random train from the front to the back
static func compose(kind: String, random: RandomNumberGenerator, is_awaited: bool = false, has_stations: bool = false) -> Array:
	if kind != "rail":
		return [ "tram", "tram" ]
	if is_awaited or random.randf() < (0.7 if has_stations else 0.35):
		return [ "locomotive" ]+range(random.randi_range(4, 6)).map(func(_i): return "coach")
	var result = [ "locomotive", "locomotive" ]
	while result.size() < 14:
		# Cars of the same kind often travel together
		var model = [ "boxcar", "hopper", "tank", "container" ][random.randi()%4]
		for i in range(random.randi_range(1, 4)):
			result.append(model)
	return result

# One step of the stairs outside of a door, with its top in the middle of the axes
static func stair(material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = GRAY
	shapes.add_box(Vector3(0, -0.04, 0), Vector3(STAIR_DEPTH+0.04, 0.08, DOOR_WIDTH))
	shapes.color = YELLOW
	shapes.add_box(Vector3(0.5*STAIR_DEPTH, -0.035, 0), Vector3(0.05, 0.08, DOOR_WIDTH))
	return shapes.commit(material)

# Leave out the doors when door meshes move at their places
static func make(model: String, material: Material, has_doors: bool = true) -> Mesh:
	var shapes = Shapes.new()
	var panes = Shapes.new()
	var size = CARS[model]
	add_wheels(shapes, size, INTERIORS.get(model, { }).get("low", FLOOR))
	match model:
		"locomotive": add_locomotive(shapes, size)
		"boxcar": add_boxcar(shapes, size)
		"hopper": add_hopper(shapes, size)
		"tank": add_tank(shapes, size)
		"container": add_container(shapes, size)
		"coach", "tram": add_coach(shapes, panes, model, has_doors)
	return panes.commit(PANE, shapes.commit(material))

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

static func add_wheels(shapes, size, bottom: float):
	for end in [ -1, 1 ]:
		var middle = end*(0.5*size[0]-0.18*size[0])
		shapes.color = BLACK
		for side in [ -1, 1 ]:
			shapes.add_box(Vector3(0.95*side, 0.55, middle), Vector3(0.16, 0.35, 2.6))
			for axle in [ -0.9, 0.9 ]:
				shapes.color = RUST
				shapes.add_tube([ Vector3(0.68*side, 0.46, middle+axle), Vector3(0.8*side, 0.46, middle+axle) ], [ 0.46, 0.46 ], 12)
				shapes.color = BLACK
		shapes.add_box(Vector3(0, min(0.85, bottom-0.13), end*(0.5*size[0]+0.3)), Vector3(0.25, 0.25, 1.0))
	shapes.color = BLACK
	shapes.add_box(Vector3(0, min(0.95, bottom-0.07), 0), Vector3(0.8*size[1], 0.3 if bottom > 0.9 else 0.14, size[0]))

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

# People see through the windows of these cars and walk inside. Get their dimensions from INTERIORS
static func add_coach(shapes, panes, model: String, has_doors: bool):
	var size = CARS[model]
	var room = INTERIORS[model]
	var half = 0.5*size[0]
	var wide = 0.5*size[1]
	var top = size[2]
	var start = -half+room.cab
	if room.cab > 0:
		add_tram_cab(shapes, size, room)
	shapes.color = FLOOR_GRAY
	shapes.add_box(Vector3(0, 0.5*(room.low+room.floor), 0.5*(start+half)), Vector3(size[1], room.floor-room.low, half-start))
	# The bottom of the roof is the ceiling
	shapes.color = BODY
	shapes.add_loft([ start, half ].map(func(z): return [ Vector3(-wide, room.eave, z), Vector3(wide, room.eave, z), Vector3(0.7*wide, top, z), Vector3(-0.7*wide, top, z) ]))
	for column in get_columns(model):
		var middle = 0.5*(column[0]+column[1])
		var length = column[1]-column[0]
		for side in [ -1, 1 ]:
			var x = side*(wide-0.5*WALL)
			for part in { "wall": [ [ room.floor, room.eave ] ], "window": [ [ room.floor, room.sill ], [ room.lintel, room.eave ] ], "door": [ [ room.door_top, room.eave ] ] }[column[2]]:
				shapes.color = BODY
				shapes.add_box(Vector3(x, 0.5*(part[0]+part[1]), middle), Vector3(WALL, part[1]-part[0], length))
			if column[2] != "door":
				shapes.color = TINT
				shapes.add_box(Vector3(side*(wide+0.01), room.floor+0.4, middle), Vector3(0.03, 0.45, length))
			if column[2] == "window":
				add_pane(panes, Vector3(side*(wide-0.5*WALL), 0.5*(room.sill+room.lintel), middle), Vector2(length, room.lintel-room.sill))
	add_seats(shapes, model)
	for end in [ -1, 1 ] if room.cab == 0 else [ 1 ]:
		add_gangway(shapes, end*half, end, wide, room)
	for door in room.doors:
		for z in [ -0.5*DOOR_WIDTH-0.12, 0.5*DOOR_WIDTH+0.12 ]:
			for x in [ -POLE_OFFSET, POLE_OFFSET ]:
				shapes.color = YELLOW
				shapes.add_tube([ Vector3(x, room.floor, door+z), Vector3(x, room.eave, door+z) ], [ 0.022, 0.022 ], 5)
		if has_doors:
			for side in [ -1, 1 ]:
				for leaf in [ -1, 1 ]:
					shapes.frame = door_place(model, door, side, leaf, 0.0)
					panes.frame = shapes.frame
					add_door(shapes, panes, model)
			shapes.frame = Transform3D.IDENTITY
			panes.frame = Transform3D.IDENTITY

# Lists the parts of both side walls from the front to the back with their start, their end, and whether they are a wall, a window or a door
static func get_columns(model: String) -> Array:
	var half = 0.5*CARS[model][0]
	var room = INTERIORS[model]
	var result = [ ]
	var from = -half+room.cab
	for door in room.doors+[ INF ]:
		var to = min(door-0.5*DOOR_WIDTH, half)
		var count = max(1, roundi((to-from)/WINDOW_STEP))
		var step = (to-from)/count
		for i in range(count):
			var z = from+i*step
			result.append_array([ [ z, z+0.5*PILLAR, "wall" ], [ z+0.5*PILLAR, z+step-0.5*PILLAR, "window" ], [ z+step-0.5*PILLAR, z+step, "wall" ] ])
		if door < INF:
			result.append([ to, to+DOOR_WIDTH, "door" ])
			from = to+DOOR_WIDTH
	return result

static func add_pane(panes, center: Vector3, size: Vector2):
	var corners = [ [ -0.5, -0.5 ], [ -0.5, 0.5 ], [ 0.5, 0.5 ], [ 0.5, -0.5 ] ].map(func(corner): return center+Vector3(0, corner[0]*size.y, corner[1]*size.x))
	panes.add_face(corners, Vector3(0, center.y, center.z))

# Rows of benches on both sides of the aisle, which hide the wheels of low cars
# Lists the front of every bench as a place across and along the car, with the length up to the next one. People sit with their back to the end of the car
static func list_seats(model: String) -> Array:
	var room = INTERIORS[model]
	var half = 0.5*CARS[model][0]
	var from = -half+room.cab+0.15
	var result = [ ]
	for door in room.doors+[ INF ]:
		var to = min(door-0.5*DOOR_WIDTH-0.2, half-0.25)
		var count = floori((to-from)/SEAT_STEP+0.05)
		var step = (to-from)/max(count, 1)
		for i in range(count):
			for side in [ -1, 1 ]:
				result.append({ x = 0.5*side*(AISLE+0.5*CARS[model][1]-WALL), z = from+i*step, step = step })
		from = door+0.5*DOOR_WIDTH+0.2
	return result

static func add_seats(shapes, model: String):
	var room = INTERIORS[model]
	var inner = 0.5*CARS[model][1]-WALL
	for seat in list_seats(model):
		var x = seat.x
		var z = seat.z
		shapes.color = SEAT_BLUE
		shapes.add_box(Vector3(x, room.floor+SEAT_HEIGHT-0.06, z+0.28), Vector3(inner-AISLE, 0.12, 0.5))
		shapes.add_box(Vector3(x, room.floor+0.72, z+0.56), Vector3(inner-AISLE, 0.75, 0.1))
		shapes.color = FLOOR_GRAY
		# Wheels reach into low cars
		shapes.add_box(Vector3(x, room.floor+0.17, z+0.3) if room.cab == 0 else Vector3(x, room.floor+0.22, z+0.5*seat.step), Vector3(inner-AISLE-0.1, 0.34, 0.4) if room.cab == 0 else Vector3(inner-AISLE+0.02, 0.45, seat.step))

# A wall with an opening, and half of the bellows to the next car
static func add_gangway(shapes, z: float, end: int, wide: float, room):
	var opening = room.floor+2.05
	shapes.color = BODY
	for side in [ -1, 1 ]:
		shapes.add_box(Vector3(0.5*side*(wide+PASSAGE), 0.5*(room.floor+room.eave), z-0.04*end), Vector3(wide-PASSAGE, room.eave-room.floor, 0.08))
	shapes.add_box(Vector3(0, 0.5*(opening+room.eave), z-0.04*end), Vector3(2.0*PASSAGE, room.eave-opening, 0.08))
	shapes.color = BLACK
	var middle = z+end*0.27*COUPLING
	for side in [ -1, 1 ]:
		shapes.add_box(Vector3(side*(PASSAGE+0.05), 0.5*(room.floor+opening), middle), Vector3(0.1, opening-room.floor+0.1, 0.54*COUPLING))
	shapes.add_box(Vector3(0, opening+0.05, middle), Vector3(2.0*PASSAGE+0.2, 0.1, 0.54*COUPLING))
	shapes.color = FLOOR_GRAY
	shapes.add_box(Vector3(0, room.floor-0.05, middle), Vector3(2.0*PASSAGE+0.2, 0.1, 0.54*COUPLING))

static func add_tram_cab(shapes, size, room):
	var half = 0.5*size[0]
	var wide = 0.5*size[1]
	var top = size[2]
	var ring = func(z, w, t): return [ Vector3(-w, room.low, z), Vector3(w, room.low, z), Vector3(w, t-0.6, z), Vector3(0.7*w, t, z), Vector3(-0.7*w, t, z), Vector3(-w, t-0.6, z) ]
	shapes.color = BODY
	shapes.add_loft([ ring.call(-half, 0.8*wide, top-0.5), ring.call(-half+1.3, wide, top), ring.call(-half+room.cab, wide, top) ])
	shapes.color = GLASS
	shapes.add_face([ Vector3(-0.72*wide, 1.75, -half-0.02), Vector3(0.72*wide, 1.75, -half-0.02), Vector3(0.72*wide, top-1.15, -half-0.02), Vector3(-0.72*wide, top-1.15, -half-0.02) ], Vector3(0, 2, 0))
	for side in [ -1, 1 ]:
		shapes.color = GLASS
		shapes.add_box(Vector3(side*wide, 0.5*(room.sill+room.lintel), -half+1.65), Vector3(0.03, room.lintel-room.sill, 0.5))
		shapes.color = LAMP
		shapes.add_box(Vector3(0.6*side*wide, 1.1, -half), Vector3(0.3, 0.18, 0.1))

# Returns where one of the two leaves of a door is in the space of its car. Side is 1 on the right and leaf is 1 at the back, and the door is open at 1
static func door_place(model: String, door: float, side: int, leaf: int, open: float) -> Transform3D:
	var out = 0.05*smoothstep(0.0, 0.2, open)
	return Transform3D(Basis.IDENTITY, Vector3(side*(0.5*CARS[model][1]-0.5*WALL+out), INTERIORS[model].floor, door+leaf*DOOR_WIDTH*(0.25+0.48*open)))

# One leaf of a sliding door, which stands on zero
static func add_door(shapes, panes, model: String):
	var room = INTERIORS[model]
	var height = room.door_top-room.floor
	var leaf = 0.5*DOOR_WIDTH
	shapes.color = TINT
	shapes.add_box(Vector3(0, 0.4, 0), Vector3(0.06, 0.8, leaf))
	shapes.add_box(Vector3(0, height-0.1, 0), Vector3(0.06, 0.2, leaf))
	for z in [ -0.5*leaf+0.05, 0.5*leaf-0.05 ]:
		shapes.add_box(Vector3(0, 0.5*(height+0.6), z), Vector3(0.06, height-1.0, 0.1))
	add_pane(panes, Vector3(0.01, 0.5*(height+0.6), 0), Vector2(leaf-0.2, height-1.0))

static func door(model: String, material: Material) -> Mesh:
	var shapes = Shapes.new()
	var panes = Shapes.new()
	add_door(shapes, panes, model)
	return panes.commit(PANE, shapes.commit(material))

# Closes the gangway at the first and last car
static func end_door(model: String, material: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.color = TINT
	shapes.add_box(Vector3(0, INTERIORS[model].floor+1.0, 0), Vector3(2.0*PASSAGE, 2.05, 0.06))
	shapes.color = GLASS
	shapes.add_box(Vector3(0, INTERIORS[model].floor+1.45, 0), Vector3(0.5, 0.7, 0.08))
	return shapes.commit(material)
