@tool
extends Node2D

const WILD_GRASS = Color(0, 1, 0)
const LAWN = Color(0, 0.85, 0)

var data = null : set = set_data

func _ready():
	queue_redraw()

func set_data(d):
	data = d
	queue_redraw()

func _draw():
	var empty_vec2_array = PackedVector2Array()
	var viewport_size = get_parent().size
	scale = Vector2(viewport_size.x/osm.TILE_SIZE, viewport_size.y/osm.TILE_SIZE)
	draw_rect(Rect2(0, 0, osm.TILE_SIZE, osm.TILE_SIZE), Color(0, 0, 0))
	if data == null:
		return
	# Details such as grass blades only grow where the color matches exactly
	for grass in [ [ "grass", LAWN ], [ "wild_grass", WILD_GRASS ] ]:
		for g in data.get(grass[0], [ ]):
			draw_colored_polygon(g, grass[1], empty_vec2_array, null) # Careful: antialiasing 
	if data.has("water"):
		for w in data.water:
			draw_colored_polygon(w, Color(0, 0, 1), empty_vec2_array, null) # Careful: antialiasing 
	if data.has("buildings"):
		for g in data.buildings:
			if g.bottom > 1.0:
				continue
			for piece in g.pieces:
				draw_colored_polygon(piece, Color(0, 0, 0), empty_vec2_array, null) # Careful: antialiasing
	if data.has("road_network"):
		for lot in data.road_network.lots:
			for piece in lot.pieces:
				draw_colored_polygon(piece, Color(1, 0, 0), empty_vec2_array, null)
	if data.has("roads"):
		for r in data.roads:
			# Stays inside the road mesh to keep blurry splatmap edges out of sight
			var width = max(0.5, 0.5*r.width-1)
			for i in range(r.points.size()):
				if i > 0:
					draw_line(r.points[i-1], r.points[i], Color(1, 0, 0), 2*width)
				draw_circle(r.points[i], width, Color(1, 0, 0))
