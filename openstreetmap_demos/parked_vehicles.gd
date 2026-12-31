extends Node

# Puts a vehicle on every place that the tiles around the player have for one, and removes those that stay behind

const Driver = preload("res://openstreetmap_demos/driver.gd")
const BikeRacks = preload("res://addons/openstreetmap/bike_racks.gd")
const Car = preload("res://openstreetmap_demos/car/car_base.tscn")
const KINDS = {
	"helicopter": preload("res://openstreetmap_demos/aircraft/helicopter.gd"), "biplane": preload("res://openstreetmap_demos/aircraft/biplane.gd"), "jet": preload("res://openstreetmap_demos/aircraft/jet.gd"),
	"bicycle": preload("res://openstreetmap_demos/bicycle/bicycle.gd"), "train": preload("res://openstreetmap_demos/train/train.gd"),
}
const PAINTS = [ Color(0.75, 0.75, 0.74), Color(0.05, 0.05, 0.06), Color(0.35, 0.37, 0.4), Color(0.45, 0.04, 0.04), Color(0.05, 0.12, 0.32), Color(0.08, 0.2, 0.13), Color(0.6, 0.3, 0.06) ]
# Small vehicles farther away than this aren't drawn, in units. Raise these on fast computers
const VIEW_DISTANCES = { "car": 260.0, "bicycle": 130.0 }
# One of this many bike racks has a bicycle, which others do in every game
const RACK_SHARE = 3
# Bicycles only exist this close to the player, in units
const BICYCLE_REACH = 170.0
# Seconds between two checks
const INTERVAL = 0.5

# Vehicles by the id of their place. Players may take one away, and its place stays empty until they leave it behind
var vehicles = { }
# Vehicles that stay frozen until the player comes closer and the ground below them is solid
var distant = { }
var waited = 0.0
var game = randi()

@onready var map = get_node("../Map")
@onready var driver = get_node("../Driver")

func _physics_process(delta):
	waited += delta
	if waited < INTERVAL or map.is_loading:
		return
	waited = 0.0
	for id in vehicles.keys():
		var node = vehicles[id]
		if node != driver.body and !(is_close(node.position) if id.begins_with("bicycle/") else is_near(node.position)):
			node.queue_free()
			vehicles.erase(id)
			distant.erase(id)
	for id in distant.keys():
		var node = distant[id]
		if map.is_solid_at(Vector2(node.position.x, node.position.z)):
			put_down(node)
			Driver.wake(node)
			distant.erase(id)
	for tile in map.tiles:
		if !tile.visible or !tile.data.has("road_network"):
			continue
		for place in tile.data.road_network.vehicles:
			var position = tile.position+Vector3(place.position.x, 0, place.position.y)
			if !vehicles.has(place.id) and is_near(position):
				add_vehicle(place, position)
		add_bicycles(tile)

func add_bicycles(tile):
	var center = Vector2(map.center.x-tile.position.x, map.center.y-tile.position.z)
	if center.distance_to(center.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE)) > BICYCLE_REACH:
		return
	for rack in tile.data.road_network.racks:
		var number = hash([ game, rack.id ])
		var id = "bicycle/"+rack.id
		if number%RACK_SHARE != 0 or vehicles.has(id) or rack.kind == "locker" or rack.position.distance_to(center) > BICYCLE_REACH:
			continue
		var place = BikeRacks.bicycle_place(rack, number/RACK_SHARE, tile.data.road_network.scale)
		add_vehicle(place.merged({ kind = "bicycle", id = id }), tile.position+Vector3(place.position.x, 0, place.position.y))

# Bicycles that a player leaves behind go away a little later than new ones appear
func is_close(position: Vector3) -> bool:
	return Vector2(position.x, position.z).distance_to(map.center) < 1.2*BICYCLE_REACH

# Everything farther away may lose the ground below it
func is_near(position: Vector3) -> bool:
	var tile = (map.reference_position+Vector2(position.x, position.z)/osm.TILE_SIZE).floor()
	return map.is_in_view(int(tile.x), int(tile.y))

func add_vehicle(place: Dictionary, position: Vector3):
	if map.height_at(Vector2(position.x, position.z)) == null:
		return
	var node = make_car(place.id) if place.kind == "car" else KINDS[place.kind].new()
	node.map = map
	node.position = position
	node.rotation.y = atan2(place.direction.x, place.direction.y)
	if place.kind == "train":
		# Rails hold it, and it needs no solid ground
		if !node.stand_on_track(place):
			node.free()
			return
	else:
		put_down(node)
		distant[place.id] = node
	for part in node.find_children("*", "GeometryInstance3D", true, false) if VIEW_DISTANCES.has(place.kind) else [ ]:
		part.visibility_range_end = VIEW_DISTANCES[place.kind]
	Driver.rest(node)
	get_parent().add_child(node)
	vehicles[place.id] = node

func make_car(id: String):
	var car = Car.instantiate()
	car.is_driven = false
	# The scene shows the view of the player's car, and others must not take over
	car.get_node("cambase/Camera").current = false
	for group in [ "vehicles", "traffic_obstacles" ]:
		car.add_to_group(group)
	for part in car.find_children("*", "MeshInstance3D", true, false):
		for i in range(part.mesh.get_surface_count()):
			var material = part.mesh.surface_get_material(i)
			if material != null and material.resource_name == "car_paint":
				material = material.duplicate()
				material.albedo_color = PAINTS[hash(id)%PAINTS.size()]
				part.set_surface_override_material(i, material)
	return car

# Pads can be on a roof, which only counts once it's solid
func put_down(node):
	var height = map.height_at(Vector2(node.position.x, node.position.z))
	if height == null:
		return
	var ray = PhysicsRayQueryParameters3D.create(Vector3(node.position.x, height+400.0, node.position.z), Vector3(node.position.x, height-1.0, node.position.z), node.collision_mask, [ node.get_rid() ])
	var hit = map.get_world_3d().direct_space_state.intersect_ray(ray)
	node.position.y = (hit.position.y if !hit.is_empty() else height)+(0.4 if node is VehicleBody3D else 0.15)
