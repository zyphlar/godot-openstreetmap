extends Node3D

const Locations = preload("res://openstreetmap_demos/locations.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
# All streets run higher than this, even in tunnels
const BOTTOM = -20.0
# The car needs this much room around it at the start, in units
const START_ROOM = 3.0

@onready var map = get_node("Map")

# The car or person moves up when a new location turns out to be on a bridge
var is_landing = false

# Runs before the camera of the car looks for its own place behind it
func _enter_tree():
	var place = game_state.get_var(Locations.PLACE_VARIABLE, Locations.DEFAULT_PLACE)
	if place.size() > 2:
		face(deg_to_rad(place[2]))

# Turns everything that starts in the middle of the map toward a compass heading
func face(heading: float):
	if has_node("Car"):
		$Car.rotation.y = PI-heading
	var follower = get_node_or_null("Car/cambase/Camera")
	if follower != null:
		# Straight behind the car, where the compass shows the same heading
		follower.position.x = 0.0

func _ready():
	# The map and the interface go on while the rest waits for the place to load
	for node in [ map, $UserInterface ]:
		node.process_mode = PROCESS_MODE_ALWAYS
	map.loading_started.connect(pause_game)
	map.loading_finished.connect(resume_game)
	map.redraw_started.connect(remember_heights)
	map.redraw_finished.connect(follow_heights)
	# The menu asks for the place
	var place = game_state.get_var(Locations.PLACE_VARIABLE, Locations.DEFAULT_PLACE)
	teleport(place[0], place[1])

# Everything that the graphics card and the processor can do goes into loading
func pause_game():
	get_tree().paused = true
	get_viewport().disable_3d = true
	$UserInterface.show_loading(true)

func resume_game():
	if is_landing:
		leave_obstacles()
	await warm_up()
	# Another place may have been chosen in the meantime
	if map.is_loading or !is_inside_tree():
		return
	get_viewport().disable_3d = false
	get_tree().paused = false
	$UserInterface.show_loading(false)

func _exit_tree():
	get_tree().paused = false
	get_viewport().disable_3d = false

# Draws every kind of object once behind the loading screen, because graphics cards take long to prepare materials
func warm_up():
	var view = get_viewport().get_camera_3d()
	var brake_lights = get_node_or_null("Car/BackLights")
	var overview = Camera3D.new()
	add_child(overview)
	var height = map.ground_at(Vector2.ZERO)
	overview.look_at_from_position(Vector3(0, 1500+height, 0), Vector3(0, height, 0), Vector3.FORWARD)
	overview.set_orthogonal(2*(2*map.size+1)*osm.TILE_SIZE, 1.0, 3000.0)
	get_viewport().disable_3d = false
	for camera in [ overview, view ]:
		for is_braking in [ false, true ]:
			if map.is_loading:
				break
			if camera != null:
				camera.make_current()
			if brake_lights != null:
				brake_lights.visible = is_braking
			# Waits until the picture is complete, and later frames find everything ready
			await RenderingServer.frame_post_draw
			await get_tree().process_frame
			if !is_inside_tree():
				return
	if brake_lights != null:
		brake_lights.hide()
	if view != null:
		view.make_current()
	overview.queue_free()
	if map.is_loading:
		get_viewport().disable_3d = true

# Many cities have rough coordinates, which can be inside a building or a lake, or on the tracks of a station. Those start on the closest street
func leave_obstacles():
	# A heading means that somebody chose the exact place
	if !has_node("Car") or game_state.get_var(Locations.PLACE_VARIABLE, Locations.DEFAULT_PLACE).size() > 2:
		return
	var from = Vector2($Car.position.x, $Car.position.z)
	var street = find_street(from)
	if street == null or street.distance < START_ROOM or !is_blocked(from):
		return
	$Car.position = Vector3(street.position.x, $Car.position.y, street.position.y)
	$Car.rotation.y = atan2(street.direction.x, street.direction.y)
	$Car.reset_physics_interpolation()
	var follower = $Car/cambase/Camera
	follower.global_position = $Car.global_transform*Vector3(0, 3, -6)
	follower.start_over()

func is_blocked(point: Vector2) -> bool:
	for tile in map.tiles:
		if !tile.visible or !tile.data.has("buildings"):
			continue
		var local = point-Vector2(tile.position.x, tile.position.z)
		if tile.data.water.any(func(polygon): return Geometry2D.is_point_in_polygon(local, polygon)):
			return true
		if tile.data.has("road_network"):
			if tile.data.road_network.platforms.slabs.any(func(slab): return Geometry2D.is_point_in_polygon(local, slab.points)):
				return true
			for track in tile.data.road_network.tracks:
				for i in range(track.positions.size()-1):
					# Streets with tram tracks are fine
					if !track.embedded[i] and Geometry2D.get_closest_point_to_segment(local, track.positions[i], track.positions[i+1]).distance_to(local) < START_ROOM:
						return true
		for building in tile.data.buildings:
			if building.bottom < START_ROOM and (Geometry2D.is_point_in_polygon(local, building.points) or range(building.points.size()).any(func(i): return Geometry2D.get_closest_point_to_segment(local, building.points[i-1], building.points[i]).distance_to(local) < START_ROOM)):
				return true
	return false

# Returns the lane that is closest to a point, with its position, direction and distance, or null without any street
func find_street(point: Vector2):
	var best = null
	for tile in map.tiles:
		if !tile.visible or !tile.data.has("road_network"):
			continue
		var corner = Vector2(tile.position.x, tile.position.z)
		for piece in tile.data.road_network.pieces:
			if piece.level != RoadNetwork.ROAD or piece.get("is_tunnel", false):
				continue
			for i in range(piece.positions.size()-1):
				var a = corner+piece.positions[i]
				var b = corner+piece.positions[i+1]
				var place = Geometry2D.get_closest_point_to_segment(point, a, b)
				if a.distance_to(b) > 1.0 and (best == null or place.distance_to(point) < best.distance):
					var direction = (b-a).normalized()
					var side = Vector2(-direction.y, direction.x)*(-1 if tile.data.road_network.drive_on_left else 1)
					var width = piece.bounds[i][-1]-piece.bounds[i][0]
					best = { position = place+(Vector2.ZERO if piece.oneway else 0.25*width*side), direction = direction, distance = place.distance_to(point) }
	return best

func teleport(lat : float, lon : float):
	if map != null:
		var place = osm.pos2tile(lon, lat)
		map.reference_position = Vector2(place.x, place.y)
		map.set_center(Vector2(0, 0))
		is_landing = true

# Heights of the roads below the car and the person while a tile is redrawn
var road_heights = { }

func remember_heights():
	road_heights.clear()
	for body in get_bodies():
		road_heights[body] = map.height_at(Vector2(body.position.x, body.position.z))

func follow_heights():
	for body in road_heights.keys().filter(is_instance_valid):
		var height = map.height_at(Vector2(body.position.x, body.position.z))
		var old_height = road_heights[body]
		# Those below a bridge stay there
		if height != null and old_height != null and abs(height-old_height) > 0.05 and abs(body.position.y-old_height) < 2.0:
			body.position.y += height-old_height+(0.1 if height > old_height else 0.0)
			body.reset_physics_interpolation()

# Returns the vehicles and the person on foot
func get_bodies() -> Array:
	return get_tree().get_nodes_in_group("vehicles")+get_tree().get_nodes_in_group("people")

# Puts the car or person back on the ground after a fall through it
func rescue(body):
	var ground = map.ground_at(Vector2(body.position.x, body.position.z)) if map != null else 0.0
	if body.position.y < ground+BOTTOM and (!osm.terrain or body.position.y < map.lowest_at(Vector2(body.position.x, body.position.z))+BOTTOM):
		body.position.y = ground+0.5
		body.set("linear_velocity", Vector3.ZERO)
		body.set("velocity", Vector3.ZERO)
		body.reset_physics_interpolation()

func _physics_process(_delta):
	for body in get_bodies():
		rescue(body)
	if !is_landing or map == null:
		return
	for body in get_bodies():
		var height = map.height_at(Vector2(body.position.x, body.position.z))
		if height == null:
			return
		if height != 0:
			body.position.y = height+0.3
			body.reset_physics_interpolation()
	is_landing = false
