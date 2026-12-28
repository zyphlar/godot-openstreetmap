extends Node

# Puts a helicopter or biplane on every place that the tiles around the player have for one, and removes those that stay behind

const KINDS = { "helicopter": preload("res://openstreetmap_demos/aircraft/helicopter.gd"), "biplane": preload("res://openstreetmap_demos/aircraft/biplane.gd") }
# Seconds between two checks
const INTERVAL = 0.5

# Aircraft by the id of their place. Players may fly one away, and its place stays empty until they leave it behind
var aircraft = { }
var waited = 0.0

@onready var map = get_node("../Map")
@onready var driver = get_node("../Driver")

func _physics_process(delta):
	waited += delta
	if waited < INTERVAL or map.is_loading:
		return
	waited = 0.0
	for id in aircraft.keys():
		var node = aircraft[id]
		if node != driver.body and !is_near(node.position):
			node.queue_free()
			aircraft.erase(id)
	for tile in map.tiles:
		if !tile.visible or !tile.data.has("road_network"):
			continue
		for place in tile.data.road_network.aircraft:
			var position = tile.position+Vector3(place.position.x, 0, place.position.y)
			if !aircraft.has(place.id) and is_near(position):
				add_aircraft(place, position)

# Everything farther away may lose the ground below it
func is_near(position: Vector3) -> bool:
	var tile = (map.reference_position+Vector2(position.x, position.z)/osm.TILE_SIZE).floor()
	return map.is_in_view(int(tile.x), int(tile.y))

func add_aircraft(place: Dictionary, position: Vector3):
	var height = map.height_at(Vector2(position.x, position.z))
	if height == null:
		return
	# Pads can be on a roof
	var ray = PhysicsRayQueryParameters3D.create(Vector3(position.x, height+400.0, position.z), Vector3(position.x, height-1.0, position.z), 3)
	var hit = map.get_world_3d().direct_space_state.intersect_ray(ray)
	var node = KINDS[place.kind].new()
	node.map = map
	node.position = Vector3(position.x, (hit.position.y if !hit.is_empty() else height)+0.15, position.z)
	node.rotation.y = atan2(place.direction.x, place.direction.y)
	get_parent().add_child(node)
	aircraft[place.id] = node
