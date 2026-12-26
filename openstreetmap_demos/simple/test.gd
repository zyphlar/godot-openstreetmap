extends Node3D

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

const START_LATITUDE = 48.74034
const START_LONGITUDE = 9.101

func _ready():
	map.redraw_started.connect(remember_heights)
	map.redraw_finished.connect(follow_heights)
	teleport(START_LATITUDE, START_LONGITUDE)
	$Locations.show_location(START_LATITUDE, START_LONGITUDE)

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

func _physics_process(_delta):
	if !is_landing or map == null:
		return
	for body in [ get_node_or_null("Car"), get_node_or_null("Player") ]:
		if body != null:
			var height = map.height_at(Vector2(body.position.x, body.position.z))
			if height == null:
				return
			if height > 0:
				body.position.y = height+0.3
				body.reset_physics_interpolation()
	is_landing = false
