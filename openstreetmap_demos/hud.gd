extends Control

# Shows a needle that points north for the camera, and the real speed of the car or player when the scene has one

const COMPASS_RADIUS = 28.0
# The size of the needle as parts of the radius
const NEEDLE_LENGTH = 0.74
const NEEDLE_WIDTH = 0.27
const NORTH_COLOR = Color(0.9, 0.16, 0.13)
const SOUTH_COLOR = Color(0.95, 0.95, 0.93)
const BACKGROUND = Color(0.08, 0.12, 0.15, 0.55)

func _process(_delta):
	queue_redraw()

func _draw():
	var font = get_theme_default_font()
	draw_compass()
	var body = find_body()
	if body != null:
		draw_speed(font, get_speed(body))
		if body.has_method("get_notice"):
			draw_notice(font, body.get_notice())

# North is at zero degrees and east at 90
func get_heading() -> float:
	var camera = get_viewport().get_camera_3d()
	if camera == null:
		return 0.0
	var ahead = -camera.global_basis.z
	if Vector2(ahead.x, ahead.z).length() < 0.1:
		# The top of the screen shows the direction when the camera looks straight down
		ahead = camera.global_basis.y
	return fposmod(rad_to_deg(atan2(ahead.x, -ahead.z)), 360.0)

func find_body():
	var scene = get_tree().current_scene
	return scene.get_node("Driver").body if scene != null and scene.has_node("Driver") else null

# Returns meters per second, because the size of a meter on the map depends on the latitude
func get_speed(body) -> float:
	var velocity = body.linear_velocity if "linear_velocity" in body else body.velocity
	var map = get_tree().current_scene.get_node("Map")
	var tile = map.reference_position+Vector2(body.position.x, body.position.z)/osm.TILE_SIZE
	return Vector2(velocity.x, velocity.z).length()*cos(deg_to_rad(osm.tile2pos(tile.x, tile.y).y))

# The red end of the needle points north
func draw_compass():
	draw_set_transform(Vector2(0.5*size.x, 6+COMPASS_RADIUS), -deg_to_rad(get_heading()))
	draw_circle(Vector2.ZERO, COMPASS_RADIUS, Color(BACKGROUND, 0.75), true, -1.0, true)
	var side = Vector2(NEEDLE_WIDTH*COMPASS_RADIUS, 0)
	for end in [ [ Vector2(0, -NEEDLE_LENGTH*COMPASS_RADIUS), NORTH_COLOR ], [ Vector2(0, NEEDLE_LENGTH*COMPASS_RADIUS), SOUTH_COLOR ] ]:
		# The darker half makes the needle look folded
		draw_colored_polygon(PackedVector2Array([ -side, end[0], Vector2.ZERO ]), end[1])
		draw_colored_polygon(PackedVector2Array([ side, end[0], Vector2.ZERO ]), end[1].darkened(0.25))
	draw_set_transform(Vector2.ZERO)

# Shows lines of text below the compass
func draw_notice(font: Font, lines: Array):
	if lines.is_empty():
		return
	var width = min(24.0+lines.map(func(line): return font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x).max(), size.x-8.0)
	var corner = Vector2(0.5*(size.x-width), 14+2*COMPASS_RADIUS)
	draw_rect(Rect2(corner, Vector2(width, 8+24*lines.size())), BACKGROUND)
	for i in range(lines.size()):
		draw_string(font, corner+Vector2(12, 24+24*i), lines[i], HORIZONTAL_ALIGNMENT_CENTER, width-24, 18)

func draw_speed(font: Font, speed: float):
	# The buttons of the touch controls need the corner
	var corner = Vector2(0.5*size.x-75 if owner.is_phone_layout else 8.0, size.y-(68 if size.x >= 700 else 96))
	draw_rect(Rect2(corner, Vector2(150, 60)), BACKGROUND)
	draw_string(font, corner+Vector2(8, 34), str(roundi(speed*2.23694)), HORIZONTAL_ALIGNMENT_RIGHT, 70, 32)
	draw_string(font, corner+Vector2(86, 34), "mph", HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
	draw_string(font, corner+Vector2(8, 53), str(roundi(speed*3.6)), HORIZONTAL_ALIGNMENT_RIGHT, 70, 15, Color(1, 1, 1, 0.75))
	draw_string(font, corner+Vector2(86, 53), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.75))
