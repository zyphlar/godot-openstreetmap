extends RefCounted

# Collects simple shapes into one mesh, for objects that have no model files. People and vehicles look towards -Z and stand on zero

# Every new shape uses these
var frame = Transform3D.IDENTITY
var color = Color.WHITE
var uv = Vector2.ZERO
var uv2 = Vector2.ZERO

var vertices = PackedVector3Array()
var normals = PackedVector3Array()
var colors = PackedColorArray()
var uvs = PackedVector2Array()
var uv2s = PackedVector2Array()

func add_triangle(a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3):
	var is_flipped = (b-a).cross(c-a).dot(na+nb+nc) > 0
	for corner in [ [ a, na ], [ c, nc ], [ b, nb ] ] if is_flipped else [ [ a, na ], [ b, nb ], [ c, nc ] ]:
		vertices.append(frame*corner[0])
		normals.append((frame.basis*corner[1]).normalized())
		colors.append(color)
		uvs.append(uv)
		uv2s.append(uv2)

# The points have to form a flat convex polygon, and inside is any point behind it
func add_face(points: Array, inside: Vector3):
	var normal = (points[1]-points[0]).cross(points[2]-points[0]).normalized()
	if normal.dot(points[0]-inside) < 0:
		normal = -normal
	for i in range(1, points.size()-1):
		add_triangle(points[0], points[i], points[i+1], normal, normal, normal)

func add_box(center: Vector3, size: Vector3):
	add_loft([ box_ring(center, size, -0.5), box_ring(center, size, 0.5) ])

static func box_ring(center: Vector3, size: Vector3, side: float) -> Array:
	return [ Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5) ].map(func(p): return center+size*Vector3(p.x, p.y, side))

# Connects rings with the same number of points by flat faces and closes both ends
func add_loft(rings: Array):
	var count = rings[0].size()
	for i in range(rings.size()-1):
		var inside = (rings[i]+rings[i+1]).reduce(func(sum, p): return sum+p, Vector3.ZERO)/(2*count)
		for j in range(count):
			var k = (j+1)%count
			for face in [ [ rings[i][j], rings[i][k], rings[i+1][k] ], [ rings[i][j], rings[i+1][k], rings[i+1][j] ] ]:
				if (face[1]-face[0]).cross(face[2]-face[0]).length_squared() > 0.0000001:
					add_face(face, inside)
	for end in [ [ rings[0], rings[1] ], [ rings[-1], rings[-2] ] ]:
		add_face(end[0], end[1].reduce(func(sum, p): return sum+p, Vector3.ZERO)/count)

# Draws a smooth tube with rounded ends, and each radius is a number or a Vector2 with half of the width and of the depth
func add_tube(points: Array, radii: Array, sides = 8):
	var rings = [ ]
	var ring_normals = [ ]
	for i in range(points.size()):
		var along = (points[min(i+1, points.size()-1)]-points[max(i-1, 0)]).normalized()
		var right = Vector3.RIGHT if abs(along.x) < 0.9 else Vector3.BACK
		var front = right.cross(along).normalized()
		right = along.cross(front)
		var radius = radii[i] if radii[i] is Vector2 else Vector2(radii[i], radii[i])
		var ring = [ ]
		var ring_normal = [ ]
		for j in range(sides):
			var direction = Vector2.from_angle(TAU*j/sides)
			ring.append(points[i]+right*direction.x*radius.x+front*direction.y*radius.y)
			ring_normal.append((right*direction.x/max(radius.x, 0.001)+front*direction.y/max(radius.y, 0.001)).normalized())
		rings.append(ring)
		ring_normals.append(ring_normal)
	for i in range(points.size()-1):
		for j in range(sides):
			var k = (j+1)%sides
			add_triangle(rings[i][j], rings[i][k], rings[i+1][k], ring_normals[i][j], ring_normals[i][k], ring_normals[i+1][k])
			add_triangle(rings[i][j], rings[i+1][k], rings[i+1][j], ring_normals[i][j], ring_normals[i+1][k], ring_normals[i+1][j])
	for end in [ [ 0, 1 ], [ -1, -2 ] ]:
		var outward = (points[end[0]]-points[end[1]]).normalized()
		var radius = radii[end[0]] if radii[end[0]] is Vector2 else Vector2(radii[end[0]], radii[end[0]])
		var tip = points[end[0]]+outward*0.35*min(radius.x, radius.y)
		for j in range(sides):
			var k = (j+1)%sides
			add_triangle(rings[end[0]][j], rings[end[0]][k], tip, ring_normals[end[0]][j], ring_normals[end[0]][k], outward)

func add_ball(center: Vector3, radius: Vector3, sides = 10):
	var points = [ ]
	var rows = maxi(4, sides/2)
	for i in range(rows+1):
		points.append(range(sides).map(func(j): return Vector3(sin(PI*i/rows)*cos(TAU*j/sides), cos(PI*i/rows), sin(PI*i/rows)*sin(TAU*j/sides))))
	for i in range(rows):
		for j in range(sides):
			var k = (j+1)%sides
			var corners = [ points[i][j], points[i][k], points[i+1][k], points[i+1][j] ]
			for face in [ [ 0, 1, 2 ], [ 0, 2, 3 ] ]:
				var p = face.map(func(index): return corners[index])
				if (p[1]-p[0]).cross(p[2]-p[0]).length_squared() > 0.0000001:
					add_triangle(center+p[0]*radius, center+p[1]*radius, center+p[2]*radius, p[0]/radius, p[1]/radius, p[2]/radius)

# Draws a standing person of 1.8 meters. Joints can move hands, elbows, knees and feet, and paint gets the name of every part before it is drawn
func add_person(joints = { }, paint = Callable(), sides = 8):
	var at = {
		hip = Vector3(0.1, 0.92, 0), left_knee = Vector3(-0.11, 0.5, -0.03), right_knee = Vector3(0.11, 0.5, -0.03), left_foot = Vector3(-0.12, 0.08, 0.02), right_foot = Vector3(0.12, 0.08, 0.02),
		waist = Vector3(0, 1.08, 0), chest = Vector3(0, 1.36, 0), head = Vector3(0, 1.67, -0.01),
		left_elbow = Vector3(-0.27, 1.16, 0.04), right_elbow = Vector3(0.27, 1.16, 0.04), left_hand = Vector3(-0.27, 0.92, -0.07), right_hand = Vector3(0.27, 0.92, -0.07),
	}
	at.merge(joints, true)
	for side in [ "left", "right" ]:
		var x = -1.0 if side == "left" else 1.0
		var hip = Vector3(x*at.hip.x, at.hip.y, at.hip.z)
		if paint.is_valid():
			paint.call(side+"_leg")
		add_tube([ hip, at[side+"_knee"], at[side+"_foot"] ], [ 0.092, 0.066, 0.05 ], sides)
		if paint.is_valid():
			paint.call(side+"_shoe")
		var foot = at[side+"_foot"]
		add_tube([ foot+Vector3(0, -0.03, 0.05), foot+Vector3(0, -0.04, -0.17) ], [ Vector2(0.045, 0.045), Vector2(0.045, 0.035) ], sides)
	if paint.is_valid():
		paint.call("body")
	var neck = at.chest+Vector3(0, 0.15, 0)
	add_tube([ Vector3(0, at.hip.y-0.06, at.hip.z), at.waist, at.chest, neck-Vector3(0, 0.03, 0), neck+Vector3(0, 0.02, 0) ], [ Vector2(0.165, 0.11), Vector2(0.15, 0.1), Vector2(0.19, 0.125), Vector2(0.15, 0.09), Vector2(0.06, 0.06) ], sides)
	for side in [ "left", "right" ]:
		var x = -1.0 if side == "left" else 1.0
		if paint.is_valid():
			paint.call(side+"_arm")
		add_tube([ at.chest+Vector3(0.19*x, 0.08, 0), at[side+"_elbow"], at[side+"_hand"] ], [ 0.062, 0.047, 0.036 ], sides)
		if paint.is_valid():
			paint.call(side+"_hand")
		add_ball(at[side+"_hand"], Vector3(0.042, 0.055, 0.045), 6)
	if paint.is_valid():
		paint.call("head")
	add_tube([ neck, at.head-Vector3(0, 0.06, 0) ], [ 0.055, 0.052 ], sides)
	add_ball(at.head, Vector3(0.082, 0.118, 0.1), sides)

# Pass a mesh to add these shapes to it as another surface
func commit(material: Material, mesh: ArrayMesh = null) -> ArrayMesh:
	if vertices.is_empty():
		return mesh
	var arrays = [ ]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	if mesh == null:
		mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count()-1, material)
	return mesh
