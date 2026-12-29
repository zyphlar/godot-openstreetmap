extends RefCounted

# Levels the sea and airfields, because elevation pictures show waves and bumps there. Terrain asks for the ground in views, and view 0 is the tile with all of its neighbors
# Views 1 to 4 only use the four maps around a corner. Everything that neighbors solve together has to use those

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Areas = preload("res://addons/openstreetmap/areas.gd")
const Airfields = preload("res://addons/openstreetmap/airfields.gd")

# The coarse grid covers three tiles in each direction with this many steps in each of them
const STEPS = 16
const WIDE = 3*STEPS+1
# Steps around a shore that show how wrong the pictures are there. Real cliffs hardly change
const SHORE_REACH = 4
# Steps to average airfields over. Together with FADE this has to stay below the size of a tile
const FIELD_REACH = 8
# Meters beside the pavement that get level, and the most meters from there to the natural ground
const APRON = 40.0
const FADE = 100.0
const NUDGE = 0.01

var size : float
var scale : float
# Heights of a tile in meters from its offset, without any changes
var raw : Callable
# The sea and the pavement of every known tile by its offset
var cells = { }
var views = { }

# Pass the maps of the tile and its neighbors by their offset
func _init(maps: Dictionary, new_size: float, new_scale: float, new_raw: Callable):
	size = new_size
	scale = new_scale
	raw = new_raw
	var rect = Rect2(Vector2.ZERO, size*Vector2.ONE)
	for offset in maps:
		var map = maps[offset]
		var cell = Areas.sea_areas(map.ways, map.nodes, rect, map.is_sea)
		cell.lines = [ ]
		cell.aprons = [ ]
		for way in map.ways.values():
			var kind = way.tags.get("aeroway", "")
			if way.refs.size() < 2 or !(kind == "apron" or Airfields.PAVED.has(kind)):
				continue
			var points = PackedVector2Array(way.refs.map(func(ref): return map.nodes[ref]+size*Vector2(offset)))
			if way.refs[0] == way.refs[-1] and points.size() > 3:
				cell.aprons.append(points)
			var half = 0.0 if kind == "apron" else 0.5*scale*Airfields.width_of(way.tags)
			for i in range(points.size()-1):
				cell.lines.append([ points[i], points[i+1], half ])
		cells[offset] = cell

# Tells which maps a view uses, as part of the key for what neighbors share
func key_of(view: int) -> Array:
	return _offsets(view).map(func(offset): return cells.has(offset))

static func _offsets(view: int) -> Array:
	if view == 0:
		return Elevation.CELLS
	var corner = Elevation.CORNERS[view-1]
	return [ Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i.ZERO ].map(func(offset): return corner+offset)

# Returns the level heights of a tile in meters, or the natural ones when nothing changes there
func block(offset: Vector2i, view: int) -> PackedFloat32Array:
	var heights = raw.call(offset)
	if !(offset in _offsets(view)):
		return heights
	if !views.has(view):
		views[view] = _make_view(view)
	var fields = views[view]
	if fields.is_empty() or !_is_changed(fields, offset):
		return heights
	heights = heights.duplicate()
	var count = roundi(sqrt(heights.size()))
	var cell_count = count-1
	for row in range(count):
		for column in range(count):
			var i = row*count+column
			var x = float(column)*STEPS/cell_count+(offset.x+1)*STEPS
			var y = float(row)*STEPS/cell_count+(offset.y+1)*STEPS
			if _is_sea(size*Vector2(offset)+size/cell_count*Vector2(column, row), view):
				heights[i] = 0.0
				continue
			var height = maxf(0.0, heights[i]-_sample(fields.errors, x, y))
			heights[i] = lerpf(height, _sample(fields.level, x, y), _sample(fields.weights, x, y))
	return heights

static func _is_changed(fields: Dictionary, offset: Vector2i) -> bool:
	for row in range((offset.y+1)*STEPS, (offset.y+2)*STEPS+1):
		for column in range((offset.x+1)*STEPS, (offset.x+2)*STEPS+1):
			var i = row*WIDE+column
			if fields.sea[i] > 0.0 or fields.errors[i] > 0.0 or fields.weights[i] > 0.0:
				return true
	return false

# Points on a border belong to the tile on their right and below, and all tiles agree on that
func _is_sea(p: Vector2, view: int) -> bool:
	p += NUDGE*Vector2.ONE
	var offset = Vector2i((p/size).floor())
	if !cells.has(offset) or !(offset in _offsets(view)):
		return false
	var cell = cells[offset]
	p -= size*Vector2(offset)
	return cell.water.any(func(ring): return Geometry2D.is_point_in_polygon(p, ring)) and !cell.islands.any(func(ring): return Geometry2D.is_point_in_polygon(p, ring))

# Returns nothing for places without a sea or an airfield
func _make_view(view: int) -> Dictionary:
	var known = _offsets(view).filter(func(offset): return cells.has(offset))
	if !known.any(func(offset): return !cells[offset].water.is_empty() or !cells[offset].lines.is_empty()):
		return { }
	var heights = PackedFloat32Array()
	var sea = PackedFloat32Array()
	var blocks = { }
	for row in range(WIDE):
		for column in range(WIDE):
			var offset = Vector2i(mini(column/STEPS, 2)-1, mini(row/STEPS, 2)-1)
			if !blocks.has(offset):
				blocks[offset] = raw.call(offset)
			var count = roundi(sqrt(blocks[offset].size()))
			var step = (count-1)/STEPS
			heights.append(blocks[offset][(row-(offset.y+1)*STEPS)*step*count+(column-(offset.x+1)*STEPS)*step])
			sea.append(1.0 if _is_sea(size*(Vector2(column, row)/STEPS-Vector2.ONE), view) else 0.0)
	# Shores get lower by the height that the pictures give the sea beside them
	var errors = _average(heights, sea, SHORE_REACH)
	for i in range(errors.size()):
		heights[i] = 0.0 if sea[i] > 0.0 else maxf(0.0, heights[i]-errors[i])
	var weights = _pavement_weights(known)
	var shares = PackedFloat32Array()
	for i in range(weights.size()):
		shares.append(0.0 if sea[i] > 0.0 else weights[i]*weights[i])
	var level = _average(heights, shares, FIELD_REACH, false)
	return { sea = sea, errors = errors, weights = weights, level = level }

func _pavement_weights(known: Array) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	result.resize(WIDE*WIDE)
	var step = size/STEPS
	var fade = minf(FADE*scale, 0.35*size)
	for offset in known:
		for line in cells[offset].lines:
			var inner = line[2]+minf(APRON*scale, 0.1*size)
			var box = Rect2(line[0], Vector2.ZERO).expand(line[1]).grow(inner+fade)
			for row in range(maxi(0, ceili(box.position.y/step)+STEPS), mini(WIDE-1, floori(box.end.y/step)+STEPS)+1):
				for column in range(maxi(0, ceili(box.position.x/step)+STEPS), mini(WIDE-1, floori(box.end.x/step)+STEPS)+1):
					var p = step*Vector2(column-STEPS, row-STEPS)
					var i = row*WIDE+column
					result[i] = maxf(result[i], 1.0-smoothstep(inner, inner+fade, p.distance_to(Geometry2D.get_closest_point_to_segment(p, line[0], line[1]))))
		for ring in cells[offset].aprons:
			for row in range(WIDE):
				for column in range(WIDE):
					if result[row*WIDE+column] < 1.0 and Geometry2D.is_point_in_polygon(step*Vector2(column-STEPS, row-STEPS), ring):
						result[row*WIDE+column] = 1.0
	return result

# Returns the average of the heights that have a share around every point. It fades out where few of them do unless is_faded is false
static func _average(heights: PackedFloat32Array, shares: PackedFloat32Array, reach: int, is_faded: bool = true) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	result.resize(heights.size())
	if shares.count(0.0) == shares.size():
		return result
	var kernel = range(-reach, reach+1).map(func(i): return exp(-4.5*i*i/float((reach+1)*(reach+1))))
	var sums = heights.duplicate()
	for i in range(sums.size()):
		sums[i] *= shares[i]
	var totals = shares
	for direction in [ 1, WIDE ]:
		sums = _blur(sums, kernel, direction)
		totals = _blur(totals, kernel, direction)
	var all = kernel.reduce(func(sum, value): return sum+value)
	for i in range(result.size()):
		if totals[i] > 0.000001:
			result[i] = sums[i]/totals[i]*(smoothstep(0.0, 0.35, totals[i]/(all*all)) if is_faded else 1.0)
	return result

static func _blur(values: PackedFloat32Array, kernel: Array, direction: int) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	result.resize(values.size())
	var reach = kernel.size()/2
	for i in range(values.size()):
		if values[i] == 0.0:
			continue
		var place = i%WIDE if direction == 1 else i/WIDE
		for j in range(maxi(-reach, -place), mini(reach, WIDE-1-place)+1):
			result[i+j*direction] += values[i]*kernel[j+reach]
	return result

static func _sample(values: PackedFloat32Array, x: float, y: float) -> float:
	var column = mini(int(x), WIDE-2)
	var row = mini(int(y), WIDE-2)
	var i = row*WIDE+column
	return lerpf(lerpf(values[i], values[i+1], x-column), lerpf(values[i+WIDE], values[i+WIDE+1], x-column), y-row)
