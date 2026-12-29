extends SceneTree

# Run this with godot --headless --path . -s asset_scripts/make_distant_trees.gd after changing a tree, and it writes the simple meshes for the distance and for phones

const FOLDER = "res://openstreetmap_demos/car/objects/foliage/"
const TREES = [ "tree_maple", "tree_oak" ]
# Share of the leaves that stay, how much larger they get, and if branches and curved leaves stay
const LEVELS = { "near": [ 0.18, 1.9, true ], "far": [ 0.09, 2.5, false ] }
const COLUMN_SIDES = 4

func _initialize():
	for tree in TREES:
		var scene = load(FOLDER+tree+".tscn").instantiate()
		var instance = scene.find_children("*", "MeshInstance3D", true, false)[0]
		# The results stand upright on their own, and don't need the transform of the scene
		var arrays = range(2).map(func(i): return transformed(instance.mesh.surface_get_arrays(i), instance.transform))
		scene.free()
		for level in LEVELS:
			var result = ArrayMesh.new()
			if LEVELS[level][2]:
				add_trunk(result, arrays[0])
			else:
				add_column(result, arrays[0][Mesh.ARRAY_VERTEX])
			add_leaves(result, arrays[1], LEVELS[level][0], LEVELS[level][1], !LEVELS[level][2])
			ResourceSaver.save(result, FOLDER+tree+"_"+level+".res", ResourceSaver.FLAG_COMPRESS)
			print(tree, " ", level, " ", range(2).map(func(i): return result.surface_get_arrays(i)[Mesh.ARRAY_INDEX].size()/3), " triangles")
	quit()

func transformed(arrays: Array, transform: Transform3D) -> Array:
	arrays[Mesh.ARRAY_VERTEX] = transform*arrays[Mesh.ARRAY_VERTEX]
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(Array(arrays[Mesh.ARRAY_NORMAL]).map(func(normal): return (transform.basis*normal).normalized()))
	return arrays

# Keeps the vertices that the triangles use, and only what the materials need
func add_surface(result: ArrayMesh, arrays: Array, indexes: PackedInt32Array, points: PackedVector3Array):
	var numbers = { }
	var order = [ ]
	var used = PackedInt32Array()
	for index in indexes:
		if !numbers.has(index):
			numbers[index] = order.size()
			order.append(index)
		used.append(numbers[index])
	var kept = [ ]
	kept.resize(Mesh.ARRAY_MAX)
	kept[Mesh.ARRAY_VERTEX] = PackedVector3Array(order.map(func(i): return points[i]))
	kept[Mesh.ARRAY_NORMAL] = PackedVector3Array(order.map(func(i): return arrays[Mesh.ARRAY_NORMAL][i]))
	kept[Mesh.ARRAY_TEX_UV] = PackedVector2Array(order.map(func(i): return arrays[Mesh.ARRAY_TEX_UV][i]))
	kept[Mesh.ARRAY_INDEX] = used
	var tool = SurfaceTool.new()
	tool.create_from_arrays(kept)
	tool.generate_tangents()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tool.commit_to_arrays())

func add_trunk(result: ArrayMesh, arrays: Array):
	var tool = SurfaceTool.new()
	tool.create_from_arrays(arrays)
	add_surface(result, arrays, tool.generate_lod(1000.0, 3), arrays[Mesh.ARRAY_VERTEX])

# Stands for the trunk without its branches
func add_column(result: ArrayMesh, points: PackedVector3Array):
	var foot = Array(points).filter(func(p): return p.y < 0.5)
	var middle = foot.reduce(func(sum, p): return sum+p, Vector3.ZERO)/foot.size()
	var radius = foot.map(func(p): return Vector2(p.x-middle.x, p.z-middle.z).length()).reduce(func(sum, value): return sum+value, 0.0)/foot.size()
	var height = 0.6*Array(points).map(func(p): return p.y).max()
	var tool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(COLUMN_SIDES+1):
		var side = Vector3.RIGHT.rotated(Vector3.UP, TAU*i/COLUMN_SIDES)
		for top in [ 0, 1 ]:
			tool.set_normal(side)
			tool.set_uv(Vector2(float(i)/COLUMN_SIDES, 1.0-3.0*top))
			tool.add_vertex(Vector3(middle.x*(1-top), top*height, middle.z*(1-top))+radius*(1.0-0.7*top)*side)
	for i in range(COLUMN_SIDES):
		for index in [ 0, 1, 2, 2, 1, 3 ]:
			tool.add_index(2*i+index)
	tool.generate_tangents()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tool.commit_to_arrays())

# Leaves are small cards that share no points with each other
func add_leaves(result: ArrayMesh, arrays: Array, share: float, growth: float, is_flat: bool):
	var points = arrays[Mesh.ARRAY_VERTEX].duplicate()
	var cards = find_cards(points, arrays[Mesh.ARRAY_INDEX])
	var random = RandomNumberGenerator.new()
	random.seed = 1
	var indexes = PackedInt32Array()
	var sum = 0.0
	for card in cards:
		# Spreads the ones that stay evenly over the list
		sum += share
		if sum < 1.0:
			continue
		sum -= 1.0
		var corners = { }
		for index in card:
			corners[index] = true
		var middle = Vector3.ZERO
		for index in corners:
			middle += points[index]/corners.size()
		for index in corners:
			points[index] = middle+growth*(points[index]-middle)
		indexes.append_array(flat_card(corners.keys(), arrays[Mesh.ARRAY_TEX_UV]) if is_flat else card)
	add_surface(result, arrays, indexes, points)

# Two triangles between the points that show the corners of the picture
func flat_card(corners: Array, uvs: PackedVector2Array) -> PackedInt32Array:
	var box = Rect2(uvs[corners[0]], Vector2.ZERO)
	for index in corners:
		box = box.expand(uvs[index])
	var result = [ ]
	for corner in [ Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1) ]:
		var place = box.position+corner*box.size
		result.append(corners.reduce(func(a, b): return b if uvs[b].distance_squared_to(place) < uvs[a].distance_squared_to(place) else a))
	return PackedInt32Array([ result[0], result[1], result[2], result[0], result[2], result[3] ])

func find_cards(points: PackedVector3Array, indexes: PackedInt32Array) -> Array:
	var parents = { }
	var find = func(key):
		while parents[key] != key:
			key = parents[key]
		return key
	for i in range(0, indexes.size(), 3):
		var keys = range(3).map(func(j): return points[indexes[i+j]].snappedf(0.0001))
		for key in keys:
			if !parents.has(key):
				parents[key] = key
		for key in keys:
			parents[find.call(key)] = find.call(keys[0])
	var cards = { }
	for i in range(0, indexes.size(), 3):
		var key = find.call(points[indexes[i]].snappedf(0.0001))
		if !cards.has(key):
			cards[key] = PackedInt32Array()
		cards[key].append_array(indexes.slice(i, i+3))
	print(cards.size(), " leaves with ", indexes.size()/3, " triangles")
	return cards.values()
