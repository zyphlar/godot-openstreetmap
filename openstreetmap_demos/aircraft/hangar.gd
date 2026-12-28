extends Node

# Puts a helicopter or biplane on every place that the tiles around the player have for one, and removes those that stay behind

const KINDS = { "helicopter": preload("res://openstreetmap_demos/aircraft/helicopter.gd"), "biplane": preload("res://openstreetmap_demos/aircraft/biplane.gd") }
# Seconds between two checks
const INTERVAL = 0.5

# Aircraft by the id of their place. Players may fly one away, and its place stays empty until they leave it behind
var aircraft = { }
# Aircraft that stay frozen until the player comes closer and the ground below them is solid
var distant = { }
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
			distant.erase(id)
	for id in distant.keys():
		var node = distant[id]
		if map.is_solid_at(Vector2(node.position.x, node.position.z)):
			put_down(node)
			node.freeze = false
			distant.erase(id)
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
	if map.height_at(Vector2(position.x, position.z)) == null:
		return
	var node = KINDS[place.kind].new()
	node.map = map
	node.position = position
	node.freeze = true
	put_down(node)
	node.rotation.y = atan2(place.direction.x, place.direction.y)
	get_parent().add_child(node)
	aircraft[place.id] = node
	distant[place.id] = node

# Pads can be on a roof, which only counts once it's solid
func put_down(node):
	var height = map.height_at(Vector2(node.position.x, node.position.z))
	if height == null:
		return
	var ray = PhysicsRayQueryParameters3D.create(Vector3(node.position.x, height+400.0, node.position.z), Vector3(node.position.x, height-1.0, node.position.z), 3, [ node.get_rid() ])
	var hit = map.get_world_3d().direct_space_state.intersect_ray(ray)
	node.position.y = (hit.position.y if !hit.is_empty() else height)+0.15
