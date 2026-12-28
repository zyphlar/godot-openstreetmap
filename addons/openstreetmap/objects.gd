extends Node3D

@export_enum("Trees", "Traffic lights", "Postboxes", "Fountains") var object_type: int = 0
@export var scenes : Array = []

var objects = []

const OBJECT_NAMES = [ "trees", "traffic_lights", "postboxes", "fountains" ]

func _ready():
	for i in range(scenes.size()):
		objects.append([])

# Pooled objects outside the tree must be freed by hand
func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		for pool in objects:
			for object in pool:
				if is_instance_valid(object) and object.get_parent() == null:
					object.free()

func clear():
	for c in get_children():
		remove_child(c)

func update_data(data):
	var choice = scenes.size()
	clear()
	var object_count = PackedInt32Array()
	for i in range(choice):
		object_count.append(0)
	for p in data[OBJECT_NAMES[object_type]]:
		var object_index = int(p.x+p.y) % choice
		if object_count[object_index] == objects[object_index].size():
			objects[object_index].append(scenes[object_index].instantiate()) #TODO
		var object = objects[object_index][object_count[object_index]]
		object_count[object_index] += 1
		# Set the whole transform because pooled objects keep the one from their previous tile
		object.transform = Transform3D(Basis(Vector3.UP, (p.x+p.y)*6.28), Vector3(p.x, data.terrain.ground_at(p), p.y))
		add_child(object)
