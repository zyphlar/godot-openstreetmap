extends MeshInstance3D

const Passages = preload("res://addons/openstreetmap/passages.gd")
const Kinds = preload("res://addons/openstreetmap/building_kinds.gd")
# Bays are this many tile units wide, from one column or window to the next
const BAYS = { Kinds.PLAIN: 4.0, Kinds.HOUSE: 4.6, Kinds.CHURCH: 5.6, Kinds.RETAIL: 5.0, Kinds.OFFICE: 2.2, Kinds.GOVERNMENT: 5.0, Kinds.PARKING: 8.5, Kinds.HOSPITAL: 3.6, Kinds.STATION: 5.0, Kinds.TERMINAL: 3.0 }

# What the walls and ceilings of open halls look like from the inside
const PLASTER = Color(0.84, 0.82, 0.77, 1.0-7*5/255.0)

@export var building_wall_material : Material
@export var building_roof_material : Material
@export var house_roof_material : Material

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var generated_mesh = ArrayMesh.new()
	var walls = meshes.Walls.new()
	var plain_roofs = meshes.Surfaces.new()
	var tiled_roofs = meshes.Surfaces.new()
	for b in data.buildings:
		# Garages with floors to drive on come from garages.gd
		if b.get("is_open", false):
			continue
		var starts = [ walls, plain_roofs, tiled_roofs ].map(func(part): return part.vertices.size())
		# Churches and parking garages draw their own openings
		var has_bays = b.has_windows or b.kind in [ Kinds.CHURCH, Kinds.PARKING ]
		var windows = 1.0/BAYS[b.kind] if has_bays else 0.0
		# The shader gets the kind with the number of levels, and a negative kind stands above the ground
		var custom = Vector2(b.kind if has_bays else 0, b.rows)
		if b.bottom > 0.1:
			custom.x = -custom.x
		for ring in b.walls:
			if b.get("openings", [ ]).is_empty():
				walls.add(ring.points, b.wall_color, b.eave, 0.5, b.rows, windows, b.bottom)
				walls.add_custom(custom)
			else:
				for i in range(ring.points.size()):
					for wall in Passages.solid_walls(ring.points[i-1], ring.points[i], b.bottom, b.eave, b.openings):
						var rows = b.rows*(wall[3]-wall[2])/max(b.eave-b.bottom, 0.001)
						for is_inside in [ false, true ]:
							walls.add(PackedVector2Array([ wall[1], wall[0] ] if is_inside else [ wall[0], wall[1] ]), PLASTER if is_inside and b.get("is_hall", false) else b.wall_color, wall[3], 0.5, rows, windows, wall[2], null, false)
							walls.add_custom(Vector2(custom.x if wall[2] == b.bottom else -abs(custom.x), rows))
			var top = b.eave
			for t in ring.tops:
				top = max(top, t)
			if top > b.eave+0.01:
				# Gables stay without windows because slopes would cut through them
				walls.add(ring.points, b.wall_color, top, 0.5, (top-b.eave)/3.0, 0.0, b.eave, ring.tops)
				walls.add_custom(Vector2.ZERO)
		(tiled_roofs if b.has_tiles else plain_roofs).add(b.roof_vertices, b.roof_normals, b.roof_color)
		if b.bottom > 0.1:
			for piece in b.pieces:
				plain_roofs.add_flat(piece, b.bottom, b.wall_color, Vector3.DOWN)
		elif b.get("is_hall", false):
			var ceiling = Passages.ceiling_faces(b, data.road_network.scale)
			var down = PackedVector3Array()
			down.resize(ceiling.size())
			down.fill(Vector3.DOWN)
			plain_roofs.add(ceiling, down, PLASTER)
		if b.bottom <= 0.1 and b.get("foundation", 0.0) > 0.0:
			for ring in b.walls:
				if b.get("openings", [ ]).is_empty():
					walls.add(ring.points, b.wall_color, 0.0, 0.5, b.foundation/4.0, 0.0, -b.foundation)
					walls.add_custom(Vector2.ZERO)
					continue
				for i in range(ring.points.size()):
					for wall in Passages.solid_walls(ring.points[i-1], ring.points[i], -b.foundation, 0.0, b.openings):
						walls.add(PackedVector2Array([ wall[0], wall[1] ]), b.wall_color, wall[3], 0.5, (wall[3]-wall[2])/4.0, 0.0, wall[2])
						walls.add_custom(Vector2.ZERO)
		if b.get("base", 0.0) != 0.0:
			for i in range(3):
				var part = [ walls, plain_roofs, tiled_roofs ][i]
				for j in range(starts[i], part.vertices.size()):
					part.vertices[j].y += b.base
	walls.add_to_mesh(generated_mesh, building_wall_material)
	plain_roofs.add_to_mesh(generated_mesh, building_roof_material)
	tiled_roofs.add_to_mesh(generated_mesh, house_roof_material)
	return generated_mesh
