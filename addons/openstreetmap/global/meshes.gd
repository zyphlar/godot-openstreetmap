@tool
extends Node

class BaseMesh:
	var primitive
	var vertices
	var colors
	var normals
	var tangents
	var uvs
	var uv2s
	# Two numbers for every vertex that shaders read from CUSTOM0.xy
	var customs = PackedFloat32Array()

	func add_to_mesh(mesh, material):
		if vertices.size() > 0:
			var surface_array = []
			surface_array.resize(Mesh.ARRAY_MAX)
			surface_array[Mesh.ARRAY_VERTEX] = vertices
			surface_array[Mesh.ARRAY_NORMAL] = normals
			surface_array[Mesh.ARRAY_TANGENT] = tangents
			surface_array[Mesh.ARRAY_COLOR] = colors
			surface_array[Mesh.ARRAY_TEX_UV] = uvs
			surface_array[Mesh.ARRAY_TEX_UV2] = uv2s
			var flags = 0
			if !customs.is_empty():
				surface_array[Mesh.ARRAY_CUSTOM0] = customs
				flags = Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			mesh.add_surface_from_arrays(primitive, surface_array, [ ], { }, flags)
			mesh.surface_set_material(mesh.get_surface_count()-1, material)

class Polygons:
	extends BaseMesh

	func _init(has_colors = false):
		primitive = ArrayMesh.PRIMITIVE_TRIANGLES
		vertices = PackedVector3Array()
		colors = PackedColorArray() if has_colors else null
		normals = PackedVector3Array()
		uvs = PackedVector2Array()

	func add(polygon, height, color = Color(1, 1, 1)):
		var indexes = Geometry2D.triangulate_polygon(polygon)
		for i in range(indexes.size()):
			var a = polygon[indexes[i]]
			vertices.append(Vector3(a.x, height, a.y))
			normals.append(Vector3(0.0, 1.0, 0.0))
			uvs.append(Vector2(a.x, a.y))
			if colors != null: colors.append(color)

class Walls:
	extends BaseMesh

	func _init(has_colors = true, has_uv2s = true):
		primitive = ArrayMesh.PRIMITIVE_TRIANGLE_STRIP
		vertices = PackedVector3Array()
		colors = PackedColorArray() if has_colors else null
		normals = PackedVector3Array()
		tangents = PackedFloat32Array()
		uvs = PackedVector2Array()
		if has_uv2s:
			uv2s = PackedVector2Array()
		else:
			uv2s = null

	# Call this after every wall when any of them needs custom numbers
	func add_custom(value: Vector2):
		while customs.size() < 2*vertices.size():
			customs.append(value.x)
			customs.append(value.y)

	func add_uv2(x, y):
		uv2s.append(Vector2(x, y))

	func add(polygon, color, height, texture_width, texture_height, texture2_width, bottom = 0.0, tops = null, is_ring = true):
		# Pass tops for walls that end at a different height in every corner, and false for a line that is only solid from one side
		if tops == null:
			tops = PackedFloat32Array()
			tops.resize(polygon.size())
			tops.fill(height)
		var levels_per_unit = texture_height/max(height-bottom, 0.001)
		polygon = polygon.duplicate()
		tops = tops.duplicate()
		if is_ring:
			polygon.append(polygon[0])
			tops.append(tops[0])
		var p0 = polygon[0]
		var t0 = PackedFloat32Array([0, 0, 0, 0])
		vertices.append(Vector3(p0.x, tops[0], p0.y))
		if colors != null: colors.append(color)
		normals.append(Vector3(0, 0, 0))
		tangents.append_array(t0)
		if uv2s != null:
			uvs.append(Vector2(0, 0))
			add_uv2(0, 0)
		else:
			uvs.append(Vector2(0, 0))
		var u = 0
		for i in range(polygon.size()-1):
			var p1 = polygon[i]
			var p2 = polygon[i+1]
			var n = Vector3(p2.x-p1.x, 0, p2.y-p1.y).cross(Vector3(0, 1, 0)).normalized()
			var t = Vector3(p2.x-p1.x, 0, p2.y-p1.y).normalized()
			t = PackedFloat32Array([t.x, t.y, t.z, 1])
			var u2 = floor((p2-p1).length() * texture2_width)
			var u2_gap = (p2-p1).length()*texture2_width/u2 if u2 != 0 else 1.0
			var v1 = (height-tops[i])*levels_per_unit
			var v2 = (height-tops[i+1])*levels_per_unit
			vertices.append(Vector3(p1.x, tops[i], p1.y))
			normals.append(n)
			tangents.append_array(t)
			if uv2s != null:
				uvs.append(Vector2(0, u2_gap))
				add_uv2(u, v1)
			else:
				uvs.append(Vector2(u, v1))
			vertices.append(Vector3(p1.x, bottom, p1.y))
			normals.append(n)
			tangents.append_array(t)
			if uv2s != null:
				uvs.append(Vector2(0, u2_gap))
				add_uv2(u, texture_height)
			else:
				uvs.append(Vector2(u, texture_height))
			u += (p2-p1).length() * texture_width
			vertices.append(Vector3(p2.x, tops[i+1], p2.y))
			normals.append(n)
			tangents.append_array(t)
			if uv2s != null:
				uvs.append(Vector2(u2, u2_gap))
				add_uv2(u, v2)
			else:
				uvs.append(Vector2(u, v2))
			vertices.append(Vector3(p2.x, bottom, p2.y))
			normals.append(n)
			tangents.append_array(t)
			if uv2s != null:
				uvs.append(Vector2(u2, u2_gap))
				add_uv2(u, texture_height)
			else:
				uvs.append(Vector2(u, texture_height))
			u = u-floor(u)
			if colors != null:
				colors.append(color)
				colors.append(color)
				colors.append(color)
				colors.append(color)
		vertices.append(Vector3(polygon[-1].x, bottom, polygon[-1].y))
		if colors != null: colors.append(color)
		normals.append(Vector3(0, 0, 0))
		tangents.append_array(t0)
		if uv2s != null:
			uvs.append(Vector2(0, 0))
			add_uv2(0, 0)
		else:
			uvs.append(Vector2(0, 0))
		return true

class Surfaces:
	extends BaseMesh

	func _init():
		primitive = ArrayMesh.PRIMITIVE_TRIANGLES
		vertices = PackedVector3Array()
		colors = PackedColorArray()
		normals = PackedVector3Array()
		tangents = PackedFloat32Array()
		uvs = PackedVector2Array()

	# Textures run along the eaves and up the slope
	func add(new_vertices: PackedVector3Array, new_normals: PackedVector3Array, color: Color):
		vertices.append_array(new_vertices)
		normals.append_array(new_normals)
		for i in range(new_vertices.size()):
			var n = new_normals[i]
			var along = Vector3(n.z, 0, -n.x).normalized() if abs(n.y) < 0.999 else Vector3.RIGHT
			var up = along.cross(n)
			tangents.append_array([ along.x, along.y, along.z, 1.0 ])
			uvs.append(Vector2(new_vertices[i].dot(along), new_vertices[i].dot(up)))
			colors.append(color)

	func add_flat(polygon: PackedVector2Array, height: float, color: Color, up = Vector3.UP):
		var corners = PackedVector3Array()
		var up_normals = PackedVector3Array()
		for i in Geometry2D.triangulate_polygon(polygon):
			corners.append(Vector3(polygon[i].x, height, polygon[i].y))
			up_normals.append(up)
		add(corners, up_normals, color)

class ConvexRoofs:
	extends BaseMesh

	func _init(has_colors = false):
		primitive = ArrayMesh.PRIMITIVE_TRIANGLES
		vertices = PackedVector3Array()
		colors = PackedColorArray() if has_colors else null
		normals = PackedVector3Array()
		tangents = PackedFloat32Array()
		uvs = PackedVector2Array()
		uv2s = null

	func add(polygon, height, roof_angle, color = Color(1, 1, 1)):
		roof_angle *= PI/180
		var s = polygon.size()
		var center = Vector2(0, 0)
		for p in polygon:
			center += p
		center /= s
		var min_dist = 100000
		for i in range(s):
			var p1 = polygon[i]
			var p2 = polygon[(i+1)%s]
			var dist = (Geometry2D.get_closest_point_to_segment(center, p1, p2)-center).length() # CAREFUL: 2d or 3d
			if dist < min_dist:
				min_dist = dist
		var center_3 = Vector3(center.x, height + min_dist * tan(roof_angle), center.y)
		for i in range(s):
			var p1 = polygon[i]
			var p1_3 = Vector3(p1.x, height, p1.y)
			var p2 = polygon[(i+1)%s]
			var p2_3 = Vector3(p2.x, height, p2.y)
			var texture_stretch = sqrt(tan(roof_angle)*tan(roof_angle)+1)
			var u_axis = (p2 - p1).normalized()
			var v_axis = u_axis.rotated(0.5*PI)*texture_stretch
			var normal = (p2_3 - p1_3).cross(center_3-p1_3).normalized()
			var tangent = (p2_3 - p1_3).normalized()
			tangent = PackedFloat32Array([tangent.x, tangent.y, tangent.z, 1])
			vertices.append(p1_3)
			normals.append(normal)
			tangents.append_array(tangent)
			uvs.append(Vector2(0, 0))
			vertices.append(center_3)
			normals.append(normal)
			tangents.append_array(tangent)
			uvs.append(Vector2((center-p1).dot(u_axis), (center-p1).dot(v_axis)))
			vertices.append(p2_3)
			normals.append(normal)
			tangents.append_array(tangent)
			uvs.append(Vector2((p2 - p1).length(), 0))
			if colors != null:
				colors.append(color)
				colors.append(color)
				colors.append(color)
		return true

class Roofs:
	extends BaseMesh

	func _init(has_colors = false):
		primitive = ArrayMesh.PRIMITIVE_TRIANGLES
		vertices = PackedVector3Array()
		colors = PackedColorArray() if has_colors else null
		normals = PackedVector3Array()
		tangents = PackedFloat32Array([])
		uvs = PackedVector2Array()
		uv2s = null

	func add(polygon, height, roof_angle, color = Color(1, 1, 1)):
		roof_angle *= PI/180
		var texture_stretch = 1/cos(roof_angle)
		var geometry = load("res://addons/openstreetmap/global/geometry.gd")
		var roofs = geometry.create_straight_skeleton(polygon)
		var roof_indexes = []
		for r in roofs:
			var indexes = Geometry2D.triangulate_polygon(r)
			if indexes.size() == 0:
				return false
			roof_indexes.append(indexes)
		for r in range(roofs.size()):
			var roof = roofs[r]
			var indexes = roof_indexes[r]
			var center = roof[0]
			var u_axis = (roof[1] - roof[0]).normalized()
			var v_axis = u_axis.rotated(0.5*PI)
			var tangent = (Vector3(u_axis.x, 0, u_axis.y)).normalized()
			var normal = Vector3(0, 1, 0).rotated(tangent, roof_angle)
			tangent = PackedFloat32Array([tangent.x, tangent.y, tangent.z, 1])
			for i in range(indexes.size()):
				var a = roof[indexes[i]]
				var u = (a - center).dot(u_axis)
				var v = (a - center).dot(v_axis)
				vertices.append(Vector3(a.x, height-tan(roof_angle)*v, a.y))
				normals.append(normal)
				tangents.append_array(tangent)
				uvs.append(Vector2(u, v*texture_stretch))
				if colors != null: colors.append(color)
		return true

