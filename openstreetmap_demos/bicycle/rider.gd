extends Node3D

# Seats the figure of the player on a bicycle or a bench. Add it to the model of the bicycle, which looks towards -Z, and call pose in every frame

const Human = preload("res://openstreetmap_demos/person/human.tscn")
const Models = preload("res://addons/openstreetmap/traffic_models.gd")

const SIZE = 0.3
# Places of the joints beside the places on the bicycle, in meters
const HIP_HEIGHT = 0.11
const ANKLE = Vector3(0, 0.09, 0.09)
const WRIST = Vector3(0, 0.05, 0.1)
const FOOT_DISTANCE = 0.1
# How far each part of the back leans ahead, and the head looks up again
const BACK = { "Hips": 0.35, "Spine": 0.6, "Spine1": 0.75, "Spine2": 0.8, "Neck": 0.55, "Head": 0.1 }
const FINGER_CURL = 0.75

var skeleton = null
# Change this for people who sit upright
var back = BACK
# Rest places and directions of the bones, and what pose worked out for them
var rests = { }
var places = { }
var turns = { }

func _init():
	var human = Human.instantiate()
	human.scale = SIZE*Vector3.ONE
	# The figure looks towards +X without an animation
	human.rotation.y = 0.5*PI
	add_child(human)
	skeleton = human.get_node("Human Armature")
	skeleton.get_node("AnimationPlayer").stop()
	var frame = human.transform*skeleton.transform
	for i in range(skeleton.get_bone_count()):
		rests[skeleton.get_bone_name(i)] = frame*skeleton.get_bone_global_rest(i)

# Pass the places of the seat, and of both pedals and grips with the left one first
func pose(seat: Vector3, pedals: Array, grips: Array):
	var middle = 0.5*(rests.LeftUpLeg.origin+rests.RightUpLeg.origin)
	turn_bone("Hips", seat+Vector3(0, HIP_HEIGHT, 0)+rests.Hips.origin-middle, Basis(Vector3.RIGHT, -back.Hips))
	for bone in back:
		if bone != "Hips":
			follow(bone, parent_of(bone), Basis(Vector3.RIGHT, -back[bone]))
	for i in range(2):
		var side = [ "Left", "Right" ][i]
		var across = Vector3([ -1.0, 1.0 ][i], 0, 0)
		follow(side+"UpLeg", "Hips")
		bend(side+"UpLeg", side+"Leg", side+"Foot", pedals[i]+ANKLE, Vector3(0, 0.3, -1)+0.1*across)
		follow(side+"Foot", side+"Leg", Basis(Vector3.RIGHT, -0.15))
		follow(side+"Shoulder", "Spine2")
		follow(side+"Arm", side+"Shoulder")
		bend(side+"Arm", side+"ForeArm", side+"Hand", grips[i]+WRIST, Vector3(0, -0.6, 0.3)+0.7*across)
		follow(side+"Hand", side+"ForeArm", aim(Basis.IDENTITY, rests[side+"HandIndex1"].origin-rests[side+"Hand"].origin, grips[i]-places[side+"Hand"]))
		var curl = turns[side+"Hand"]
		for finger in range(1, 4):
			curl = Basis(Vector3.RIGHT, -FINGER_CURL)*curl
			follow(side+"HandIndex%d" % finger, side+"Hand" if finger == 1 else side+"HandIndex%d" % (finger-1), curl)
	var origin = (get_child(0).transform*skeleton.transform).affine_inverse()
	for i in range(skeleton.get_bone_count()):
		var bone = skeleton.get_bone_name(i)
		if turns.has(bone):
			skeleton.set_bone_global_pose(i, origin*Transform3D(turns[bone]*rests[bone].basis, places[bone]))

func parent_of(bone: String) -> String:
	return skeleton.get_bone_name(skeleton.get_bone_parent(skeleton.find_bone(bone)))

# Every turn starts from the figure that stands straight
func turn_bone(bone: String, place: Vector3, turn: Basis):
	places[bone] = place
	turns[bone] = turn

# Puts a bone at the end of the one that carries it, and it turns with that one when it has no turn of its own
func follow(bone: String, parent: String, turn = null):
	turn_bone(bone, places[parent]+turns[parent]*(rests[bone].origin-rests[parent].origin), turns[parent] if turn == null else turn)

# Turns a direction to another one on the shortest way
static func aim(turn: Basis, rest: Vector3, wanted: Vector3) -> Basis:
	var from = (turn*rest).normalized()
	return Basis(Quaternion(from, wanted.normalized()))*turn

# Bends a knee or an elbow towards a direction, and the limb reaches as close to the goal as it can
func bend(upper: String, lower: String, end: String, goal: Vector3, direction: Vector3):
	var first = rests[lower].origin-rests[upper].origin
	var second = rests[end].origin-rests[lower].origin
	var way = goal-places[upper]
	var distance = clamp(way.length(), abs(first.length()-second.length())+0.01, first.length()+second.length()-0.004)
	var along = way.normalized()
	var out = (direction-direction.dot(along)*along).normalized()
	var share = (first.length_squared()-second.length_squared()+distance*distance)/(2.0*distance)
	var joint = places[upper]+share*along+sqrt(max(first.length_squared()-share*share, 0.0))*out
	turns[upper] = aim(turns[upper], first, joint-places[upper])
	follow(lower, upper)
	turns[lower] = aim(turns[lower], second, places[upper]+distance*along-joint)
	places[end] = places[lower]+turns[lower]*second
