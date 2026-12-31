extends RefCounted

# Treads on top of the smooth slopes that people walk on where a way is mapped as steps

const Network = preload("res://addons/openstreetmap/road_network.gd")

# These are in meters
const RISE = 0.16
const SAMPLE = 0.1
# Treads reach this far down into the slope
const DEPTH = 0.12
const STONE = Color(0.7, 0.69, 0.66)
const EDGE = Color(0.45, 0.44, 0.42)
const EDGE_WIDTH = 0.05

# Adds the treads of all steps in a tile to some shapes.gd
static func add(shapes, network: Dictionary, terrain, size: float):
	for piece in network.pieces:
		if piece.get("is_steps", false):
			_add_flight(shapes, piece, terrain, network.scale, Rect2(0, 0, size, size))
	shapes.frame = Transform3D.IDENTITY

static func _add_flight(shapes, piece: Dictionary, terrain, scale: float, rect: Rect2):
	if piece.is_raised and !piece.has("grounds"):
		return
	var from = piece.start_cut
	var to = piece.length-piece.end_cut
	var count = ceili((to-from)/(SAMPLE*scale))
	if count < 2:
		return
	var start = _place_at(piece, from, terrain)
	for i in range(1, count+1):
		var end = _place_at(piece, lerp(from, to, float(i)/count), terrain)
		if abs(end.y-start.y) < RISE*scale:
			continue
		var way = Vector3(end.x-start.x, 0, end.z-start.z)
		var middle = 0.5*(start+end)
		var at = lerp(from, to, (i-0.5)/count)
		if way.length() > 0.02*scale and rect.has_point(Vector2(middle.x, middle.z)) and Network.is_visible_at(piece, at):
			_add_tread(shapes, start, end, way, Network.edge_at(piece, at, piece.lanes.size())-Network.edge_at(piece, at, 0), scale)
		start = end

static func _place_at(piece: Dictionary, s: float, terrain) -> Vector3:
	var p = Network.point_at(piece, s, 0.5*(Network.edge_at(piece, s, 0)+Network.edge_at(piece, s, piece.lanes.size())))
	var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
	var t = clamp((s-piece.s[i])/(piece.s[i+1]-piece.s[i]), 0.0, 1.0)
	return Vector3(p.x, lerp(Network.height_above_sea(piece, i, terrain), Network.height_above_sea(piece, i+1, terrain), t) if piece.is_raised else terrain.ground_at(p)+lerp(piece.heights[i], piece.heights[i+1], t), p.y)

static func _add_tread(shapes, start: Vector3, end: Vector3, way: Vector3, width: float, scale: float):
	var upward = way.normalized()*signf(end.y-start.y)
	var top = max(start.y, end.y)
	var height = abs(end.y-start.y)+DEPTH*scale
	var middle = Vector3(0.5*(start.x+end.x), top-0.5*height, 0.5*(start.z+end.z))
	shapes.frame = Transform3D(Basis.looking_at(upward), middle)
	shapes.color = STONE
	shapes.add_box(Vector3.ZERO, Vector3(width, height, way.length()+0.02*scale))
	# A dark edge shows where every step begins
	shapes.color = EDGE
	shapes.add_box(Vector3(0, 0.5*height, 0.5*way.length()-0.5*EDGE_WIDTH*scale), Vector3(width, 0.01*scale, EDGE_WIDTH*scale))
