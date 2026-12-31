extends RefCounted

# Builds a helicopter, a biplane and a jet without model files. They look towards +Z like the car, stand on zero, and sizes are in meters

const Shapes = preload("res://addons/openstreetmap/shapes.gd")

const GLASS = Color(0.1, 0.16, 0.2)
const METAL = Color(0.5, 0.51, 0.53)
const DARK = Color(0.07, 0.07, 0.08)
const CREAM = Color(0.93, 0.88, 0.74)
const RED = Color(0.72, 0.1, 0.08)
const BLUE = Color(0.1, 0.27, 0.55)
const WHITE = Color(0.92, 0.93, 0.93)
const WOOD = Color(0.45, 0.28, 0.14)

const ROTOR_RADIUS = 5.0
const WING_SPAN = 9.0
const JET_SPAN = 13.0
# The middle of the right engine
const ENGINE = Vector3(1.55, 2.15, -3.4)

static func material() -> Material:
	var result = StandardMaterial3D.new()
	result.vertex_color_use_as_albedo = true
	result.vertex_color_is_srgb = true
	result.roughness = 0.45
	result.metallic_specular = 0.5
	return result

static func helicopter() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = GLASS
	shapes.add_ball(Vector3(0, 1.45, 1.15), Vector3(0.82, 0.85, 1.25), 16)
	shapes.color = BLUE
	shapes.add_tube([ Vector3(0, 1.4, 1.0), Vector3(0, 1.5, 0.0), Vector3(0, 1.6, -1.1), Vector3(0, 1.75, -1.9) ], [ Vector2(0.86, 0.9), Vector2(0.9, 0.95), Vector2(0.7, 0.75), Vector2(0.3, 0.32) ], 14)
	shapes.add_ball(Vector3(0, 0.95, 1.05), Vector3(0.75, 0.45, 1.2), 14)
	shapes.color = WHITE
	shapes.add_tube([ Vector3(0, 1.72, -1.6), Vector3(0, 1.95, -5.6) ], [ 0.26, 0.13 ], 10)
	shapes.add_loft([ blade_ring(Vector3(0, 1.75, -5.2), 0.9, 0.07), blade_ring(Vector3(0, 3.1, -5.9), 0.45, 0.05) ])
	shapes.add_box(Vector3(0, 1.9, -4.6), Vector3(1.7, 0.05, 0.45))
	shapes.color = METAL
	shapes.add_tube([ Vector3(0, 2.3, -0.1), Vector3(0, 2.95, -0.1) ], [ 0.3, 0.09 ], 8)
	shapes.color = DARK
	for x in [ -0.95, 0.95 ]:
		shapes.add_tube([ Vector3(x, 0.3, 2.1), Vector3(x, 0.06, 1.7), Vector3(x, 0.06, -1.2) ], [ 0.05, 0.05, 0.05 ], 6)
		for z in [ 1.1, -0.6 ]:
			shapes.add_tube([ Vector3(x, 0.08, z), Vector3(0.5*x, 0.85, z) ], [ 0.04, 0.04 ], 6)
	return shapes.commit(material())

# The middle of the main rotor is at zero
static func rotor() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = DARK
	shapes.add_box(Vector3.ZERO, Vector3(2*ROTOR_RADIUS, 0.04, 0.26))
	shapes.add_box(Vector3.ZERO, Vector3(0.26, 0.04, 2*ROTOR_RADIUS))
	shapes.add_ball(Vector3.ZERO, Vector3(0.22, 0.14, 0.22), 8)
	return shapes.commit(material())

static func tail_rotor() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = DARK
	shapes.add_box(Vector3.ZERO, Vector3(0.03, 1.7, 0.13))
	shapes.add_ball(Vector3.ZERO, Vector3(0.12, 0.08, 0.08), 6)
	return shapes.commit(material())

static func biplane() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = METAL
	shapes.add_tube([ Vector3(0, 1.35, 1.75), Vector3(0, 1.35, 2.35) ], [ 0.62, 0.55 ], 14)
	shapes.color = RED
	shapes.add_tube([ Vector3(0, 1.35, 1.8), Vector3(0, 1.35, 0.6), Vector3(0, 1.35, -1.2), Vector3(0, 1.4, -4.0) ], [ Vector2(0.55, 0.55), Vector2(0.58, 0.62), Vector2(0.46, 0.52), Vector2(0.09, 0.16) ], 14)
	# The seat, with a wind shield in front of it
	shapes.color = DARK
	shapes.add_ball(Vector3(0, 1.84, -0.75), Vector3(0.34, 0.1, 0.48), 12)
	shapes.color = GLASS
	shapes.add_loft([ [ Vector3(-0.3, 1.85, -0.15), Vector3(0.3, 1.85, -0.15), Vector3(0.22, 2.12, -0.32), Vector3(-0.22, 2.12, -0.32) ], [ Vector3(-0.3, 1.85, -0.19), Vector3(0.3, 1.85, -0.19), Vector3(0.22, 2.12, -0.36), Vector3(-0.22, 2.12, -0.36) ] ])
	shapes.color = CREAM
	for wing in [ [ 0.95, 0.65, 0.5*WING_SPAN-0.4 ], [ 2.65, 0.95, 0.5*WING_SPAN ] ]:
		for side in [ -1, 1 ]:
			shapes.add_loft([ blade_ring_across(Vector3(0, wing[0], wing[1]), 1.35, 0.13), blade_ring_across(Vector3(side*wing[2], wing[0]+0.18, wing[1]), 1.2, 0.08) ])
	shapes.color = RED
	shapes.add_loft([ blade_ring(Vector3(0, 1.4, -3.6), 0.95, 0.07), blade_ring(Vector3(0, 2.45, -4.05), 0.55, 0.05) ])
	shapes.color = CREAM
	shapes.add_box(Vector3(0, 1.45, -3.75), Vector3(2.9, 0.06, 0.8))
	shapes.color = WOOD
	for side in [ -1, 1 ]:
		for z in [ 0.45, -0.3 ]:
			shapes.add_tube([ Vector3(side*3.1, 1.08, 0.65+z), Vector3(side*3.1, 2.77, 0.95+z) ], [ 0.045, 0.045 ], 6)
			shapes.add_tube([ Vector3(side*0.4, 1.7, 0.65+z), Vector3(side*0.6, 2.66, 0.95+z) ], [ 0.035, 0.035 ], 6)
	shapes.color = METAL
	for side in [ -1, 1 ]:
		shapes.add_tube([ Vector3(side*0.3, 0.95, 1.2), Vector3(side*0.85, 0.36, 1.35) ], [ 0.05, 0.05 ], 6)
	shapes.add_tube([ Vector3(-0.9, 0.36, 1.35), Vector3(0.9, 0.36, 1.35) ], [ 0.04, 0.04 ], 6)
	shapes.add_tube([ Vector3(0, 1.2, -3.7), Vector3(0, 0.95, -4.1) ], [ 0.04, 0.05 ], 6)
	shapes.color = DARK
	for side in [ -1, 1 ]:
		shapes.add_tube([ Vector3(side*0.85, 0.36, 1.35), Vector3(side*0.99, 0.36, 1.35) ], [ 0.36, 0.36 ], 14)
	return shapes.commit(material())

static func propeller() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = WOOD
	shapes.add_box(Vector3.ZERO, Vector3(0.17, 2.1, 0.05))
	shapes.color = METAL
	shapes.add_ball(Vector3(0, 0, 0.05), Vector3(0.14, 0.14, 0.2), 8)
	return shapes.commit(material())

static func jet() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = WHITE
	var body = [ [ 7.0, 1.42, 0.12 ], [ 6.5, 1.47, 0.42 ], [ 5.6, 1.56, 0.7 ], [ 4.4, 1.66, 0.92 ], [ 3.0, 1.7, 0.98 ], [ -2.4, 1.7, 0.98 ], [ -4.4, 1.86, 0.72 ], [ -6.6, 2.2, 0.16 ] ]
	shapes.add_tube(body.map(func(ring): return Vector3(0, ring[1], ring[0])), body.map(func(ring): return Vector2(ring[2], ring[2])), 18)
	# Wings, fins and winglets sweep back
	for side in [ -1, 1 ]:
		shapes.color = WHITE
		shapes.add_loft([ blade_ring_across(Vector3(side*0.5, 1.05, 0.5), 3.4, 0.3), blade_ring_across(Vector3(side*6.2, 1.5, -1.9), 1.1, 0.1) ])
		shapes.add_loft([ blade_ring_across(Vector3(0, 4.45, -6.4), 1.5, 0.12), blade_ring_across(Vector3(side*2.4, 4.5, -7.2), 0.7, 0.06) ])
		shapes.color = BLUE
		shapes.add_loft([ blade_ring(Vector3(side*6.2, 1.5, -1.9), 1.1, 0.08), blade_ring(Vector3(side*0.5*JET_SPAN, 2.5, -2.6), 0.45, 0.04) ])
	shapes.add_loft([ blade_ring(Vector3(0, 2.1, -5.0), 2.6, 0.18), blade_ring(Vector3(0, 4.5, -6.5), 1.5, 0.1) ])
	for side in [ -1, 1 ]:
		var engine = ENGINE*Vector3(side, 1, 1)
		shapes.color = WHITE
		shapes.add_box(engine-Vector3(side*0.55, 0.05, 0), Vector3(0.7, 0.16, 1.5))
		shapes.color = METAL
		shapes.add_tube(range(15).map(func(i): return engine+Vector3(0.48*cos(TAU*i/14), 0.48*sin(TAU*i/14), 1.32)), range(15).map(func(_i): return 0.05), 6)
		shapes.add_tube([ -1.45, -0.9, 0.6, 1.2 ].map(func(z): return engine+Vector3(0, 0, z)), [ 0.32, 0.46, 0.56, 0.5 ], 14)
		shapes.color = DARK
		shapes.add_tube([ engine+Vector3(0, 0, 1.17), engine+Vector3(0, 0, 1.2) ], [ 0.46, 0.46 ], 14)
		shapes.add_tube([ engine-Vector3(0, 0, 1.4), engine-Vector3(0, 0, 1.55) ], [ 0.27, 0.25 ], 12)
		# Windows of the cabin, and a stripe below them
		for i in range(6):
			shapes.add_ball(Vector3(side*0.945, 1.95, 2.9-0.95*i), Vector3(0.03, 0.19, 0.15), 10)
		shapes.color = BLUE
		shapes.add_box(Vector3(side*0.965, 1.5, 0.5), Vector3(0.05, 0.1, 6.4))
		# Windows of the cockpit lie on the skin
		shapes.color = GLASS
		for window in [ [ 0.05, 0.62 ], [ 0.7, 1.15 ] ]:
			for i in range(4):
				var angles = [ lerp(window[0], window[1], 0.25*i), lerp(window[0], window[1], 0.25*(i+1)) ]
				var rings = [ 0.93, 1.035 ].map(func(share): return [ cockpit_place(side, angles[0], 0.0, share), cockpit_place(side, angles[1], 0.0, share), cockpit_place(side, angles[1], 1.0, share), cockpit_place(side, angles[0], 1.0, share) ])
				shapes.add_loft(rings)
	# Two wheels below the wings and one below the nose
	for wheel in [ Vector3(-1.35, 0.3, -0.6), Vector3(1.35, 0.3, -0.6), Vector3(0, 0.26, 4.9) ]:
		shapes.color = METAL
		shapes.add_tube([ wheel, Vector3(0.8*wheel.x, 1.2, wheel.z) ], [ 0.06, 0.08 ], 6)
		shapes.color = DARK
		for x in [ -0.13, 0.13 ]:
			shapes.add_tube([ wheel+Vector3(x-0.06, 0, 0), wheel+Vector3(x+0.06, 0, 0) ], [ wheel.y, wheel.y ], 12)
	return shapes.commit(material())

# Returns a place on the skin between the nose and the cabin, with the angle from the top
static func cockpit_place(side: float, angle: float, along: float, share: float) -> Vector3:
	var radius = share*lerp(0.7, 0.855, along)
	return Vector3(side*sin(angle)*radius, lerp(1.56, 1.63, along)+cos(angle)*radius, lerp(5.6, 4.75, along))

static func fan() -> Mesh:
	var shapes = Shapes.new()
	shapes.color = METAL
	for i in range(5):
		shapes.frame = Transform3D(Basis(Vector3.BACK, PI*i/5), Vector3.ZERO)
		shapes.add_box(Vector3.ZERO, Vector3(0.05, 0.84, 0.03))
	shapes.frame = Transform3D.IDENTITY
	shapes.color = WHITE
	shapes.add_ball(Vector3(0, 0, 0.03), Vector3(0.13, 0.13, 0.18), 10)
	return shapes.commit(material())

# A flat section of an upright fin, with its length along Z
static func blade_ring(center: Vector3, length: float, width: float) -> Array:
	return [ Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5) ].map(func(p): return center+Vector3(width*p.x, 0, length*p.y))

# The same for a wing
static func blade_ring_across(center: Vector3, length: float, height: float) -> Array:
	return [ Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5) ].map(func(p): return center+Vector3(0, height*p.x, length*p.y))
