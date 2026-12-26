extends MeshInstance3D

@export var building_wall_material : Material
@export var building_roof_material : Material
@export var house_roof_material : Material

func update_data(data):
	var generated_mesh = ArrayMesh.new()
	var walls = meshes.Walls.new()
	var plain_roofs = meshes.Surfaces.new()
	var tiled_roofs = meshes.Surfaces.new()
	for b in data.buildings:
		var windows = 0.25 if b.has_windows else 0.0
		for ring in b.walls:
			walls.add(ring.points, b.wall_color, b.eave, 0.5, b.rows, windows, b.bottom)
			var top = b.eave
			for t in ring.tops:
				top = max(top, t)
			if top > b.eave+0.01:
				# Gables stay without windows because slopes would cut through them
				walls.add(ring.points, b.wall_color, top, 0.5, (top-b.eave)/3.0, 0.0, b.eave, ring.tops)
		(tiled_roofs if b.has_tiles else plain_roofs).add(b.roof_vertices, b.roof_normals, b.roof_color)
		if b.bottom > 0.1:
			for piece in b.pieces:
				plain_roofs.add_flat(piece, b.bottom, b.wall_color, Vector3.DOWN)
	walls.add_to_mesh(generated_mesh, building_wall_material)
	plain_roofs.add_to_mesh(generated_mesh, building_roof_material)
	tiled_roofs.add_to_mesh(generated_mesh, house_roof_material)
	call_deferred("on_updated", generated_mesh)

func on_updated(generated_mesh):
	mesh = generated_mesh
