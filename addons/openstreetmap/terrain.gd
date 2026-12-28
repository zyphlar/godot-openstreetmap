extends RefCounted

# Knows how high the ground is around one tile. The converter makes one of these for every tile, and stores its grid in the tile
# Everything else keeps its height above the ground, and drape adds the ground at the end

# Elevation pictures cover this many tiles in each direction, and every pixel becomes one cell of the grid
const ZOOM = 14
const TILES = 4
const CELLS = 64
const PIXELS = TILES*CELLS
# Roads flatten the ground to this distance beside them, in meters
const SHOULDER = 1.5
const BLEND = 9.0
# Roads fade out at borders that they don't cross, because the neighbor doesn't know them
const BORDER = 14.0
const HALF_ROOT = 0.70710678

var place : Vector2i
var size : float
# Returns the units per meter at a row of tiles, which may lie between two of them
var get_scale : Callable
var grid = PackedFloat32Array()
var blocks = { }

func _init(new_place: Vector2i, new_size: float, new_scale: Callable):
	place = new_place
	size = new_size
	get_scale = new_scale

static var pictures = { }
static var smooth_blocks = { }
static var lock = Mutex.new()
const MAX_PICTURES = 24
const MAX_BLOCKS = 100

# Pictures that weren't stored when a tile needed them
static var missing = { }

static func take_missing() -> Array:
	lock.lock()
	var result = missing.keys()
	missing = { }
	lock.unlock()
	return result

# Call this after new pictures arrived
static func forget():
	lock.lock()
	pictures.clear()
	smooth_blocks.clear()
	missing.clear()
	lock.unlock()

static func picture_name(x: int, y: int) -> String:
	return "%d_%d_%d.png" % [ ZOOM, x, y ]

static func picture_file(x: int, y: int) -> String:
	return "user://tiles3d/dem/"+picture_name(x, y)

# Tiles need the ground this many tiles around them, because bridges get their height from both ends
const REACH = 4

static func missing_pictures(x: int, y: int) -> Array:
	var result = { }
	for i in [ -REACH, 0, REACH ]:
		for j in [ -REACH, 0, REACH ]:
			var place = Vector2i(floori(float(x+i)/TILES), floori(float(y+j)/TILES))
			if !FileAccess.file_exists(picture_file(place.x, place.y)):
				result[place] = true
	return result.keys()

# Returns the elevation picture as raw bytes, or null where it isn't stored
static func load_picture(x: int, y: int):
	var file = picture_file(x, y)
	var image = Image.new()
	if !FileAccess.file_exists(file) or image.load_png_from_buffer(FileAccess.get_file_as_bytes(file)) != OK or image.get_size() != PIXELS*Vector2i.ONE:
		return null
	image.convert(Image.FORMAT_RGB8)
	return image.get_data()

# Returns meters above the sea, and the pictures also know its floor
static func pixel_height(picture: PackedByteArray, x: int, y: int) -> float:
	var i = 3*(y*PIXELS+x)
	return picture[i]*256.0+picture[i+1]+picture[i+2]/256.0-32768.0

static func _picture(x: int, y: int):
	var key = Vector2i(x, y)
	if !pictures.has(key):
		pictures[key] = load_picture(x, y)
		if pictures.size() > MAX_PICTURES:
			pictures.erase(pictures.keys()[0])
	return pictures[key]

# Returns the smooth heights of a tile in meters, with one more row and column than it has cells
static func _smooth_block(tile: Vector2i) -> PackedFloat32Array:
	lock.lock()
	if !smooth_blocks.has(tile):
		smooth_blocks[tile] = _make_block(tile)
		if smooth_blocks.size() > MAX_BLOCKS:
			smooth_blocks.erase(smooth_blocks.keys()[0])
	var result = smooth_blocks[tile]
	lock.unlock()
	return result

static func _make_block(tile: Vector2i) -> PackedFloat32Array:
	# Corners of the cells lie between four pixels, and sixteen of them make a smooth height
	var width = CELLS+4
	var raw = PackedFloat32Array()
	for row in range(width):
		var py = tile.y*CELLS+row-2
		for column in range(width):
			var px = tile.x*CELLS+column-2
			var picture = _picture(floori(float(px)/PIXELS), floori(float(py)/PIXELS))
			if picture == null:
				missing[Vector2i(floori(float(px)/PIXELS), floori(float(py)/PIXELS))] = true
				raw.append(0.0)
				continue
			raw.append(max(0.0, pixel_height(picture, posmod(px, PIXELS), posmod(py, PIXELS))))
	var rows = PackedFloat32Array()
	for row in range(width):
		for column in range(CELLS+1):
			var i = row*width+column
			rows.append(0.125*(raw[i]+raw[i+3])+0.375*(raw[i+1]+raw[i+2]))
	var result = PackedFloat32Array()
	var wide = CELLS+1
	for row in range(wide):
		for column in range(wide):
			var i = row*wide+column
			result.append(0.125*(rows[i]+rows[i+3*wide])+0.375*(rows[i+wide]+rows[i+2*wide]))
	return result

# Returns the smooth heights of a tile in units. The scale changes with every row, and neighbors agree at their border
func _block(offset: Vector2i) -> PackedFloat32Array:
	if !blocks.has(offset):
		var heights = _smooth_block(place+offset).duplicate()
		var i = 0
		for row in range(CELLS+1):
			var scale = get_scale.call(place.y+offset.y+float(row)/CELLS)
			for column in range(CELLS+1):
				heights[i] *= scale
				i += 1
		blocks[offset] = heights
	return blocks[offset]

# Returns the height of the ground before roads change it, for any place in units from the corner of this tile
func smooth_at(p: Vector2) -> float:
	var offset = Vector2i((p/size).floor())
	return sample(_block(offset), p-size*Vector2(offset), size)

func lowest() -> float:
	return 0.0 if grid.is_empty() else Array(grid).min()

func highest() -> float:
	return 0.0 if grid.is_empty() else Array(grid).max()

func ground_at(p: Vector2) -> float:
	return sample(grid, p, size)

# Lists the borders that a road crosses, as left, top, right and bottom
func _crossed_sides(points: Array) -> Array:
	var result = [ false, false, false, false ]
	for i in range(points.size()-1):
		for axis in range(2):
			for end in range(2):
				var a = points[i][axis]-end*size
				var b = points[i+1][axis]-end*size
				if (a > 0) != (b > 0):
					var along = lerpf(points[i][1-axis], points[i+1][1-axis], a/(a-b))
					if along >= 0 and along <= size:
						result[axis+2*end] = true
	return result

# Tells how much a road may change a corner of the grid. Both neighbors get the same answer on the border between them
func _presence(sides: Array, column: int, row: int, reach: float) -> float:
	var distances = [ column, row, CELLS-column, CELLS-row ]
	# Four tiles share a corner, and some of them may not know the road
	if distances.count(0) > 1:
		return 0.0
	var is_on_border = distances.has(0)
	var result = 1.0
	for i in range(4):
		if !sides[i] or (is_on_border and distances[i] != 0):
			result *= smoothstep(0.0, reach, distances[i]*size/CELLS)
	return result

# Makes the grid of this tile, and flattens it across roads. Roads are dictionaries with points and half of their width
func flatten(roads: Array, scale: float):
	var smooth = _block(Vector2i.ZERO)
	var cell = size/CELLS
	var wide = CELLS+1
	var best = PackedFloat32Array()
	var totals = PackedFloat32Array()
	var sums = PackedFloat32Array()
	for list in [ best, totals, sums ]:
		list.resize(wide*wide)
	for road in roads:
		# The next corner of the grid also has to be level, or the ground would cut into the edge of the road
		var inner = road.reach+SHOULDER*scale+0.5*cell
		var outer = inner+BLEND*scale
		var sides = _crossed_sides(road.points)
		for i in range(road.points.size()-1):
			var a = road.points[i]
			var b = road.points[i+1]
			var from = ((a.min(b)-outer*Vector2.ONE)/cell).ceil().max(Vector2.ZERO)
			var to = ((a.max(b)+outer*Vector2.ONE)/cell).floor().min(CELLS*Vector2.ONE)
			var along = b-a
			var length = max(along.length_squared(), 0.0001)
			for row in range(int(from.y), int(to.y)+1):
				for column in range(int(from.x), int(to.x)+1):
					var p = cell*Vector2(column, row)
					var closest = a+clamp((p-a).dot(along)/length, 0.0, 1.0)*along
					var distance = p.distance_to(closest)
					if distance >= outer:
						continue
					var weight = (1.0-smoothstep(inner, outer, distance))*_presence(sides, column, row, BORDER*scale)
					var index = row*wide+column
					# Close to its middle a road wins over all others beside it
					var share = weight*weight/(0.02+pow(distance/inner, 4))
					best[index] = max(best[index], weight)
					totals[index] += share
					sums[index] += share*smooth_at(closest)
	grid = smooth.duplicate()
	for i in range(grid.size()):
		if totals[i] > 0:
			grid[i] = lerpf(smooth[i], sums[i]/totals[i], best[i])

# Returns the height of a grid at a place in its tile. Every cell consists of two triangles, and the ground has the same ones
static func sample(heights: PackedFloat32Array, p: Vector2, tile_size: float) -> float:
	if heights.is_empty():
		return 0.0
	var x = clampf(p.x*CELLS/tile_size, 0.0, CELLS)
	var y = clampf(p.y*CELLS/tile_size, 0.0, CELLS)
	var column = mini(int(x), CELLS-1)
	var row = mini(int(y), CELLS-1)
	x -= column
	y -= row
	var i = row*(CELLS+1)+column
	var a = heights[i]
	var d = heights[i+CELLS+2]
	if x >= y:
		var b = heights[i+1]
		return a+x*(b-a)+y*(d-b)
	var c = heights[i+CELLS+1]
	return a+y*(c-a)+x*(d-c)

static func normal_at(heights: PackedFloat32Array, p: Vector2, tile_size: float) -> Vector3:
	if heights.is_empty():
		return Vector3.UP
	var reach = 0.75*tile_size/CELLS
	var across = Vector2(reach, 0.0)
	var down = Vector2(0.0, reach)
	return Vector3(sample(heights, p-across, tile_size)-sample(heights, p+across, tile_size), 2.0*reach, sample(heights, p-down, tile_size)-sample(heights, p+down, tile_size)).normalized()

# Returns the ground of a tile as triangles, with a height for every corner
static func ground_faces(heights: PackedFloat32Array, tile_size: float) -> PackedVector3Array:
	var result = PackedVector3Array()
	result.resize(6*CELLS*CELLS)
	var cell = tile_size/CELLS
	var next = 0
	for row in range(CELLS):
		for column in range(CELLS):
			var i = row*(CELLS+1)+column
			var a = Vector3(cell*column, heights[i], cell*row)
			var b = Vector3(cell*(column+1), heights[i+1], cell*row)
			var c = Vector3(cell*column, heights[i+CELLS+1], cell*(row+1))
			var d = Vector3(cell*(column+1), heights[i+CELLS+2], cell*(row+1))
			for p in [ a, b, d, a, d, c ]:
				result[next] = p
				next += 1
	return result

# Adds the ground below every corner
static func raise(points: PackedVector3Array, heights: PackedFloat32Array, tile_size: float) -> PackedVector3Array:
	if heights.is_empty():
		return points
	for i in range(points.size()):
		var p = points[i]
		p.y += sample(heights, Vector2(p.x, p.z), tile_size)
		points[i] = p
	return points

# One normal for every corner of the grid
var normals = PackedVector3Array()

func _update_normals():
	normals.clear()
	var wide = CELLS+1
	var cell = size/CELLS
	for row in range(wide):
		for column in range(wide):
			var i = row*wide+column
			var left = i-1 if column > 0 else i
			var right = i+1 if column < CELLS else i
			var up = i-wide if row > 0 else i
			var down = i+wide if row < CELLS else i
			normals.append(Vector3((grid[left]-grid[right])/(right-left), cell, (grid[up]-grid[down])*wide/(down-up)).normalized())

# Returns the normal at the closest corner of the grid
func normal_near(p: Vector2) -> Vector3:
	if normals.is_empty():
		_update_normals()
	return normals[clampi(roundi(p.y*CELLS/size), 0, CELLS)*(CELLS+1)+clampi(roundi(p.x*CELLS/size), 0, CELLS)]

# How drape treats a triangle. Stiff ones only move up, and a mirrored one is the other side of the triangle two places before it
enum { BENDS, STIFF, MIRRORED }

# Lays the triangles of a surface on the ground and cuts them wherever the ground bends, and all of them bend without a list of kinds.
# Every triangle needs a single color and a single UV2, and upright ones also a single UV
func drape(arrays: Array, kinds = PackedByteArray()) -> Array:
	var points : PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if grid.is_empty() or points.is_empty():
		return arrays
	if normals.is_empty():
		_update_normals()
	var old_normals : PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var old_uvs = arrays[Mesh.ARRAY_TEX_UV]
	var has_uvs = old_uvs != null and !old_uvs.is_empty()
	var out = PackedVector3Array()
	var uvs = PackedVector2Array()
	# Lists the old corner that every new one takes its normal, color and UV2 from
	var sources = PackedInt32Array()
	var factor = CELLS/size
	kinds.resize(points.size()/3+2)
	for i in range(0, points.size(), 3):
		var kind = kinds[i/3]
		if kind == MIRRORED:
			continue
		var a = points[i]
		var b = points[i+1]
		var c = points[i+2]
		var pa = factor*Vector2(a.x, a.z)
		var pb = factor*Vector2(b.x, b.z)
		var pc = factor*Vector2(c.x, c.z)
		var low = pa.min(pb).min(pc)
		var high = pa.max(pb).max(pc)
		var is_mirrored = kinds[i/3+2] == MIRRORED
		var is_whole = kind == STIFF or high.x <= 0 or high.y <= 0 or low.x >= CELLS or low.y >= CELLS
		if !is_whole:
			var cell = (low+0.001*Vector2.ONE).floor()
			if high.x < cell.x+1.001 and high.y < cell.y+1.001:
				var shift = cell.x-cell.y
				var side_a = pa.x-pa.y-shift
				var side_b = pb.x-pb.y-shift
				var side_c = pc.x-pc.y-shift
				is_whole = min(side_a, side_b, side_c) > -0.001 or max(side_a, side_b, side_c) < 0.001
		if is_whole:
			out.append(a)
			out.append(b)
			out.append(c)
			sources.append(i)
			sources.append(i+1)
			sources.append(i+2)
			if has_uvs:
				uvs.append(old_uvs[i])
				uvs.append(old_uvs[i+1])
				uvs.append(old_uvs[i+2])
			if is_mirrored:
				for j in [ i, i+2, i+1 ]:
					out.append(points[j])
					sources.append(j)
					if has_uvs:
						uvs.append(old_uvs[j])
			continue
		var side_1 = pb-pa
		var side_2 = pc-pa
		var area = side_1.cross(side_2)
		var is_upright = absf(area) < 0.000001
		for piece in _cut(PackedVector3Array([ Vector3(pa.x, pa.y, a.y), Vector3(pb.x, pb.y, b.y), Vector3(pc.x, pc.y, c.y) ]), low, high):
			var corners = PackedVector3Array()
			var corner_uvs = PackedVector2Array()
			for p in piece:
				corners.append(Vector3(p.x/factor, p.z, p.y/factor))
				if has_uvs:
					var along = Vector2(p.x, p.y)-pa
					var v = 0.0 if is_upright else along.cross(side_2)/area
					var w = 0.0 if is_upright else side_1.cross(along)/area
					corner_uvs.append(old_uvs[i]+v*(old_uvs[i+1]-old_uvs[i])+w*(old_uvs[i+2]-old_uvs[i]))
			for j in range(2, corners.size()):
				out.append(corners[0])
				out.append(corners[j-1])
				out.append(corners[j])
				sources.append(i)
				sources.append(i)
				sources.append(i)
				if has_uvs:
					uvs.append(corner_uvs[0])
					uvs.append(corner_uvs[j-1])
					uvs.append(corner_uvs[j])
				if is_mirrored:
					out.append(corners[0])
					out.append(corners[j])
					out.append(corners[j-1])
					sources.append(i)
					sources.append(i)
					sources.append(i)
					if has_uvs:
						uvs.append(corner_uvs[0])
						uvs.append(corner_uvs[j])
						uvs.append(corner_uvs[j-1])
	var new_normals = PackedVector3Array()
	new_normals.resize(out.size())
	for i in range(out.size()):
		var p = out[i]
		var x = clampf(p.x*factor, 0.0, CELLS)
		var y = clampf(p.z*factor, 0.0, CELLS)
		var column = mini(int(x), CELLS-1)
		var row = mini(int(y), CELLS-1)
		x -= column
		y -= row
		var index = row*(CELLS+1)+column
		var beside = index+1 if x >= y else index+CELLS+1
		var long = maxf(x, y)
		var short = minf(x, y)
		p.y += grid[index]*(1.0-long)+grid[beside]*(long-short)+grid[index+CELLS+2]*short
		out[i] = p
		var source = sources[i]
		var normal = old_normals[source]
		if normal.y > 0.99 and kinds[source/3] != STIFF:
			normal = normals[index]*(1.0-long)+normals[beside]*(long-short)+normals[index+CELLS+2]*short
		new_normals[i] = normal
	var result = arrays.duplicate()
	result[Mesh.ARRAY_VERTEX] = out
	result[Mesh.ARRAY_NORMAL] = new_normals
	if has_uvs:
		result[Mesh.ARRAY_TEX_UV] = uvs
	for channel in [ Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV2 ]:
		var old = arrays[channel]
		if old != null and !old.is_empty():
			var new = old.duplicate()
			new.resize(sources.size())
			for i in range(sources.size()):
				new[i] = old[sources[i]]
			result[channel] = new
	return result

# Cuts a polygon along the lines of the grid. Its corners have their place in cells as x and y, and their height as z
static func _cut(polygon: PackedVector3Array, low: Vector2, high: Vector2) -> Array:
	var result = [ ]
	var last_column = clampi(ceili(high.x-0.001)-1, 0, CELLS-1)
	for column in range(clampi(floori(low.x+0.001), 0, CELLS-1), last_column+1):
		var strip = polygon
		if column < last_column:
			strip = Geometry3D.clip_polygon(polygon, Plane(1, 0, 0, column+1))
			polygon = Geometry3D.clip_polygon(polygon, Plane(-1, 0, 0, -column-1))
		if strip.size() < 3:
			continue
		var top = INF
		var bottom = -INF
		for p in strip:
			top = minf(top, p.y)
			bottom = maxf(bottom, p.y)
		var last_row = clampi(ceili(bottom-0.001)-1, 0, CELLS-1)
		for row in range(clampi(floori(top+0.001), 0, CELLS-1), last_row+1):
			var part = strip
			if row < last_row:
				part = Geometry3D.clip_polygon(strip, Plane(0, 1, 0, row+1))
				strip = Geometry3D.clip_polygon(strip, Plane(0, -1, 0, -row-1))
			if part.size() < 3:
				continue
			var distance = (column-row)*HALF_ROOT
			for side in [ 1, -1 ]:
				var piece = Geometry3D.clip_polygon(part, Plane(side*HALF_ROOT, -side*HALF_ROOT, 0, side*distance))
				if piece.size() > 2:
					result.append(piece)
	return result
