extends Control

# Shows the streets around the player in a corner, and a large map after a click, a tap or the M key
# The picture of the map only gets drawn again when the player left its middle or new tiles arrived, and turning it takes no time

const DrawGround = preload("res://addons/openstreetmap/draw_ground.gd")
const SignNames = preload("res://addons/openstreetmap/sign_names.gd")
const Locations = preload("res://openstreetmap_demos/locations.gd")
const WideMap = preload("res://openstreetmap_demos/wide_map.gd")
const Tile3D = preload("res://addons/openstreetmap/scripts/tile3d.gd")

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
const MAX_RANGE = 200000.0
# Tiles and their streets only appear up to this range, and wide maps show the rest
const TILE_RANGE = 9000.0
# The large map leaves this share of the screen free on every side, and a tap there closes it
const MARGIN = 0.13
const WHEEL_ZOOM = 0.85
const CIRCLE = 48
# A press that moves farther than this drags the large map
const CLICK_DISTANCE = 8.0
# The large map keeps this many tiles beyond the loaded ones, and reads those that the device stored
const KEPT_TILES = 150
const KEPT_ON_PHONES = 50
# Seconds between two new tiles, which take a moment each
const TILE_INTERVAL = 0.05
const NAME_SIZE = 13
# Size of the text and importance of places on the large map, where one level more counts like ten times as many people
const PLACE_KINDS = { city = [ 17, 6.0 ], town = [ 14, 4.5 ], airport = [ 13, 5.0 ], suburb = [ 12, 3.5 ], village = [ 12, 3.5 ], hamlet = [ 11, 2.0 ] }
const AIRPORT = Color(0.36, 0.25, 0.6)
const NAME_COLOR = Color(0.2, 0.2, 0.22)
# Names may be longer than their piece of street by this factor, and equal ones keep this distance in pixels
const NAME_OVERHANG = 1.5
const NAME_DISTANCE = 260.0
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
	# The data of the tile while it's loaded
	var data = null
	var ground : Dictionary
	# Streets of the ground picture stop where a bridge starts
	var bridges = { points = PackedVector2Array(), colors = PackedColorArray(), indices = PackedInt32Array() }
	# Longest straight part of every named street
	var streets = [ ]

	# Works outside the main thread before the picture enters the scene
	func read(new_data: Dictionary):
		data = new_data
		ground = data.ground if data.has("ground") else DrawGround.build(data)
		var network = data.road_network
		for piece in network.pieces:
			var longest = 0.0
			var street = null
			for i in range(piece.positions.size()-1):
				var from = piece.positions[i]
				var to = piece.positions[i+1]
				if i < piece.visible.size() and max(piece.heights[i], piece.heights[i+1]) > DrawGround.LOW:
					DrawGround.add_fan(bridges, PackedVector2Array([ from+piece.bounds[i][0]*piece.offsets[i], from+piece.bounds[i][-1]*piece.offsets[i], to+piece.bounds[i+1][-1]*piece.offsets[i+1], to+piece.bounds[i+1][0]*piece.offsets[i+1] ]), DrawGround.ROAD)
				if piece.name != "" and from.distance_to(to) > longest:
					longest = from.distance_to(to)
					street = [ from, to ]
			if street != null and longest > 10.0:
				streets.append({ name = SignNames.shorten(piece.name) if network.yellow_center else piece.name, middle = 0.5*(street[0]+street[1]), direction = (street[1]-street[0]).normalized(), length = piece.positions[0].distance_to(piece.positions[-1]), width = piece.bounds[0][-1]-piece.bounds[0][0] })

	func _draw():
		for picture in [ ground, bridges ]:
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
# Pictures by the place of their tile, with the oldest first
var pictures = { }
var reference = null
# The stored tile that a job reads at the moment
var job = null
# Places whose stored tile can't be read
var damaged = { }
# Street names of the large map, with their place on it
var names = [ ]
var viewport : SubViewport
var world : Node2D
var wide_map : WideMap
# Towns and airports of the large map, with their place on it
var place_names = [ ]
var colors : ShaderMaterial
var press = null
# Place of the scene that a drag holds under the pointer, or null until the pointer moves
var held = null
var is_dragging = false
# The place in the scene that somebody chose on the large map, and the button that starts there
var target = null
var target_button : Button
var fingers = { }

@onready var map = owner.get_node("../Map")
@onready var driver = owner.get_node("../Driver")

func _ready():
	viewport = SubViewport.new()
	viewport.disable_3d = true
	# The renderer for browsers has no smooth edges in 2D
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		viewport.msaa_2d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.size = PICTURE_SIZE*Vector2i.ONE
	add_child(viewport)
	clip_contents = true
	var land = ColorRect.new()
	land.color = LAND
	land.set_anchors_preset(PRESET_FULL_RECT)
	viewport.add_child(land)
	wide_map = WideMap.new()
	wide_map.physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	wide_map.hide()
	wide_map.changed.connect(func(): shown_range = 0.0)
	viewport.add_child(wide_map)
	world = Node2D.new()
	# Wide maps have several layers below this one
	world.z_index = WideMap.LEVELS.size()
	# Smooth movement would shift a picture that gets drawn only once
	world.physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	colors = ShaderMaterial.new()
	colors.shader = Shader.new()
	colors.shader.code = COLORS
	viewport.add_child(world)
	add_target_button()
	place_map()
	get_viewport().size_changed.connect(place_map)

# Places the map again after the window or its state changed
func place_map():
	var screen = get_viewport_rect().size
	if is_large:
		position = (MARGIN*screen).floor()
		size = screen-2*position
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

func add_target_button():
	target_button = Button.new()
	target_button.text = "Go here"
	target_button.hide()
	target_button.pressed.connect(go_to_target)
	add_child(target_button)

func set_target(next):
	target = next
	target_button.visible = target != null
	queue_redraw()

# Starts again at the chosen place, where the car waits
func go_to_target():
	var tile = map.reference_position+target/osm.TILE_SIZE
	var chosen = osm.tile2pos(tile.x, tile.y)
	game_state.set_var(Locations.PLACE_VARIABLE, [ snappedf(chosen.y, 0.000001), snappedf(chosen.x, 0.000001) ])
	game_state.write()
	get_tree().paused = false
	get_tree().reload_current_scene()

func open(wants_large: bool):
	set_target(null)
	is_large = wants_large
	place = null
	fingers.clear()
	press = null
	held = null
	owner.get_node("TouchControls").set_enabled(!is_large)
	place_map()

func get_player() -> Vector2:
	return Vector2(driver.body.position.x, driver.body.position.z) if driver.body != null else map.center

func get_center() -> Vector2:
	return place if is_large and place != null else get_player()

# Returns the part of the scene on the large map
func get_view() -> Rect2:
	var reach = large_range*Vector2(1.0, size.y/size.x)
	return Rect2(get_center()-0.5*reach, reach)

func get_range() -> float:
	return large_range if is_large else PICTURE_RANGE

func _process(delta):
	if !is_visible_in_tree():
		return
	waited += delta
	if job != null and !osm.is_running(job.task):
		add_stored_picture()
	var center = get_center()
	var has_moved = shown_range != get_range() or center.distance_to(shown_center) > (0.5 if is_large else MOVE_LIMIT*0.5*(PICTURE_RANGE-SMALL_RANGE))
	if waited > INTERVAL:
		waited = 0.0
		has_moved = update_tiles() or has_moved
		if is_large and job == null and large_range < TILE_RANGE:
			read_stored_tile()
	if is_large:
		wide_map.show_view(get_view(), large_range/size.x)
	if has_moved:
		shown_center = center
		shown_range = get_range()
		var pixels = viewport.size.x/shown_range
		world.transform = Transform2D(0.0, pixels*Vector2.ONE, 0.0, 0.5*Vector2(viewport.size)-pixels*center)
		world.visible = shown_range < TILE_RANGE
		wide_map.visible = is_large
		wide_map.transform = world.transform
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		if is_large:
			place_town_names()
			place_street_names()
	queue_redraw()

# Returns whether the picture needs an update
func update_tiles() -> bool:
	var is_changed = false
	# Another city starts over
	if reference != map.reference_position:
		reference = map.reference_position
		wide_map.set_reference(reference)
		for place_of in pictures.keys():
			remove_picture(place_of)
		is_changed = true
	for tile in map.tiles:
		if !tile.visible or !tile.data.has("ground"):
			continue
		var key = Vector2i(tile.x, tile.y)
		if pictures.has(key) and is_same(tile.data, pictures[key].data):
			continue
		if pictures.has(key):
			remove_picture(key)
		var picture = TilePicture.new()
		picture.read(tile.data)
		add_picture(key, picture)
		waited = INTERVAL-TILE_INTERVAL
		is_changed = true
		break
	var limit = KEPT_ON_PHONES if OS.has_feature("mobile") or OS.has_feature("web") else KEPT_TILES
	var others = pictures.keys().filter(func(key): return !map.is_in_view(key.x, key.y))
	for key in others:
		# Only the picture stays, because everything else of the tile takes a lot of memory
		pictures[key].data = null
	if others.size() > limit:
		others.sort_custom(func(a, b): return get_distance(a) < get_distance(b))
		for key in others.slice(limit):
			remove_picture(key)
	return is_changed

func get_distance(key: Vector2i) -> float:
	return (osm.TILE_SIZE*(Vector2(key)+0.5*Vector2.ONE-reference)).distance_to(get_center())

func add_picture(key: Vector2i, picture: TilePicture):
	picture.position = osm.TILE_SIZE*(Vector2(key)-reference)
	picture.material = colors
	world.add_child(picture)
	pictures[key] = picture

# Starts with the closest place in the large map that has a stored tile but no picture
func read_stored_tile():
	var reach = 0.5*Vector2(large_range, large_range*size.y/size.x)
	var from = Vector2i(((get_center()-reach)/osm.TILE_SIZE+reference).floor())
	var to = Vector2i(((get_center()+reach)/osm.TILE_SIZE+reference).floor())
	var best = null
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			var key = Vector2i(x, y)
			if pictures.has(key) or map.is_in_view(x, y) or (best != null and get_distance(best) < get_distance(key)) or damaged.has(key):
				continue
			if osm.stored_tile(x, y) != "":
				best = key
	if best == null:
		return
	job = { key = best, reference = reference, picture = TilePicture.new(), file = osm.stored_tile(best.x, best.y) }
	var target = job
	var read = func():
		var data = Tile3D.read_twm(target.file)
		if data.get("road_network") is Dictionary:
			target.picture.read(data)
			target.picture.data = null
			target.is_ready = true
	if OS.has_feature("nothreads"):
		read.call()
		job.task = -1
	else:
		job.task = osm.start_job(read)

func add_stored_picture():
	if job.has("is_ready") and job.reference == reference and !pictures.has(job.key):
		add_picture(job.key, job.picture)
		shown_range = 0.0
	else:
		if !job.has("is_ready"):
			damaged[job.key] = true
		job.picture.free()
	job = null
	waited = INTERVAL-TILE_INTERVAL

func _exit_tree():
	if job != null:
		while osm.is_running(job.task):
			OS.delay_msec(5)
		job.picture.free()
		job = null

func remove_picture(key: Vector2i):
	pictures[key].queue_free()
	pictures.erase(key)

# Browsers only have the font of the game, which lacks many scripts. Returns an empty text for names that it can't write
func get_written_name(text: String, font: Font) -> String:
	# The okina of Hawaiian names looks like this quote
	text = text.replace(char(0x2BB), char(0x2018))
	if OS.has_feature("web"):
		for i in range(text.length()):
			if !font.has_char(text.unicode_at(i)):
				return ""
	return text

# Large towns get their name first
func place_town_names():
	place_names.clear()
	var font = get_theme_default_font()
	var found = [ ]
	var area = Rect2(Vector2.ZERO, size).grow(-10)
	for list in wide_map.places.values():
		for place_data in list:
			var kind = PLACE_KINDS.get(place_data[1])
			if kind == null:
				continue
			var at = to_screen(osm.TILE_SIZE*(osm.pos2tile(place_data[4], place_data[3])-reference))
			var written = get_written_name(place_data[0], font)
			if area.has_point(at) and written != "":
				found.append({ name = written, at = at, size = kind[0], order = kind[1]+0.3*log(1.0+place_data[2])/log(10), color = AIRPORT if place_data[1] == "airport" else NAME_COLOR })
	found.sort_custom(func(a, b): return a.order > b.order)
	var taken = [ ]
	for entry in found:
		# Small places wait until the map is close enough
		if entry.order < 1.5+0.9*log(shown_range/2000.0)/log(3.0):
			break
		var text = font.get_string_size(entry.name, HORIZONTAL_ALIGNMENT_LEFT, -1, entry.size)
		var box = Rect2(entry.at-0.5*text, text).grow(6)
		if !area.encloses(box) or taken.any(func(other): return other.intersects(box)):
			continue
		taken.append(box)
		entry.start = entry.at+Vector2(-0.5*text.x, 0.36*entry.size)
		place_names.append(entry)

# Wide and long streets get their name first
func place_street_names():
	names.clear()
	if shown_range >= TILE_RANGE:
		return
	var pixels = size.x/shown_range
	var font = get_theme_default_font()
	var area = Rect2(Vector2.ZERO, size).grow(-20)
	var found = [ ]
	for picture in pictures.values():
		for street in picture.streets:
			var at = to_screen(picture.position+street.middle)
			if area.has_point(at) and street.length*pixels > 20.0:
				found.append({ name = street.name, at = at, direction = street.direction, length = street.length*pixels, order = street.width*pixels*4.0+street.length*pixels })
	found.sort_custom(func(a, b): return a.order > b.order)
	for street in found:
		var width = font.get_string_size(street.name, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE).x
		if width > NAME_OVERHANG*street.length:
			continue
		var angle = street.direction.angle()
		if street.direction.x < 0:
			angle += PI
		var along = Vector2.from_angle(angle)
		# Circles along the text find names that would cross
		var circles = range(ceili(width/NAME_SIZE)+1).map(func(i): return street.at+(i*NAME_SIZE-0.5*width)*along)
		if names.any(func(other): return (other.name == street.name and other.at.distance_to(street.at) < NAME_DISTANCE) or (other.at.distance_to(street.at) < 0.5*(width+other.width)+NAME_SIZE and circles.any(func(p): return other.circles.any(func(q): return p.distance_to(q) < 1.3*NAME_SIZE)))):
			continue
		names.append({ name = street.name, at = street.at, angle = angle, width = width, circles = circles })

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
		for street in names:
			draw_set_transform(street.at, street.angle)
			var start = Vector2(-0.5*street.width, 0.36*NAME_SIZE)
			draw_string_outline(get_theme_default_font(), start, street.name, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE, 4, Color(1, 1, 1, 0.8))
			draw_string(get_theme_default_font(), start, street.name, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_SIZE, NAME_COLOR)
		draw_set_transform(Vector2.ZERO)
		for entry in place_names:
			draw_string_outline(get_theme_default_font(), entry.start, entry.name, HORIZONTAL_ALIGNMENT_LEFT, -1, entry.size, 6, Color(1, 1, 1, 0.85))
			draw_string(get_theme_default_font(), entry.start, entry.name, HORIZONTAL_ALIGNMENT_LEFT, -1, entry.size, entry.color)
		if wide_map.is_drawing(get_view()):
			draw_string_outline(get_theme_default_font(), Vector2(12, size.y-12), "Drawing the map of this area...", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 6, Color(1, 1, 1, 0.85))
			draw_string(get_theme_default_font(), Vector2(12, size.y-12), "Drawing the map of this area...", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, NAME_COLOR)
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
	if target != null:
		var at = to_screen(target)
		draw_circle(at, 8.0, Color.WHITE, true, -1.0, true)
		draw_circle(at, 6.0, PLAYER, true, -1.0, true)
		target_button.position = (at+Vector2(-0.5*target_button.size.x, 14)).clamp(Vector2.ZERO, size-target_button.size)
	var turn = 0.0 if is_large else get_heading()
	for vehicle in get_tree().get_nodes_in_group("vehicles") if !is_large or shown_range < TILE_RANGE else [ ]:
		var at = to_screen(Vector2(vehicle.position.x, vehicle.position.z))
		if !vehicle.has_method("get_car_doors") and vehicle != driver.body and (Rect2(Vector2.ZERO, size).grow(-8).has_point(at) if is_large else at.distance_to(0.5*size) < 0.5*size.x-8):
			var radius = 2.5 if vehicle.is_in_group("bicycles") else 4.5
			draw_circle(at, radius+1.5, Color.WHITE, true, -1.0, true)
			draw_circle(at, radius, VEHICLE, true, -1.0, true)
			if is_large:
				draw_string(get_theme_default_font(), at+Vector2(9, 5), get_label(vehicle), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.1, 0.1, 0.1))
	if driver.body != null:
		var direction = Vector2(driver.body.global_basis.z.x, driver.body.global_basis.z.z).normalized().rotated(-turn)
		var at = to_screen(get_player())
		if Rect2(Vector2.ZERO, size).has_point(at):
			for part in [ [ 1.45, Color.WHITE ], [ 1.0, PLAYER ] ]:
				draw_colored_polygon(PackedVector2Array([ Vector2(10, 0), Vector2(-7, 7), Vector2(-4, 0), Vector2(-7, -7) ].map(func(p): return at+(part[0]*p).rotated(direction.angle()))), part[1])

func get_label(vehicle) -> String:
	return vehicle.title if "title" in vehicle else ""

# Returns the place of the scene at a point of the large map, also before the picture catches up
func to_scene(at: Vector2) -> Vector2:
	return get_center()+(at-0.5*size)*large_range/size.x

# Moves the large map until a place of the scene is at this point
func hold(target: Vector2, at: Vector2):
	place = target-(at-0.5*size)*large_range/size.x

func zoom(factor: float, at: Vector2):
	var target = to_scene(at)
	large_range = clamp(large_range*factor, MIN_RANGE, MAX_RANGE)
	hold(target, at)

func _gui_input(event):
	if event is InputEventScreenTouch:
		held = null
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
			held = null
			is_dragging = false
		elif press != null:
			press = null
			if !is_dragging and is_large:
				set_target(to_scene(event.position))
			elif !is_dragging:
				open(true)
	elif event is InputEventMouseButton and event.pressed and is_large and event.button_index in [ MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN ]:
		# Touchpads send many small turns of the wheel
		zoom(pow(WHEEL_ZOOM, clamp(event.factor, 0.0, 1.0)*(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1)), event.position)
	elif event is InputEventMouseMotion and press != null and is_large and fingers.size() < 2:
		is_dragging = is_dragging or event.position.distance_to(press) > CLICK_DISTANCE
		if is_dragging and held == null:
			held = to_scene(event.position)
		elif is_dragging:
			hold(held, event.position)
	accept_event()

# Closes the large map with a click or touch beside it, also on credits and displays but not on buttons
func _input(event):
	# Touches also arrive as clicks
	if !is_large or !is_visible_in_tree() or !(event is InputEventMouseButton) or !event.pressed or !(event.button_index in [ MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT ]):
		return
	var covers = func(control): return control.is_visible_in_tree() and control.get_global_rect().has_point(event.position)
	var buttons = owner.find_children("*", "BaseButton", true, false).filter(func(button): return !(button is LinkButton))
	if !covers.call(self) and !buttons.any(covers):
		open(false)
		get_viewport().set_input_as_handled()

func _unhandled_input(event):
	if !is_visible_in_tree():
		return
	if event.is_action_pressed("toggle_map") or (is_large and event.is_action_pressed("ui_cancel")):
		open(!is_large)
		get_viewport().set_input_as_handled()
