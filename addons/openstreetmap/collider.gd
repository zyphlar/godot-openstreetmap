extends StaticBody3D

@export var ground : bool = true
@export var walls : bool = true
@export var bridges : bool = true

const Bridges = preload("res://addons/openstreetmap/bridges.gd")

func _ready():
	if ground:
		# An endless plane has no seams between tiles for vehicles to fall through
		$Ground.shape = WorldBoundaryShape3D.new()

# Keeps the ground, because it's the same everywhere
func clear():
	$Walls.shape = null
	if has_node("Bridges"):
		$Bridges.shape = null

func update_data(data):
	if bridges:
		if !has_node("Bridges"):
			var node = CollisionShape3D.new()
			node.name = "Bridges"
			add_child(node)
		var deck_faces = Bridges.collision_faces(data.road_network)
		$Bridges.shape = null
		if !deck_faces.is_empty():
			$Bridges.shape = ConcavePolygonShape3D.new()
			$Bridges.shape.set_faces(deck_faces)
	if walls:
		var faces = PackedVector3Array()
		for b in data.buildings:
			# Vehicles and people pass below raised parts and over bare footprints
			if b.bottom > 3.0 or b.eave < 0.5:
				continue
			for polygon in [ b.points ]+b.holes:
				var point_count = polygon.size()
				for j in range(point_count):
					var p1 = polygon[point_count-1 if j == 0 else j-1]
					var p2 = polygon[j]
					faces.append(Vector3(p1.x, 0, p1.y))
					faces.append(Vector3(p1.x, 10, p1.y))
					faces.append(Vector3(p2.x, 0, p2.y))
					faces.append(Vector3(p1.x, 10, p1.y))
					faces.append(Vector3(p2.x, 10, p2.y))
					faces.append(Vector3(p2.x, 0, p2.y))
		var shape = ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		$Walls.shape = shape
