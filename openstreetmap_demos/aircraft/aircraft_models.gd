extends RefCounted

# Builds a helicopter and a biplane without model files. They look towards +Z like the car, stand on zero, and sizes are in meters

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

# A flat section of an upright fin, with its length along Z
static func blade_ring(center: Vector3, length: float, width: float) -> Array:
	return [ Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5) ].map(func(p): return center+Vector3(width*p.x, 0, length*p.y))

# The same for a wing
static func blade_ring_across(center: Vector3, length: float, height: float) -> Array:
	return [ Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5) ].map(func(p): return center+Vector3(0, height*p.x, length*p.y))
