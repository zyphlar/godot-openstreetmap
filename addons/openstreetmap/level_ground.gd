extends RefCounted

# Levels the sea, airfields and stations, because elevation pictures show waves and bumps there. Terrain asks for the ground in views, and view 0 is the tile with all of its neighbors
# Views 1 to 4 only use the four maps around a corner. Everything that neighbors solve together has to use those

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Areas = preload("res://addons/openstreetmap/areas.gd")
const Airfields = preload("res://addons/openstreetmap/airfields.gd")
const Platforms = preload("res://addons/openstreetmap/platforms.gd")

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
# Meters beside a platform that get level, and from there to the natural ground
const STATION_SPACE = 14.0
const STATION_FADE = 32.0
# Streets on an embankment stay this far away from platforms, in meters
const STATION_CORE = 6.0
# Elevation pictures show roofs and viaducts as hills, and the ground of a station lies lower than most of them
const STATION_SHARE = 0.3
# Platforms above a river or on a slope with more meters than this leave the ground alone
const STATION_BUMPS = 20.0

var size : float
var scale : float
# Heights of a tile in meters from its offset, without any changes
var raw : Callable
# The sea and the pavement of every known tile by its offset
var cells = { }
var views = { }
var stations = { }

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
		cell.platforms = { }
		cell.rivers = { }
		for way in map.ways.values():
			if way.refs.size() > 1 and Platforms.is_platform(way.tags):
				cell.platforms[way.id] = PackedVector2Array(way.refs.map(func(ref): return map.nodes[ref]+size*Vector2(offset)))
			if way.refs.size() > 1 and way.tags.get("waterway", "") in [ "river", "canal", "stream" ] and way.tags.get("tunnel", "no") == "no":
				cell.rivers[way.id] = PackedVector2Array(way.refs.map(func(ref): return map.nodes[ref]+size*Vector2(offset)))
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
	if !(offset in _offsets(view)):
		return raw.call(offset)
	return _level_stations(_level_fields(offset, view), offset, view)

func _level_fields(offset: Vector2i, view: int) -> PackedFloat32Array:
	var heights = raw.call(offset)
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

# Returns the level height of the station around a place in meters, and how much it counts from 0 to 1
func find_station(p: Vector2, view: int) -> Array:
	if !stations.has(view):
		stations[view] = _find_stations(view)
	var reach = STATION_SPACE*scale
	for station in stations[view]:
		if !station.box.grow(reach).has_point(p):
			continue
		var distance = _distance_to_station(p, station, reach)
		if distance < reach:
			return [ station.height, 1.0-smoothstep(STATION_CORE*scale, reach, distance) ]
	return [ 0.0, 0.0 ]

static func _distance_to_station(p: Vector2, station: Dictionary, reach: float) -> float:
	var distance = INF
	for platform in station.platforms:
		if platform.box.grow(min(distance, reach)).has_point(p):
			distance = min(distance, _distance_to(p, platform.points))
	return distance

# Every station gets a single height
func _level_stations(heights: PackedFloat32Array, offset: Vector2i, view: int) -> PackedFloat32Array:
	if !stations.has(view):
		stations[view] = _find_stations(view)
	var reach = (STATION_SPACE+STATION_FADE)*scale
	var rect = Rect2(size*Vector2(offset), size*Vector2.ONE).grow(0.01)
	var near = stations[view].filter(func(station): return station.box.grow(reach).intersects(rect))
	if near.is_empty():
		return heights
	heights = heights.duplicate()
	var count = roundi(sqrt(heights.size()))
	for row in range(count):
		for column in range(count):
			var p = size*Vector2(offset)+size/(count-1)*Vector2(column, row)
			for station in near:
				if !station.box.grow(reach).has_point(p):
					continue
				var distance = _distance_to_station(p, station, reach)
				if distance < reach:
					heights[row*count+column] = lerpf(station.height, heights[row*count+column], smoothstep(STATION_SPACE*scale, reach, distance))
	return heights

static func _distance_to(p: Vector2, points: PackedVector2Array) -> float:
	if points.size() > 3 and points[0] == points[-1] and Geometry2D.is_point_in_polygon(p, points):
		return 0.0
	var result = INF
	for i in range(1, points.size()):
		result = min(result, p.distance_to(Geometry2D.get_closest_point_to_segment(p, points[i-1], points[i])))
	return result

# Lists the stations that a view knows, with a height in meters for each. The natural heights are the same for every view
func _find_stations(view: int) -> Array:
	var found = { }
	var rivers = { }
	for offset in _offsets(view):
		if cells.has(offset):
			found.merge(cells[offset].platforms)
			rivers.merge(cells[offset].rivers)
	var result = [ ]
	for group in Elevation.group_platforms(found, Elevation.STATION_GAP*scale):
		var heights = [ ]
		var is_wet = false
		for platform in group.platforms:
			is_wet = is_wet or rivers.values().any(func(river): return _crosses(river, platform.points))
			for i in range(1, platform.points.size()):
				var steps = maxi(1, ceili(platform.points[i-1].distance_to(platform.points[i])/(10.0*scale)))
				for j in range(steps):
					var p = platform.points[i-1].lerp(platform.points[i], float(j)/steps)
					var offset = Vector2i((p/size).floor())
					is_wet = is_wet or _is_sea(p, view)
					heights.append(_sample_block(raw.call(offset), p/size-Vector2(offset)))
		heights.sort()
		if !is_wet and heights[-1-heights.size()/20]-heights[heights.size()/20] < STATION_BUMPS:
			group.height = heights[int(STATION_SHARE*heights.size())]
			result.append(group)
	return result

static func _crosses(line: PackedVector2Array, points: PackedVector2Array) -> bool:
	for i in range(1, line.size()):
		for j in range(1, points.size()):
			if Geometry2D.segment_intersects_segment(line[i-1], line[i], points[j-1], points[j]) != null:
				return true
	return false

static func _sample_block(heights: PackedFloat32Array, share: Vector2) -> float:
	var count = roundi(sqrt(heights.size()))
	var p = (share*(count-1)).clamp(Vector2.ZERO, (count-1.001)*Vector2.ONE)
	var i = int(p.y)*count+int(p.x)
	return lerpf(lerpf(heights[i], heights[i+1], fmod(p.x, 1.0)), lerpf(heights[i+count], heights[i+count+1], fmod(p.x, 1.0)), fmod(p.y, 1.0))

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
