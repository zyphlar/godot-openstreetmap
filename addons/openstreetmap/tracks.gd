extends MeshInstance3D

# Draws railway tracks, which are flush with the surface where they run on a road

@export var material : Material

const Network = preload("res://addons/openstreetmap/road_network.gd")

const GRAVEL = Color(0.42, 0.4, 0.38, 0.0)
const STEEL = Color(0.5, 0.48, 0.46, 1.0)
const GROOVE = Color(0.09, 0.09, 0.09, 1.0)
const BEAM = Color(0.62, 0.61, 0.59, 0.0)

# These are in meters
const GAUGE = 1.435
const GAUGES = { "narrow_gauge": 1.0 }
const BED_WIDTH = 3.2
const RAIL_WIDTH = 0.08
const RAIL_HEIGHT = 0.15
# Monorails ride on a single beam
const BEAM_WIDTH = 0.8
# These are in scene units, and roads.gd has the layers of the roads
const BED_LAYER = 0.02
const STREET_LAYER = 0.056

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var network = data.road_network
	var is_stiff = PackedByteArray()
	for track in network.tracks:
		add_track(surface, track, network.scale, is_stiff)
	var arrays = surface.commit_to_arrays()
	var result = ArrayMesh.new()
	if arrays[Mesh.ARRAY_VERTEX] != null and !arrays[Mesh.ARRAY_VERTEX].is_empty():
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data.terrain.drape(arrays, is_stiff))
		result.surface_set_material(0, material)
	return result

static func add_track(surface, track, scale: float, is_stiff: PackedByteArray):
	var half = 0.5*scale*(GAUGES.get(track.kind, GAUGE)+RAIL_WIDTH)
	for i in range(track.visible.size()):
		if track.visible[i] == 0:
			continue
		var is_street = track.embedded[i] == 1
		var is_bridge = track.is_raised and !Network.is_low(track, i)
		var is_beam = track.kind == "monorail"
		for triangle in range(6 if is_beam else 8 if is_street else 14):
			is_stiff.append(int(is_bridge))
		if is_beam:
			add_rail(surface, track, i, 0.0, 0.5*BEAM_WIDTH*scale, BED_LAYER+RAIL_HEIGHT*scale, BEAM, scale)
			continue
		if !is_street:
			add_strip(surface, track, i, -0.5*BED_WIDTH*scale, 0.5*BED_WIDTH*scale, BED_LAYER, GRAVEL, scale)
		for side in [ -1, 1 ]:
			var middle = side*half
			var wide = 0.5*RAIL_WIDTH*scale
			if is_street:
				# The groove for the wheels is on the inner side
				add_strip(surface, track, i, middle-2.2*wide, middle+2.2*wide, STREET_LAYER-0.002, GROOVE, scale)
				add_strip(surface, track, i, middle-wide, middle+wide, STREET_LAYER, STEEL, scale)
				continue
			add_rail(surface, track, i, middle, wide, BED_LAYER+RAIL_HEIGHT*scale, STEEL, scale)

static func add_rail(surface, track, i: int, middle: float, wide: float, top: float, color: Color, scale: float):
	add_strip(surface, track, i, middle-wide, middle+wide, top, color, scale)
	for edge in [ middle-wide, middle+wide ]:
		var outside = track.offsets[i].normalized()*(1.0 if edge > middle else -1.0)
		add_quad(surface, [ point(track, i, edge, BED_LAYER, i), point(track, i+1, edge, BED_LAYER, i), point(track, i+1, edge, top, i), point(track, i, edge, top, i) ], [ Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO ], 0.0, color.darkened(0.35), Vector3(outside.x, 0, outside.y))

static func point(track, i: int, offset: float, layer: float, segment: int) -> Vector3:
	var place = track.positions[i]+offset*track.offsets[i]
	return Vector3(place.x, track.heights[i]+layer+Network.slant_at(track, segment, i-segment, place), place.y)

static func add_strip(surface, track, i: int, from: float, to: float, layer: float, color: Color, scale: float):
	var uvs = [ ]
	for corner in [ [ i, from ], [ i, to ], [ i+1, to ], [ i+1, from ] ]:
		uvs.append(Vector2(corner[1], track.s[corner[0]])/scale)
	add_quad(surface, [ point(track, i, from, layer, i), point(track, i, to, layer, i), point(track, i+1, to, layer, i), point(track, i+1, from, layer, i) ], uvs, layer if layer < 0.1 else 0.0, color, Vector3.UP)

static func add_quad(surface, corners: Array, uvs: Array, layer: float, color: Color, normal: Vector3):
	var is_flipped = (corners[1]-corners[0]).cross(corners[2]-corners[0]).dot(normal) > 0
	for i in [ 0, 2, 1, 0, 3, 2 ] if is_flipped else [ 0, 1, 2, 0, 2, 3 ]:
		surface.set_color(color)
		surface.set_normal(normal)
		surface.set_uv(uvs[i])
		surface.set_uv2(Vector2(layer, 0))
		surface.add_vertex(corners[i])
