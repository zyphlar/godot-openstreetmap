extends MeshInstance3D

@export var building_height : float = 1.0
@export var building_wall_material : Material
@export var building_roof_material : Material

func update_data(data):
	var generated_mesh = ArrayMesh.new()
	var flat_roofs = meshes.Polygons.new(true)
	var building_walls = meshes.Walls.new(true, false)
	#
	# Create buildings
	#
	for b in data.buildings:
		var _height = b.height
		var polygon = b.points
		# Roofs borrow the wall color here because walls are barely visible from above
		var roof_color = b.roof_color if b.roof_color.a > 0 else b.wall_color
		flat_roofs.add(polygon, building_height, roof_color)
		building_walls.add(polygon, b.wall_color, building_height, 0.5, 0, 0.25)
	building_walls.add_to_mesh(generated_mesh, building_wall_material)
	flat_roofs.add_to_mesh(generated_mesh, building_roof_material)
	call_deferred("on_updated", generated_mesh)

func on_updated(generated_mesh):
	mesh = generated_mesh

