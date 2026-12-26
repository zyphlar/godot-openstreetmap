extends Control

# Shows which way the camera looks, and the real speed of the car or player when the scene has one

const COMPASS_SIZE = Vector2(360, 40)
const VISIBLE_DEGREES = 120.0
const DIRECTIONS = [ "N", "NE", "E", "SE", "S", "SW", "W", "NW" ]
# The compass moves below the other controls when the window is narrower than this
const WIDE_WINDOW = 1020
const WIDE_PHONE = 680
const BACKGROUND = Color(0.08, 0.12, 0.15, 0.55)

func _process(_delta):
	queue_redraw()

func _draw():
	var font = get_theme_default_font()
	draw_compass(font)
	var body = find_body()
	if body != null:
		draw_speed(font, get_speed(body))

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
	for body_name in [ "Car", "Player" ]:
		if scene != null and scene.has_node(body_name):
			return scene.get_node(body_name)
	return null

# Returns meters per second, because the size of a meter on the map depends on the latitude
func get_speed(body) -> float:
	var velocity = body.linear_velocity if body is RigidBody3D else body.velocity
	var map = get_tree().current_scene.get_node("Map")
	var tile = map.reference_position+Vector2(body.position.x, body.position.z)/osm.TILE_SIZE
	return Vector2(velocity.x, velocity.z).length()*cos(deg_to_rad(osm.tile2pos(tile.x, tile.y).y))

func draw_compass(font: Font):
	var heading = get_heading()
	var left = 0.5*(size.x-COMPASS_SIZE.x)
	var center = 0.5*size.x
	var is_phone = owner.is_phone_layout
	draw_set_transform(Vector2(0, 0 if size.x >= (WIDE_PHONE if is_phone else WIDE_WINDOW) else 112))
	draw_rect(Rect2(Vector2(left, 4), COMPASS_SIZE), BACKGROUND)
	for degrees in range(0, 360, 15):
		var offset = wrapf(degrees-heading, -180.0, 180.0)
		if abs(offset) > 0.5*VISIBLE_DEGREES-4:
			continue
		var x = center+offset*COMPASS_SIZE.x/VISIBLE_DEGREES
		var color = Color(1, 1, 1, 1.0-1.2*abs(offset)/VISIBLE_DEGREES)
		if degrees % 45 == 0:
			draw_string(font, Vector2(x-20, 24), DIRECTIONS[degrees/45], HORIZONTAL_ALIGNMENT_CENTER, 40, 18, Color(1, 0.45, 0.35, color.a) if degrees == 0 else color)
		draw_line(Vector2(x, 44), Vector2(x, 34 if degrees % 45 == 0 else 38), color, 2.0)
	draw_colored_polygon(PackedVector2Array([ Vector2(center-6, 46), Vector2(center, 38), Vector2(center+6, 46) ]), Color(1, 0.8, 0.2))
	draw_string(font, Vector2(center-40, 62), "%d°" % (roundi(heading) % 360), HORIZONTAL_ALIGNMENT_CENTER, 80, 14)
	draw_set_transform(Vector2.ZERO)

func draw_speed(font: Font, speed: float):
	# The buttons of the touch controls need the corner
	var corner = Vector2(0.5*size.x-75 if owner.is_phone_layout else 8.0, size.y-(68 if size.x >= 700 else 96))
	draw_rect(Rect2(corner, Vector2(150, 60)), BACKGROUND)
	draw_string(font, corner+Vector2(8, 34), str(roundi(speed*2.23694)), HORIZONTAL_ALIGNMENT_RIGHT, 70, 32)
	draw_string(font, corner+Vector2(86, 34), "mph", HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
	draw_string(font, corner+Vector2(8, 53), str(roundi(speed*3.6)), HORIZONTAL_ALIGNMENT_RIGHT, 70, 15, Color(1, 1, 1, 0.75))
	draw_string(font, corner+Vector2(86, 53), "km/h", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.75))
