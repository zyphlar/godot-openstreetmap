extends MeshInstance3D

@export var building_height : float = 1.0
@export var height_scale : float = 0.05
@export var building_wall_material : Material
@export var building_roof_material : Material

func update_data(data):
	var generated_mesh = ArrayMesh.new()
	var roofs = meshes.Surfaces.new()
	var building_walls = meshes.Walls.new(true, false)
	#
	# Create buildings
	#
	for b in data.buildings:
		# Roofs borrow the wall color here because walls are barely visible from above
		var roof_color = b.roof_color if b.roof_color.a > 0 else b.wall_color
		# Higher parts have to cover lower ones, and a map doesn't need more than that
		var height = building_height+height_scale*b.eave
		for piece in b.pieces:
			roofs.add_flat(piece, height, roof_color)
		for ring in [ b.points ]+b.holes:
			building_walls.add(ring, b.wall_color, height, 0.5, 0, 0.25)
	building_walls.add_to_mesh(generated_mesh, building_wall_material)
	roofs.add_to_mesh(generated_mesh, building_roof_material)
	call_deferred("on_updated", generated_mesh)

func on_updated(generated_mesh):
	mesh = generated_mesh

