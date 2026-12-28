extends Node3D

const Locations = preload("res://openstreetmap_demos/locations.gd")
# All streets run higher than this, even in tunnels
const BOTTOM = -20.0

@onready var camera = get_node_or_null("Camera")
@onready var map = get_node("Map")

var quads = []
var texture_cache = {}
var reference_position = Vector2(0, 0)
var x = null
var y = null
var event_timestamp = 0
# The car or person moves up when a new location turns out to be on a bridge
var is_landing = false

# Runs before the camera of the car looks for its own place behind it
func _enter_tree():
	var place = game_state.get_var(Locations.PLACE_VARIABLE, Locations.DEFAULT_PLACE)
	if place.size() > 2:
		face(deg_to_rad(place[2]))

# Turns everything that starts in the middle of the map toward a compass heading
func face(heading: float):
	for body in [ get_node_or_null("Car"), get_node_or_null("Player") ]:
		if body != null:
			body.rotation.y = PI-heading
	var view = get_node_or_null("Camera/RotateY" if has_node("Camera/RotateY") else "Camera")
	if view != null:
		view.transform = Transform3D(Basis(Vector3.UP, -heading), Vector3.ZERO)*view.transform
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

func _on_Ground_input_event(_c, event, click_pos, _click_normal, _shape_idx):
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.is_pressed():
				event_timestamp = Time.get_ticks_msec()
			elif Time.get_ticks_msec()-event_timestamp < 200:
				if event.double_click:
					pass
				elif camera != null:
					camera.set_target_pos(click_pos)
					map.set_center(Vector2(click_pos.x, click_pos.z))

func teleport(lat : float, lon : float):
	if map != null:
		var default_pos = osm.pos2tile(lon, lat)
		x = default_pos.x
		y = default_pos.y
		map.reference_position = Vector2(x, y) # reference_position?
		map.set_center(Vector2(0, 0))
		is_landing = true

# Heights of the roads below the car and the person while a tile is redrawn
var road_heights = { }

func remember_heights():
	road_heights.clear()
	for body in [ get_node_or_null("Car"), get_node_or_null("Player") ]:
		if body != null:
			road_heights[body] = map.height_at(Vector2(body.position.x, body.position.z))

func follow_heights():
	for body in road_heights:
		var height = map.height_at(Vector2(body.position.x, body.position.z))
		var old_height = road_heights[body]
		# Those below a bridge stay there
		if height != null and old_height != null and abs(height-old_height) > 0.05 and abs(body.position.y-old_height) < 2.0:
			body.position.y += height-old_height+(0.1 if height > old_height else 0.0)
			body.reset_physics_interpolation()

# Puts the car or person back on the ground after a fall through it
func rescue(body):
	var ground = map.ground_at(Vector2(body.position.x, body.position.z)) if map != null else 0.0
	if body.position.y < ground+BOTTOM and (!osm.terrain or body.position.y < map.lowest_at(Vector2(body.position.x, body.position.z))+BOTTOM):
		body.position.y = ground+0.5
		body.set("linear_velocity", Vector3.ZERO)
		body.set("velocity", Vector3.ZERO)
		body.reset_physics_interpolation()

func _physics_process(_delta):
	for body in [ get_node_or_null("Car"), get_node_or_null("Player") ]:
		if body != null:
			rescue(body)
	if !is_landing or map == null:
		return
	for body in [ get_node_or_null("Car"), get_node_or_null("Player") ]:
		if body != null:
			var height = map.height_at(Vector2(body.position.x, body.position.z))
			if height == null:
				return
			if height != 0:
				body.position.y = height+0.3
				body.reset_physics_interpolation()
	is_landing = false
