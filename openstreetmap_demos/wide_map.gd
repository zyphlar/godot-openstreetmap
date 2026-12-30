extends Node2D

# Shows pictures of the map server around and behind the tiles on the large map, and knows the names of towns and airports

# Keep these the same in server/draw_map.cpp and server/wide_maps.py
const AREA_ZOOM = 8
const LEVELS = [ 8, 10, 12 ]
const PICTURE_PIXELS = 512.0
# Keys are a level with a place, and this level stands for the list of towns in an area
const TOWNS = 0
const FOLDER = "user://tiles3d/map"
# Pictures may look this much larger than their own pixels before the next level replaces them
const MAX_STRETCH = 1.4
const DOWNLOADS = 4
# Pictures that left the view stay up to this number, and each one takes 1.3 MB of video memory
const KEPT_PICTURES = 24
const MAX_AGE_HOURS = 24*14
# Seconds until the server gets asked again for an area that it draws at the moment, or has no map of
const DRAWING_PAUSE = 4.0
const MISSING_PAUSE = 300.0

signal changed

# Sprites by their level and place, with the least recently shown first
var pictures = { }
# Lists of [ name, kind, population, latitude, longitude ] by area
var places = { }
# Time of the next question by area
var pauses = { }
var drawing_areas = { }
var requests = [ ]
var reference = Vector2.ZERO

func _ready():
	DirAccess.make_dir_recursive_absolute(FOLDER)
	for i in range(DOWNLOADS):
		var request = HTTPRequest.new()
		request.timeout = 30.0
		request.request_completed.connect(finish_download.bind(request))
		add_child(request)
		requests.append({ node = request, key = null })

static func area_of(key: Vector3i) -> Vector2i:
	return Vector2i(key.y, key.z)/(1 << (max(key.x, AREA_ZOOM)-AREA_ZOOM))

static func file_of(key: Vector3i) -> String:
	return FOLDER.path_join("%d_%d_%d.png" % [ key.x, key.y, key.z ] if key.x != TOWNS else "%d_%d.json" % [ key.y, key.z ])

static func url_of(key: Vector3i) -> String:
	return osm.map_server.path_join("map/%d/%d/%d.png" % [ key.x, key.y, key.z ] if key.x != TOWNS else "map/%d/%d/%d.json" % [ AREA_ZOOM, key.y, key.z ])

# Width of a picture in the scene
static func width_of(level: int) -> float:
	return osm.TILE_SIZE*(1 << (osm.ZOOM-level))

# Another city moves the scene to another place
func set_reference(next: Vector2):
	if next == reference:
		return
	reference = next
	for key in pictures:
		place_picture(key)

func place_picture(key: Vector3i):
	pictures[key].position = osm.TILE_SIZE*(Vector2(key.y, key.z)*(1 << (osm.ZOOM-key.x))-reference)

# Loads what a rectangle of the scene needs. Call this again and again while the large map is open
func show_view(view: Rect2, units_per_pixel: float):
	var now = Time.get_ticks_msec()
	var level = LEVELS[-1]
	for candidate in LEVELS:
		if width_of(candidate)/PICTURE_PIXELS < MAX_STRETCH*units_per_pixel:
			level = candidate
			break
	var wanted = [ ]
	for key in find_pictures(AREA_ZOOM, view):
		if !places.has(area_of(key)):
			wanted.append(Vector3i(TOWNS, key.y, key.z))
	var visible_keys = find_pictures(AREA_ZOOM, view)+(find_pictures(level, view) if level != AREA_ZOOM else [ ])
	for key in visible_keys:
		if pictures.has(key):
			# Moves to the end
			var picture = pictures[key]
			pictures.erase(key)
			pictures[key] = picture
		else:
			wanted.append(key)
	for key in wanted:
		var file = file_of(key)
		if FileAccess.file_exists(file) and add_file(key):
			# One picture takes a moment
			if key.x != TOWNS:
				break
			continue
		var area = area_of(key)
		if osm.map_server == "" or now < pauses.get(area, 0) or requests.any(func(request): return request.key == key):
			continue
		for request in requests:
			if request.key == null:
				request.key = key
				if request.node.request(url_of(key), http.HEADERS) != OK:
					request.key = null
					pauses[area] = now+int(1000*MISSING_PAUSE)
				break
	var others = pictures.keys().filter(func(key): return !visible_keys.has(key))
	for key in others.slice(0, max(0, others.size()-KEPT_PICTURES)):
		pictures[key].queue_free()
		pictures.erase(key)

func find_places(level: int, view: Rect2) -> Array:
	var width = width_of(level)
	var origin = reference*osm.TILE_SIZE
	var from = Vector2i(((view.position+origin)/width).floor()).maxi(0)
	var to = Vector2i(((view.end+origin)/width).floor()).mini((1 << level)-1)
	var result = [ ]
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			result.append(Vector2i(x, y))
	return result

# Returns the pictures of a level from the middle of the view to its edge
func find_pictures(level: int, view: Rect2) -> Array:
	var middle = (view.get_center()+reference*osm.TILE_SIZE)/width_of(level)-0.5*Vector2.ONE
	var found = find_places(level, view)
	found.sort_custom(func(a, b): return middle.distance_squared_to(a) < middle.distance_squared_to(b))
	return found.map(func(place): return Vector3i(level, place.x, place.y))

# Returns false for damaged files, which get downloaded again
func add_file(key: Vector3i) -> bool:
	var file = file_of(key)
	# Old pictures stay in use without a server
	if osm.map_server != "" and Time.get_unix_time_from_system()-FileAccess.get_modified_time(file) > MAX_AGE_HOURS*3600.0:
		DirAccess.remove_absolute(file)
		return false
	var data = FileAccess.get_file_as_bytes(file)
	if key.x == TOWNS:
		var list = JSON.parse_string(data.get_string_from_utf8())
		if list is Array:
			places[area_of(key)] = list.filter(func(place): return place is Array and place.size() == 5)
			changed.emit()
			return true
	else:
		var image = Image.new()
		if image.load_png_from_buffer(data) == OK:
			image.generate_mipmaps()
			var picture = Sprite2D.new()
			picture.texture = ImageTexture.create_from_image(image)
			picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			picture.centered = false
			picture.scale = width_of(key.x)/PICTURE_PIXELS*Vector2.ONE
			picture.z_index = LEVELS.find(key.x)
			pictures[key] = picture
			place_picture(key)
			add_child(picture)
			changed.emit()
			return true
	DirAccess.remove_absolute(file)
	return false

func finish_download(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, node: HTTPRequest):
	var request = requests.filter(func(other): return other.node == node)[0]
	var key = request.key
	request.key = null
	var area = area_of(key)
	drawing_areas.erase(area)
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		var file = FileAccess.open(file_of(key), FileAccess.WRITE)
		if file != null:
			file.store_buffer(body)
			file.close()
	else:
		var is_drawing = code == 503 and body.get_string_from_utf8().contains("drawing")
		if is_drawing:
			drawing_areas[area] = true
		pauses[area] = Time.get_ticks_msec()+int(1000*(DRAWING_PAUSE if is_drawing else MISSING_PAUSE))
		changed.emit()

# Tells whether the server draws a part of the view at the moment
func is_drawing(view: Rect2) -> bool:
	return find_places(AREA_ZOOM, view).any(func(area): return drawing_areas.has(area))

func _exit_tree():
	for request in requests:
		request.node.cancel_request()
