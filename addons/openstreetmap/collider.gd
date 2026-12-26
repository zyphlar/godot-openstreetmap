extends StaticBody3D

@export var ground : bool = true
@export var walls : bool = true

func _ready():
	if ground:
		# An endless plane has no seams between tiles for vehicles to fall through
		$Ground.shape = WorldBoundaryShape3D.new()

func update_data(data):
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
