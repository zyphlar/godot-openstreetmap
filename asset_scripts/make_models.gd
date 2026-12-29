extends SceneTree

# Builds the car, the fountain and the post box of the vehicle demo without model files. Run this with godot --headless --path . -s asset_scripts/make_models.gd after a change here, and it writes the meshes that the scenes show

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const FOLDER = "res://openstreetmap_demos/car/objects/"

# The car looks towards +Z, sizes are in meters, and zero is the origin of the vehicle. Each row has the place, the height of the upper edge and half of the width
const OUTLINE = [
	[ -2.25, 0.60, 0.80 ], [ -2.2, 0.72, 0.87 ], [ -2.05, 0.78, 0.92 ], [ -1.7, 0.80, 0.955 ], [ -1.2, 0.79, 0.965 ], [ -0.4, 0.765, 0.97 ], [ 0.4, 0.75, 0.97 ],
	[ 1.0, 0.73, 0.965 ], [ 1.5, 0.68, 0.95 ], [ 1.9, 0.60, 0.915 ], [ 2.15, 0.52, 0.85 ], [ 2.28, 0.44, 0.76 ], [ 2.33, 0.36, 0.70 ],
]
# Shares of the width from the sill to the upper edge
const PROFILE = [ 0.945, 0.975, 0.99, 1.0, 0.995, 0.975, 0.93 ]
const SILL = 0.04
const CROWN = 0.045
const WHEELS = [ 1.51, -1.25 ]
const WHEEL_HEIGHT = 0.17
const WHEEL_RADIUS = 0.38
const ARCH_RADIUS = 0.445
const WELL = 0.56
# The windows between the body and the roof, as half of the width, the front and the rear
const WINDOW_FOOT = [ 0.86, 1.02, -1.85 ]
const WINDOW_TOP = [ 0.63, 0.16, -1.2 ]
const ROOF = 1.2
# Share of the height where the paint of the roof starts
const GLASS_TOP = 0.93

const PAINT = Color(0.93, 0.72, 0.05)
const DARK = Color(0.05, 0.05, 0.055)
const CHROME = Color(0.72, 0.73, 0.75)
const HEADLIGHT = Color(0.93, 0.95, 0.97)
const TAILLIGHT = Color(0.6, 0.03, 0.03)
const STONE = Color(0.66, 0.64, 0.6)
const WATER = Color(0.35, 0.62, 0.78)
const MAILBOX = Color(0.72, 0.06, 0.05)

func _initialize():
	store(car_body(), "car_body")
	store(car_wheel(), "car_wheel")
	store(fountain(), "fountain")
	store(post_box(), "post_box")
	quit()

func store(mesh: ArrayMesh, name: String):
	print(name, " ", range(mesh.get_surface_count()).reduce(func(sum, i): return sum+mesh.surface_get_array_len(i)/3, 0), " triangles, error ", ResourceSaver.save(mesh, FOLDER+name+".res", ResourceSaver.FLAG_COMPRESS))

# Every surface gets the shapes of one material
func join(parts: Array) -> ArrayMesh:
	var result = ArrayMesh.new()
	for part in parts:
		var mesh = part[0].commit(part[1])
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
		result.surface_set_material(result.get_surface_count()-1, part[1])
	return result

func material(name: String, roughness: float, metallic = 0.0, color = null) -> StandardMaterial3D:
	var result = StandardMaterial3D.new()
	result.resource_name = name
	result.roughness = roughness
	result.metallic = metallic
	if color == null:
		result.vertex_color_use_as_albedo = true
		result.vertex_color_is_srgb = true
	else:
		result.albedo_color = color
	return result

# Draws a curved surface from a function of two numbers, and inside is any point behind it
func add_surface(shapes, get_point: Callable, columns: Array, rows: Array, inside: Vector3):
	var points = columns.map(func(u): return rows.map(func(v): return get_point.call(u, v)))
	var normals = [ ]
	for i in range(columns.size()):
		var column = [ ]
		for j in range(rows.size()):
			var along = points[min(i+1, columns.size()-1)][j]-points[max(i-1, 0)][j]
			var up = points[i][min(j+1, rows.size()-1)]-points[i][max(j-1, 0)]
			var normal = along.cross(up).normalized()
			var away = points[i][j]-Vector3(inside.x, inside.y, clamp(points[i][j].z, -absf(inside.z), absf(inside.z)))
			# Where a row shrinks to a point, the surface has no direction of its own
			column.append(away.normalized() if normal.length() < 0.5 else normal if normal.dot(away) > 0 else -normal)
		normals.append(column)
	for i in range(columns.size()-1):
		for j in range(rows.size()-1):
			for corners in [ [ [ 0, 0 ], [ 1, 0 ], [ 1, 1 ] ], [ [ 0, 0 ], [ 1, 1 ], [ 0, 1 ] ] ]:
				var p = corners.map(func(c): return points[i+c[0]][j+c[1]])
				if (p[1]-p[0]).cross(p[2]-p[0]).length_squared() > 0.0000000001:
					var n = corners.map(func(c): return normals[i+c[0]][j+c[1]])
					shapes.add_triangle(p[0], p[1], p[2], n[0], n[1], n[2])

# Returns the height of the upper edge or half of the width
func outline(z: float, index: int) -> float:
	for i in range(OUTLINE.size()-1):
		if z <= OUTLINE[i+1][0] or i == OUTLINE.size()-2:
			var share = (z-OUTLINE[i][0])/(OUTLINE[i+1][0]-OUTLINE[i][0])
			var before = OUTLINE[max(i-1, 0)]
			var after = OUTLINE[min(i+2, OUTLINE.size()-1)]
			return cubic_interpolate_in_time(OUTLINE[i][index], OUTLINE[i+1][index], before[index], after[index], share, OUTLINE[i+1][0]-OUTLINE[i][0], before[0]-OUTLINE[i][0], after[0]-OUTLINE[i][0])
	return 0.0

func lower_edge(z: float) -> float:
	for wheel in WHEELS:
		if absf(z-wheel) < ARCH_RADIUS:
			return max(SILL, WHEEL_HEIGHT+sqrt(ARCH_RADIUS*ARCH_RADIUS-(z-wheel)*(z-wheel)))
	return SILL+0.1*max(0.0, absf(z)-1.95)/0.35

func body_point(z: float, height: float, side: float, offset = 0.0) -> Vector3:
	var top = outline(z, 1)
	var share = clamp((height-SILL)/(top-SILL), 0.0, 1.0)*(PROFILE.size()-1)
	var i = mini(int(share), PROFILE.size()-2)
	return Vector3(side*(outline(z, 2)*lerp(PROFILE[i], PROFILE[i+1], share-i)+offset), height, z)

func side_point(z: float, share: float, side: float, offset = 0.0) -> Vector3:
	return body_point(z, lerp(lower_edge(z), outline(z, 1), share), side, offset)

func steps(count: int, from = 0.0, to = 1.0) -> Array:
	return range(count+1).map(func(i): return lerp(from, to, float(i)/count))

# Returns places along the car, with more of them around the wheels
func body_columns() -> Array:
	var result = steps(18, OUTLINE[0][0], OUTLINE[-1][0])+OUTLINE.map(func(row): return row[0])
	for wheel in WHEELS:
		result = result.filter(func(z): return absf(z-wheel) > ARCH_RADIUS)
		result.append_array([ wheel-ARCH_RADIUS-0.001, wheel+ARCH_RADIUS+0.001 ])
		result.append_array(steps(12).map(func(share): return wheel-ARCH_RADIUS*0.9999*cos(PI*share)))
	result.sort()
	return result

func window_point(angle: float, share: float) -> Vector3:
	var x = signf(cos(angle))*pow(absf(cos(angle)), 0.28)
	var z = signf(sin(angle))*pow(absf(sin(angle)), 0.28)
	var bend = 1.0-0.12*x*x*absf(z)
	var row = range(3).map(func(i): return lerp(WINDOW_FOOT[i], WINDOW_TOP[i], share))
	var middle = 0.5*(row[1]+row[2])
	var foot = outline(clamp(middle+z*bend*0.5*(row[1]-row[2]), row[2], row[1]), 1)
	return Vector3(row[0]*x*(1.0+0.03*sin(PI*share)), lerp(foot-0.03, ROOF-0.05, share), middle+z*bend*0.5*(row[1]-row[2]))

func roof_point(angle: float, share: float) -> Vector3:
	var edge = window_point(angle, 1.0)
	var center = Vector3(0, ROOF, 0.5*(WINDOW_TOP[1]+WINDOW_TOP[2]))
	var result = edge.lerp(center, share)
	result.y = lerp(edge.y, ROOF, 1.0-pow(1.0-share, 2.5))
	return result

func car_body() -> ArrayMesh:
	var paint = Shapes.new()
	var trim = Shapes.new()
	var glass = Shapes.new()
	var columns = body_columns()
	var inside = Vector3(0, 0.35, 1.7)
	for side in [ -1.0, 1.0 ]:
		add_surface(paint, func(z, share): return side_point(z, share, side), columns, steps(6), inside)
	add_surface(paint, top_point, columns, steps(6, -1.0, 1.0), Vector3(0, -3.0, 9.0))
	for z in [ OUTLINE[0][0], OUTLINE[-1][0] ]:
		add_surface(paint, func(across, share): return Vector3(across*side_point(z, share, 1.0).x, side_point(z, share, 1.0).y+CROWN*share*(1-across*across), z), steps(8, -1.0, 1.0), steps(6), Vector3(0, 0.35, 0))
	trim.color = DARK
	add_floor(trim, columns)
	var angles = steps(48, 0.0, TAU)
	add_surface(glass, window_point, angles, steps(5, 0.0, GLASS_TOP), Vector3(0, 0.3, 0.5))
	add_surface(paint, window_point, angles, steps(2, GLASS_TOP, 1.0), Vector3(0, 0.3, 0.5))
	add_surface(paint, roof_point, angles, steps(6), Vector3(0, -3.0, 9.0))
	for side in [ -1.0, 1.0 ]:
		for pillar in [ [ 0.93, 0.05 ], [ 0.08, 0.045 ], [ -0.86, 0.09 ] ]:
			add_pillar(paint, side, pillar[0], pillar[1])
		add_details(paint, trim, side)
	add_front_and_rear(trim)
	return join([ [ paint, material("car_paint", 0.32, 0.25, PAINT) ], [ trim, material("trim", 0.45) ], [ glass, material("glass", 0.08, 0.35, Color(0.035, 0.045, 0.055)) ] ])

func top_point(z: float, across: float) -> Vector3:
	return Vector3(across*outline(z, 2)*PROFILE[-1], outline(z, 1)+CROWN*(1-across*across), z)

# Closes the car from below, with room for the wheels
func add_floor(trim, columns: Array):
	for i in range(columns.size()-1):
		var a = columns[i]
		var b = columns[i+1]
		var is_well = WHEELS.any(func(wheel): return absf(0.5*(a+b)-wheel) < ARCH_RADIUS)
		var above = Vector3(0, 9, 0.5*(a+b))
		var low = [ SILL if is_well else lower_edge(a), SILL if is_well else lower_edge(b) ]
		var width = [ WELL if is_well else side_point(a, 0.0, 1.0).x, WELL if is_well else side_point(b, 0.0, 1.0).x ]
		trim.add_face([ Vector3(-width[0], low[0], a), Vector3(width[0], low[0], a), Vector3(width[1], low[1], b), Vector3(-width[1], low[1], b) ], above)
		for side in [ -1.0, 1.0 ] if is_well else [ ]:
			var outer = [ side_point(a, 0.0, side), side_point(b, 0.0, side) ]
			var inner = [ Vector3(side*WELL, outer[0].y, a), Vector3(side*WELL, outer[1].y, b) ]
			trim.add_face([ outer[0], outer[1], inner[1], inner[0] ], above)
			trim.add_face([ Vector3(side*WELL, SILL, a), Vector3(side*WELL, SILL, b), inner[1], inner[0] ], Vector3(0, 0.3, 0.5*(a+b)))

# The place goes from -1 at the rear end of the windows to 1 at the front
func add_pillar(paint, side: float, place: float, width: float):
	var get_point = func(across, share):
		var z = clamp(place+width*across, -1.0, 1.0)
		var angle = asin(signf(z)*pow(absf(z), 1/0.28))
		var p = window_point(angle, share)
		return Vector3(side*(p.x+0.006), p.y+0.002, p.z)
	add_surface(paint, get_point, steps(4, -1.0, 1.0), steps(5), Vector3(0, 0.3, 0.5))

func add_patch(shapes, side: float, from: float, to: float, low: float, high: float, offset = 0.005):
	add_surface(shapes, func(z, share): return side_point(z, share, side, offset), steps(3 if to-from > 0.1 else 1, from, to), steps(6, low, high), Vector3(0, 0.35, 1.7))

func add_details(paint, trim, side: float):
	trim.color = DARK
	for z in [ 0.98, -0.1, -0.92 ]:
		add_patch(trim, side, z-0.007, z+0.007, 0.12, 0.99)
	add_patch(trim, side, -0.78, 1.03, 0.0, 0.1)
	trim.color = CHROME
	for z in [ 0.07, -0.72 ]:
		trim.add_box(side_point(z, 0.8, side, 0.012), Vector3(0.03, 0.028, 0.17))
	paint.add_ball(Vector3(side*1.0, 0.86, 0.72), Vector3(0.11, 0.075, 0.07), 10)
	trim.color = DARK
	trim.add_tube([ Vector3(side*0.84, 0.75, 0.76), Vector3(side*0.97, 0.84, 0.73) ], [ 0.022, 0.022 ], 6)
	trim.add_box(Vector3(side*1.0, 0.86, 0.655), Vector3(0.17, 0.1, 0.012))
	trim.color = HEADLIGHT
	add_patch(trim, side, 2.0, 2.33, 0.6, 0.9, 0.006)
	trim.add_box(Vector3(side*0.56, 0.3, 2.335), Vector3(0.27, 0.085, 0.02))
	trim.color = TAILLIGHT
	add_patch(trim, side, -2.25, -2.0, 0.58, 0.88, 0.006)
	trim.add_box(Vector3(side*0.61, 0.465, -2.255), Vector3(0.36, 0.13, 0.02))

func add_front_and_rear(trim):
	trim.color = DARK
	trim.add_box(Vector3(0, 0.3, 2.335), Vector3(0.78, 0.075, 0.016))
	trim.add_box(Vector3(0, 0.19, 2.335), Vector3(1.2, 0.09, 0.016))
	trim.add_box(Vector3(0, 0.19, -2.255), Vector3(1.4, 0.12, 0.016))
	trim.color = HEADLIGHT
	for z in [ 2.345, -2.265 ]:
		trim.add_box(Vector3(0, 0.2 if z > 0 else 0.44, z), Vector3(0.32, 0.12, 0.012))
	trim.color = CHROME
	for side in [ -1, 1 ]:
		trim.add_tube([ Vector3(0.5*side, 0.1, -2.1), Vector3(0.5*side, 0.1, -2.29) ], [ 0.04, 0.04 ], 10)

# Shows its outer side towards +X
func car_wheel() -> ArrayMesh:
	var shapes = Shapes.new()
	shapes.color = DARK
	# From the inner side of the tire over the tread to the rim
	turn(shapes, [ [ 0.0, 0.05 ], [ 0.24, 0.02 ], [ 0.35, -0.02 ], [ 0.374, 0.0 ], [ WHEEL_RADIUS, 0.04 ], [ WHEEL_RADIUS, 0.15 ], [ 0.374, 0.19 ], [ 0.35, 0.21 ], [ 0.255, 0.2 ] ], 28, Basis(Vector3.BACK, Vector3.RIGHT, Vector3.UP))
	turn(shapes, [ [ 0.25, 0.1 ], [ 0.0, 0.1 ] ], 28, Basis(Vector3.BACK, Vector3.RIGHT, Vector3.UP))
	shapes.color = CHROME
	turn(shapes, [ [ 0.24, 0.1 ], [ 0.245, 0.185 ], [ 0.265, 0.205 ] ], 28, Basis(Vector3.BACK, Vector3.RIGHT, Vector3.UP))
	for i in range(5):
		shapes.frame = Transform3D(Basis(Vector3.RIGHT, TAU*i/5), Vector3.ZERO)
		shapes.add_loft(spoke())
	shapes.frame = Transform3D.IDENTITY
	turn(shapes, [ [ 0.065, 0.14 ], [ 0.062, 0.2 ], [ 0.0, 0.207 ] ], 14, Basis(Vector3.BACK, Vector3.RIGHT, Vector3.UP))
	return join([ [ shapes, material("wheel", 0.55, 0.1) ] ])

func spoke() -> Array:
	return [ [ 0.03, 0.045, 0.2 ], [ 0.25, 0.03, 0.19 ] ].map(func(end): return [ Vector3(end[2]-0.05, end[0], -end[1]), Vector3(end[2], end[0], -0.7*end[1]), Vector3(end[2], end[0], 0.7*end[1]), Vector3(end[2]-0.05, end[0], end[1]) ])

# Turns a line of radius and height around the axis Y of the basis. Lines go around the shape so that their left side is outside
func turn(shapes, line: Array, sides: int, basis = Basis.IDENTITY):
	for i in range(line.size()-1):
		var a = Vector2(line[i][0], line[i][1])
		var b = Vector2(line[i+1][0], line[i+1][1])
		if a.is_equal_approx(b):
			continue
		var out = (b-a).normalized()
		out = Vector2(out.y, -out.x)
		for j in range(sides):
			var corners = [ [ a, j ], [ b, j ], [ b, j+1 ], [ a, j+1 ] ].map(func(c): return basis*Vector3(c[0].x*cos(TAU*c[1]/sides), c[0].y, c[0].x*sin(TAU*c[1]/sides)))
			var normals = [ j, j, j+1, j+1 ].map(func(k): return basis*Vector3(out.x*cos(TAU*k/sides), out.y, out.x*sin(TAU*k/sides)))
			for face in [ [ 0, 1, 2 ], [ 0, 2, 3 ] ]:
				var p = face.map(func(k): return corners[k])
				if (p[1]-p[0]).cross(p[2]-p[0]).length_squared() > 0.0000000001:
					shapes.add_triangle(p[0], p[1], p[2], normals[face[0]], normals[face[1]], normals[face[2]])

func fountain() -> ArrayMesh:
	var stone = Shapes.new()
	stone.color = STONE
	turn(stone, [ [ 0.95, 0.0 ], [ 0.95, 0.12 ], [ 0.88, 0.14 ], [ 0.88, 0.36 ], [ 0.95, 0.39 ], [ 0.95, 0.46 ], [ 0.8, 0.46 ], [ 0.78, 0.16 ], [ 0.0, 0.16 ] ], 24)
	turn(stone, [ [ 0.24, 0.16 ], [ 0.2, 0.28 ], [ 0.11, 0.4 ], [ 0.1, 0.72 ], [ 0.17, 0.82 ], [ 0.44, 0.95 ], [ 0.47, 1.02 ], [ 0.41, 1.02 ], [ 0.33, 0.93 ], [ 0.0, 0.9 ] ], 24)
	turn(stone, [ [ 0.09, 0.9 ], [ 0.06, 1.0 ], [ 0.055, 1.22 ], [ 0.1, 1.28 ], [ 0.07, 1.35 ], [ 0.0, 1.37 ] ], 12)
	var water = Shapes.new()
	water.color = WATER
	turn(water, [ [ 0.79, 0.37 ], [ 0.0, 0.38 ] ], 24)
	turn(water, [ [ 0.4, 0.985 ], [ 0.0, 0.99 ] ], 24)
	# Drops rise from the top and fall over the edge of the upper bowl
	for i in range(8):
		var out = Vector3(cos(TAU*i/8), 0, sin(TAU*i/8))
		water.add_tube([ out*0.02+Vector3(0, 1.36, 0), out*0.1+Vector3(0, 1.54, 0), out*0.21+Vector3(0, 1.42, 0), out*0.29+Vector3(0, 1.0, 0) ], [ 0.016, 0.014, 0.013, 0.012 ], 5)
		water.add_tube([ out*0.46+Vector3(0, 1.02, 0), out*0.53+Vector3(0, 0.9, 0), out*0.58+Vector3(0, 0.38, 0) ], [ 0.018, 0.015, 0.02 ], 5)
	return join([ [ stone, material("stone", 0.9) ], [ water, material("water", 0.08, 0.1) ] ])

# The slot looks towards +Z
func post_box() -> ArrayMesh:
	var shapes = Shapes.new()
	shapes.color = MAILBOX
	var ring = [ Vector2(-0.3, 0.2), Vector2(0.3, 0.2), Vector2(0.3, 0.9) ]
	for i in range(1, 12):
		ring.append(Vector2(0.3*cos(PI*i/12), 0.9+0.28*sin(PI*i/12)))
	ring.append(Vector2(-0.3, 0.9))
	shapes.add_loft([ -0.22, 0.22 ].map(func(x): return ring.map(func(p): return Vector3(x, p.y, p.x))))
	for x in [ -0.18, 0.18 ]:
		for z in [ -0.25, 0.25 ]:
			shapes.add_box(Vector3(x, 0.08, z), Vector3(0.05, 0.28, 0.06))
	shapes.color = MAILBOX.lightened(0.12)
	shapes.add_box(Vector3(0, 0.86, 0.305), Vector3(0.36, 0.2, 0.02))
	shapes.color = DARK
	shapes.add_box(Vector3(0, 0.9, 0.317), Vector3(0.28, 0.035, 0.006))
	shapes.color = HEADLIGHT
	shapes.add_box(Vector3(0, 0.6, 0.302), Vector3(0.24, 0.15, 0.006))
	return join([ [ shapes, material("paint", 0.4) ] ])
