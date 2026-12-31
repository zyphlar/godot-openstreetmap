extends AnimatableBody3D

# A train on a siding. Up and down set the speed, left and right choose the way at the next switch, and space blows the horn

const Models = preload("res://addons/openstreetmap/train_models.gd")
const Route = preload("res://addons/openstreetmap/train_route.gd")
const Trains = preload("res://addons/openstreetmap/trains.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")
const Sounds = preload("res://addons/openstreetmap/train_sounds.gd")
const Paint = preload("res://addons/openstreetmap/materials/traffic.tres")

# These are in meters and seconds
const MAX_SPEED = 27.0
const MAX_BACK_SPEED = 8.0
const ACCELERATION = 1.6
const BRAKING = 3.5
const ROLLING_BRAKE = 0.15
# The route goes on this far ahead of the train and behind it, in scene units
const VIEW = 450.0
# Trains can't take a switch any more when it's closer than this
const SWITCH_ROOM = 6.0
const MAX_WAGONS = 7
# Free track that stays between two trains, in scene units
const GAP = 7.0
# The camera stays this far behind the locomotive and above it, and larger numbers make the train smaller on the screen
const VIEW_DISTANCE = 42.0
const VIEW_HEIGHT = 19.0

# The map shows this
var title = "Train"
# The driver node reads and sets these, like those of a physics body
var is_driven = false
var map = null
var freeze = false
var linear_velocity = Vector3.ZERO
var angular_velocity = Vector3.ZERO

# All trains share these, because they take a while to build
static var meshes = { }
var route : Route = null
# Distance of the nose on the route, and the speed, which is negative on the way back
var head = 0.0
var speed = 0.0
var length = 0.0
var scale_factor = 1.0
# Each has its size, its place behind the nose and a body, and the first one is this node
var cars = [ ]
var sounds = null
# Places of other trains, which must not overlap with this one
var others = { }
# Tells the player that another train stopped this one
var is_held = false

func _init():
	sync_to_physics = false
	for group in [ "vehicles", "traffic_obstacles", Trains.DRIVEN ]:
		add_to_group(group)

# Builds the train in the middle of its siding, and returns false when the track isn't there
func stand_on_track(place: Dictionary) -> bool:
	scale_factor = osm.units_per_meter(int(map.reference_position.y))
	var best = null
	for tile in get_tiles():
		var local = position-tile.position
		for rail in tile.data.railways.rails:
			for i in range(rail.points.size()-1):
				var from = Vector2(rail.points[i].x, rail.points[i].z)
				var to = Vector2(rail.points[i+1].x, rail.points[i+1].z)
				var closest = Geometry2D.get_closest_point_to_segment(Vector2(local.x, local.z), from, to)
				var distance = closest.distance_to(Vector2(local.x, local.z))
				if distance < 3.0 and (best == null or distance < best.distance-0.1 or (distance < best.distance+0.1 and rail.lengths[-1] > best.rail.lengths[-1])):
					best = { rail = rail, origin = tile.position, distance = distance, at = rail.lengths[i]+from.distance_to(closest), forward = (to-from).dot(Vector2(global_basis_z().x, global_basis_z().z)) > 0 }
	if best == null:
		return false
	var random = RandomNumberGenerator.new()
	random.seed = hash(place.id)
	var models = Models.compose(place.track, random).slice(0, MAX_WAGONS)
	if place.track == "rail" and models.count("locomotive") > 1:
		models.remove_at(1)
	var tint = [ 4, 5, 6, 1, 8 ][random.randi()%5]
	for model in models:
		var size = Models.CARS[model]
		if !cars.is_empty() and length+size[0]*scale_factor > place.length:
			break
		var colors = [ 0, 4, 5, 13, 3, 6, 8, 2 ]
		var body = self if cars.is_empty() else AnimatableBody3D.new()
		add_model(body, model, Color(0, tint if size[4] else colors[random.randi()%colors.size()], -1, 0), size[3] and !cars.is_empty())
		cars.append({ body = body, at = length, size = size[0]*scale_factor })
		length += (size[0]+Models.COUPLING)*scale_factor
	length -= Models.COUPLING*scale_factor
	route = Route.new()
	route.add(best.rail, best.origin, best.forward)
	head = (best.at if best.forward else best.rail.lengths[-1]-best.at)+0.5*length
	look_ahead()
	if head > route.length() or head < length:
		return false
	var front = Models.CARS[models[0]]
	var camera = FollowCamera.add_to(self, Vector3(0, front[2]*scale_factor, 0), VIEW_DISTANCE*scale_factor, VIEW_HEIGHT*scale_factor)
	camera.near = 0.5
	camera.min_height = 0.85*VIEW_HEIGHT*scale_factor
	sounds = Sounds.new()
	add_child(sounds)
	put_on_rails()
	return true

func global_basis_z() -> Vector3:
	return Vector3(sin(rotation.y), 0, cos(rotation.y))

func add_model(body: AnimatableBody3D, model: String, custom: Color, is_flipped: bool):
	var size = Models.CARS[model]
	var node = MultiMeshInstance3D.new()
	node.multimesh = MultiMesh.new()
	node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	node.multimesh.use_custom_data = true
	node.multimesh.use_colors = true
	if !meshes.has(model):
		meshes[model] = Models.make(model, Paint)
	node.multimesh.mesh = meshes[model]
	node.multimesh.instance_count = 1
	node.multimesh.set_instance_transform(0, Transform3D(Basis.IDENTITY.scaled(scale_factor*Vector3.ONE), Vector3.ZERO))
	node.multimesh.set_instance_color(0, Color.WHITE)
	node.multimesh.set_instance_custom_data(0, custom)
	node.rotation.y = 0.0 if is_flipped else PI
	body.add_child(node)
	var shape = CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = scale_factor*Vector3(size[1], size[2]-0.4, size[0])
	shape.position.y = scale_factor*(0.5*size[2]+0.2)
	body.add_child(shape)
	if body != self:
		body.sync_to_physics = false
		body.top_level = true
		add_child(body)

func can_leave() -> bool:
	return abs(speed) < 1.0

func get_doors() -> Array:
	var side = scale_factor*0.5*3.1+0.9
	var cab = 0.3*cars[0].size
	return [ Vector3(side, 0.5, cab), Vector3(-side, 0.5, cab), Vector3(side, 0.5, 0), Vector3(-side, 0.5, 0), Vector3(side, 0.5, -cab), Vector3(-side, 0.5, -cab) ]

# People get in anywhere along the first car
func get_distance(point: Vector3) -> float:
	var local = to_local(point)
	return Vector3(max(abs(local.x)-1.5*scale_factor, 0.0), 0.0, max(abs(local.z)-0.5*cars[0].size, 0.0)).length()

func get_tiles() -> Array:
	return map.tiles.filter(func(tile): return tile.visible and tile.data.has("railways"))

# Keeps enough track in both directions while tiles load
func look_ahead():
	var tiles = get_tiles()
	route.extend(tiles, head+VIEW)
	if head-length < 0.5*VIEW:
		var old = route.length()
		route.reverse()
		route.extend(tiles, old+VIEW)
		var added = route.length()-old
		route.reverse()
		head += added

# Takes the leftmost or rightmost track at the next switch that has one, and side is 1 for left
func choose_track(side: int):
	var tiles = get_tiles()
	var is_back = speed < 0
	var nose = head
	if is_back:
		nose = route.length()-(head-length)
		route.reverse()
		side = -side
	for joint in route.joints:
		if joint < nose+SWITCH_ROOM:
			continue
		var before = route.direction_at(joint-1.5)
		var options = Route.find_next(tiles, route.place_at(joint), before)
		if options.size() < 2:
			continue
		options.sort_custom(func(a, b): return a.turn*side > b.turn*side)
		route.cut(joint)
		route.add(options[0].rail, options[0].origin, options[0].forward)
		route.extend(tiles, nose+VIEW)
		break
	if is_back:
		var whole = route.length()
		route.reverse()
		head = whole-nose+length

func _physics_process(delta):
	if route == null:
		return
	var drive = Input.get_axis("ui_down", "ui_up") if is_driven else 0.0
	if is_driven and Input.is_action_just_pressed("ui_left"):
		choose_track(1)
	elif is_driven and Input.is_action_just_pressed("ui_right"):
		choose_track(-1)
	if Engine.get_physics_frames()%20 == 0 and speed != 0:
		look_ahead()
	var units = scale_factor*delta
	if drive == 0:
		speed = move_toward(speed, 0.0, (ROLLING_BRAKE if is_driven else BRAKING)*units)
	elif drive*speed < 0:
		speed = move_toward(speed, 0.0, BRAKING*abs(drive)*units)
	else:
		speed = move_toward(speed, MAX_SPEED*scale_factor if drive > 0 else -MAX_BACK_SPEED*scale_factor, ACCELERATION*abs(drive)*units)
	# Tracks end somewhere, and the train stops there and before other trains by itself
	if Engine.get_physics_frames()%6 == 0 and (speed != 0 or is_driven):
		others = find_others()
	var free = [ find_room(-1), find_room(1) ]
	# Trains that already touch may go apart
	if free == [ 0.0, 0.0 ] and route.find_train(head-length, head, others, scale_factor) < INF:
		free = [ INF, INF ]
	is_held = free[1 if drive > 0 else 0] < 2.0 if drive != 0 else is_held and abs(speed) < 0.1
	var rooms = [ min(head-length, free[0]), min(route.length()-head, free[1]) ].map(func(room): return sqrt(2.0*BRAKING*scale_factor*max(room-1.0, 0.0)))
	speed = clamp(speed, -rooms[0], rooms[1])
	head += speed*delta
	put_on_rails()
	sounds.play_train(speed/scale_factor, max(drive*sign(speed), 0.0), is_driven, is_driven and Input.is_action_pressed("ui_select"))
	if is_driven:
		map.set_center(Vector2(position.x, position.z))

# Lists where the train is, and the track that it needs to stop, for the other trains
func get_places() -> Array:
	if route == null:
		return [ ]
	var braking = 0.5*speed*speed/(BRAKING*scale_factor)
	return route.list_places(head-length-(braking if speed < 0 else 0.0), head+(braking if speed > 0 else 0.0), speed)

# Lists the track that the player will probably use next, and trains without one choose another way
func get_planned() -> Array:
	if route == null or !is_driven or abs(speed) < 0.5:
		return get_places()
	return route.list_places(head-length-(VIEW if speed < 0 else 0.0), head+(VIEW if speed > 0 else 0.0), speed)

func find_others() -> Dictionary:
	var places = [ ]
	for train in get_tree().get_nodes_in_group(Trains.DRIVEN)+get_tree().get_nodes_in_group(Trains.SCHEDULED):
		if train != self:
			places.append_array(train.get_places())
	return Route.make_grid(places.filter(func(place): return place[0].distance_to(position) < 2.0*VIEW), scale_factor)

# Returns how far the track is free from one end of the train, where side is 1 at the front
func find_room(side: int) -> float:
	var end = head if side > 0 else head-length
	var reach = 0.5*speed*speed/(BRAKING*scale_factor)+GAP+15.0
	var at = route.find_train(end, end+side*reach, others, scale_factor)
	return max(abs(at-end)-GAP, 0.0) if at != INF else INF

# The HUD shows these lines
func get_notice() -> Array:
	return [ "Another train is ahead", "Wait or go back" ] if is_held else [ ]

func put_on_rails():
	for car in cars:
		# Both ends of a car rest on wheels that follow the track
		var inset = 0.18*car.size
		var places = [ route.place_at(head-car.at-inset), route.place_at(head-car.at-car.size+inset) ]
		var frame = Transform3D(Basis.looking_at(places[1]-places[0]), 0.5*(places[0]+places[1]))
		car.body.transform = frame
	linear_velocity = speed*global_basis.z if is_inside_tree() else Vector3.ZERO

# trains.gd closes these crossings
func get_closing() -> Array:
	if route == null or abs(speed) < 0.3 and !is_driven:
		return [ ]
	return Trains.find_closing(route, head-length-4.0+min(speed, 0.0)*Trains.WARNING, head+4.0+max(speed, 0.0)*Trains.WARNING)
