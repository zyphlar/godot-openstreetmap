extends Node3D

# Draws all trees of a tile from scenes with one mesh and one collision shape each, and lists the simple meshes in the same order

@export var scenes : Array[PackedScene] = []
# Phones and browsers show these close to the center
@export var near_meshes : Array[Mesh] = []
@export var far_meshes : Array[Mesh] = []

const NEAR_DISTANCE = 60.0
# The center moves this far before other trees get details
const STEP = 6.0
const HEIGHT = 40.0

# The meshes, transforms and shapes of every scene, which all tiles share
static var models = { }

var trees = [ ]
var near = [ ]
var far = [ ]
var body = null
var last_center = Vector2.INF

func _ready():
	for i in range(scenes.size()):
		if !models.has(scenes[i]):
			models[scenes[i]] = load_model(i)
		trees.append([ ])
		near.append(add_group(models[scenes[i]].near, GeometryInstance3D.SHADOW_CASTING_SETTING_ON))
		far.append(add_group(models[scenes[i]].far, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF))

func load_model(i: int) -> Dictionary:
	var scene = scenes[i].instantiate()
	var instance = scene.find_children("*", "MeshInstance3D", true, false)[0]
	var collision = scene.find_children("*", "CollisionShape3D", true, false)[0]
	var is_simple = OS.has_feature("web") or OS.has_feature("mobile")
	var model = {
		near = with_materials(near_meshes[i] if is_simple else instance.mesh, instance), far = with_materials(far_meshes[i], instance),
		# The simple meshes already stand upright
		near_transform = Transform3D.IDENTITY if is_simple else instance.transform,
		shape = collision.shape, shape_transform = collision.transform,
	}
	scene.free()
	return model

# Changes the mesh itself, because copies of meshes are empty in browsers
static func with_materials(mesh: Mesh, instance: MeshInstance3D) -> Mesh:
	for i in range(mesh.get_surface_count()):
		mesh.surface_set_material(i, instance.get_active_material(i))
	return mesh

func add_group(mesh: Mesh, shadows: int) -> MultiMeshInstance3D:
	var group = MultiMeshInstance3D.new()
	group.multimesh = MultiMesh.new()
	group.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	group.multimesh.mesh = mesh
	group.cast_shadow = shadows
	group.custom_aabb = AABB(Vector3.ZERO, Vector3(osm.TILE_SIZE, HEIGHT, osm.TILE_SIZE)).grow(10.0)
	add_child(group)
	return group

func clear():
	if body != null:
		body.queue_free()
		body = null
	for i in range(trees.size()):
		trees[i] = [ ]
		place_trees(near[i].multimesh, [ ])
		place_trees(far[i].multimesh, [ ])

# Hands over all places at once, because the first change of a single one waits for the graphics card
static func place_trees(group: MultiMesh, places: Array):
	# Groups only grow, because the engine still blends the places of a group after it lost them
	if places.size() > group.instance_count:
		group.instance_count = places.size()
	group.visible_instance_count = places.size()
	if places.is_empty():
		return
	var buffer = PackedFloat32Array()
	for t in places:
		buffer.append_array([ t.basis.x.x, t.basis.y.x, t.basis.z.x, t.origin.x, t.basis.x.y, t.basis.y.y, t.basis.z.y, t.origin.y, t.basis.x.z, t.basis.y.z, t.basis.z.z, t.origin.z ])
	buffer.resize(12*group.instance_count)
	# Trees change their order in the group, and would slide between the places of others for a frame
	group.set_buffer_interpolated(buffer, buffer)

func update_data(data):
	clear()
	for group in near+far:
		group.custom_aabb = AABB(Vector3(0, data.terrain.lowest(), 0), Vector3(osm.TILE_SIZE, HEIGHT+data.terrain.highest()-data.terrain.lowest(), osm.TILE_SIZE)).grow(10.0)
	if data.trees.is_empty() or scenes.is_empty():
		return
	body = StaticBody3D.new()
	for p in data.trees:
		var i = int(p.x+p.y)%scenes.size()
		var place = Transform3D(Basis(Vector3.UP, (p.x+p.y)*TAU), Vector3(p.x, data.terrain.ground_at(p), p.y))
		trees[i].append({ position = p, place = place, is_near = false })
		var id = body.create_shape_owner(body)
		body.shape_owner_set_transform(id, place*models[scenes[i]].shape_transform)
		body.shape_owner_add_shape(id, models[scenes[i]].shape)
	add_child(body)
	for i in range(trees.size()):
		place_trees(far[i].multimesh, trees[i].map(func(tree): return tree.place))
	var center = last_center
	last_center = Vector2.INF
	if center != Vector2.INF:
		set_center(center)

# The map calls this with the center in every frame
func set_center(p: Vector2):
	if p.distance_squared_to(last_center) < STEP*STEP:
		return
	last_center = p
	for i in range(trees.size()):
		var is_changed = false
		for tree in trees[i]:
			var is_near = tree.position.distance_squared_to(p) < NEAR_DISTANCE*NEAR_DISTANCE
			is_changed = is_changed or is_near != tree.is_near
			tree.is_near = is_near
		if is_changed:
			place_trees(near[i].multimesh, trees[i].filter(func(tree): return tree.is_near).map(func(tree): return tree.place*models[scenes[i]].near_transform))
			place_trees(far[i].multimesh, trees[i].filter(func(tree): return !tree.is_near).map(func(tree): return tree.place))
