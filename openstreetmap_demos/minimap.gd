extends Control

# Shows the streets around the player in a corner, and a large map after a click, a tap or the M key
# The picture of the map only gets drawn again when the player left its middle or new tiles arrived, and turning it takes no time

# Pixels across the small map, and how many units of the scene it shows
const SMALL_SIZE = 170.0
const PHONE_SIZE = 120.0
# Wide phones have a touch button in the corner
const BUTTON_WIDTH = 102.0
const SMALL_RANGE = 340.0
# The picture reaches farther than the small map, and gets drawn again after this part of the way to its edge
const PICTURE_SIZE = 640
const PICTURE_RANGE = 640.0
const MOVE_LIMIT = 0.7
# Seconds between two looks at the tiles
const INTERVAL = 0.5
# Units across the large map
const MIN_RANGE = 150.0
const MAX_RANGE = 4000.0
const MARGIN = 24.0
const CIRCLE = 48
# A press that moves farther than this drags the large map
const CLICK_DISTANCE = 8.0
const LAND = Color(0.83, 0.81, 0.76)
const FRAME = Color(0.08, 0.12, 0.15, 0.75)
const PLAYER = Color(0.12, 0.36, 0.86)
const VEHICLE = Color(0.86, 0.32, 0.1)
# Replaces the colors that the ground shader reads
const COLORS = """shader_type canvas_item;
varying vec3 kind;
void vertex() {
	kind = COLOR.rgb;
}
void fragment() {
	COLOR.rgb = kind.r > 0.5 ? vec3(1.0) : kind.g > 0.5 ? vec3(0.68, 0.8, 0.58) : kind.b > 0.5 ? vec3(0.55, 0.74, 0.9) : vec3(0.66, 0.63, 0.6);
}
"""

class TilePicture extends Node2D:
	var data = null

	func _draw():
		var picture = data.ground
		if !picture.indices.is_empty():
			RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), picture.indices, picture.points, picture.colors)

var is_large = false
# Middle of the large map in the scene, or null while it follows the player
var place = null
var large_range = 1200.0
# What the picture shows at the moment
var shown_center = Vector2.INF
var shown_range = 0.0
var waited = INTERVAL
var pictures = { }
var viewport : SubViewport
var world : Node2D
var colors : ShaderMaterial
var press = null
var is_dragging = false
var fingers = { }

@onready var map = owner.get_node("../Map")
@onready var driver = owner.get_node_or_null("../Driver")

func _ready():
	viewport = SubViewport.new()
	viewport.disable_3d = true
	viewport.msaa_2d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.size = PICTURE_SIZE*Vector2i.ONE
	add_child(viewport)
	var land = ColorRect.new()
	land.color = LAND
	land.set_anchors_preset(PRESET_FULL_RECT)
	viewport.add_child(land)
	world = Node2D.new()
	# Smooth movement would shift a picture that gets drawn only once
	world.physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	colors = ShaderMaterial.new()
	colors.shader = Shader.new()
	colors.shader.code = COLORS
	viewport.add_child(world)
	place_map()
	get_viewport().size_changed.connect(place_map)

# Places the map again after the window or its state changed
func place_map():
	var screen = get_viewport_rect().size
	if is_large:
		position = MARGIN*Vector2.ONE
		size = screen-2*MARGIN*Vector2.ONE
	else:
		var width = PHONE_SIZE if owner.is_phone_layout else SMALL_SIZE
		size = width*Vector2.ONE
		position = Vector2(screen.x-width-8, 8)
		if owner.is_phone_layout and screen.x > screen.y:
			position.x -= BUTTON_WIDTH
	var wanted = Vector2i(size) if is_large else PICTURE_SIZE*Vector2i.ONE
	if viewport.size != wanted:
		viewport.size = wanted
	shown_range = 0.0

func open(wants_large: bool):
	is_large = wants_large
	place = null
	fingers.clear()
	press = null
	owner.get_node("TouchControls").set_enabled(!is_large)
	place_map()

func get_player() -> Vector2:
	return Vector2(driver.body.position.x, driver.body.position.z) if driver != null and driver.body != null else map.center

func get_range() -> float:
	return large_range if is_large else PICTURE_RANGE

func _process(delta):
	if !is_visible_in_tree():
		return
	waited += delta
	var center = place if is_large and place != null else get_player()
	var has_moved = shown_range != get_range() or center.distance_to(shown_center) > (0.5 if is_large else MOVE_LIMIT*0.5*(PICTURE_RANGE-SMALL_RANGE))
	if waited > INTERVAL:
		waited = 0.0
		has_moved = update_tiles() or has_moved
	if has_moved:
		shown_center = center
		shown_range = get_range()
		var pixels = viewport.size.x/shown_range
		world.transform = Transform2D(0.0, pixels*Vector2.ONE, 0.0, 0.5*Vector2(viewport.size)-pixels*center)
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	queue_redraw()

# Returns whether the picture needs an update
func update_tiles() -> bool:
	var is_changed = false
	for tile in pictures.keys():
		if !tile.visible or tile.data.is_empty() or !is_same(tile.data, pictures[tile].data):
			pictures[tile].queue_free()
			pictures.erase(tile)
			is_changed = true
	for tile in map.tiles:
		var at = Vector2(tile.position.x, tile.position.z)
		if tile.visible and tile.data.has("ground") and !pictures.has(tile):
			var picture = TilePicture.new()
			picture.data = tile.data
			picture.position = at
			picture.material = colors
			world.add_child(picture)
			pictures[tile] = picture
			is_changed = true
		elif pictures.has(tile) and pictures[tile].position != at:
			pictures[tile].position = at
			is_changed = true
	return is_changed

func get_heading() -> float:
	return deg_to_rad(owner.get_node("HUD").get_heading())

# Returns where a place of the scene is on this control
func to_screen(point: Vector2) -> Vector2:
	if is_large:
		return 0.5*size+(point-shown_center)*size.x/shown_range
	return 0.5*size+((point-get_player())*size.x/SMALL_RANGE).rotated(-get_heading())

func _draw():
	if shown_range == 0:
		return
	if is_large:
		draw_texture_rect(viewport.get_texture(), Rect2(Vector2.ZERO, size), false)
		draw_rect(Rect2(Vector2.ZERO, size), FRAME, false, 4.0)
	else:
		# The top of the small map is where the camera looks
		var points = PackedVector2Array()
		var uvs = PackedVector2Array()
		for i in range(CIRCLE):
			var offset = Vector2.from_angle(TAU*i/CIRCLE)
			points.append(0.5*size+0.5*size.x*offset)
			uvs.append(0.5*Vector2.ONE+(get_player()-shown_center+0.5*SMALL_RANGE*offset.rotated(get_heading()))/PICTURE_RANGE)
		draw_polygon(points, PackedColorArray([ Color.WHITE ]), uvs, viewport.get_texture())
		draw_arc(0.5*size, 0.5*size.x, 0, TAU, CIRCLE, FRAME, 4.0, true)
	var turn = 0.0 if is_large else get_heading()
	for vehicle in get_tree().get_nodes_in_group("vehicles"):
		var at = to_screen(Vector2(vehicle.position.x, vehicle.position.z))
		if (driver == null or vehicle != driver.body) and (Rect2(Vector2.ZERO, size).grow(-8).has_point(at) if is_large else at.distance_to(0.5*size) < 0.5*size.x-8):
			draw_circle(at, 6.0, Color.WHITE, true, -1.0, true)
			draw_circle(at, 4.5, VEHICLE, true, -1.0, true)
			if is_large:
				draw_string(get_theme_default_font(), at+Vector2(9, 5), get_label(vehicle), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.1, 0.1, 0.1))
	if driver != null and driver.body != null:
		var direction = Vector2(driver.body.global_basis.z.x, driver.body.global_basis.z.z).normalized().rotated(-turn)
		var at = to_screen(get_player())
		if Rect2(Vector2.ZERO, size).has_point(at):
			for part in [ [ 1.45, Color.WHITE ], [ 1.0, PLAYER ] ]:
				draw_colored_polygon(PackedVector2Array([ Vector2(10, 0), Vector2(-7, 7), Vector2(-4, 0), Vector2(-7, -7) ].map(func(p): return at+(part[0]*p).rotated(direction.angle()))), part[1])

func get_label(vehicle) -> String:
	return vehicle.title if "title" in vehicle else ""

func zoom(factor: float, at: Vector2):
	var old_range = large_range
	large_range = clamp(large_range*factor, MIN_RANGE, MAX_RANGE)
	# Keeps the place below the mouse or fingers where it is
	place = shown_center+(at-0.5*size)*(old_range-large_range)/size.x

func _gui_input(event):
	if event is InputEventScreenTouch:
		if event.pressed:
			fingers[event.index] = event.position
		else:
			fingers.erase(event.index)
	elif event is InputEventScreenDrag and is_large and fingers.has(event.index) and fingers.size() == 2:
		var before = fingers.values()[0].distance_to(fingers.values()[1])
		fingers[event.index] = event.position
		var after = fingers.values()
		zoom(before/max(after[0].distance_to(after[1]), 1.0), 0.5*(after[0]+after[1]))
		is_dragging = true
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			press = event.position
			is_dragging = false
		elif press != null:
			press = null
			if !is_dragging:
				open(!is_large)
	elif event is InputEventMouseButton and event.pressed and is_large and event.button_index in [ MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN ]:
		zoom(0.85 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0/0.85, event.position)
	elif event is InputEventMouseMotion and press != null and is_large and fingers.size() < 2:
		is_dragging = is_dragging or event.position.distance_to(press) > CLICK_DISTANCE
		if is_dragging:
			place = shown_center-event.relative*shown_range/size.x
	accept_event()

func _unhandled_input(event):
	if event.is_action_pressed("toggle_map") or (is_large and event.is_action_pressed("ui_cancel")):
		open(!is_large)
		get_viewport().set_input_as_handled()
