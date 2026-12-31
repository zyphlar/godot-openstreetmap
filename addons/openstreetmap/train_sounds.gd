extends Node

# Plays the engine, wheels and horn of a train. Call play_train in every frame

const Engines = preload("res://addons/openstreetmap/sounds/train_engine.wav")
const Wheels = preload("res://addons/openstreetmap/sounds/train_wheels.wav")
const Horn = preload("res://addons/openstreetmap/sounds/train_horn.wav")

# Turn this down for quieter trains, or to -80 for silence
@export var volume_db : float = -13.0
# Wheels are at full volume from this speed on, in meters per second
const FULL_SPEED = 25.0
# Set this to a distance in scene units before the node enters the scene, and the sounds fade with the way to the camera
var reach = 0.0

var engine = null
var wheels = null
var horn = null
var throttle = 0.0
var blowing = 0.0

func _ready():
	engine = add_player(Engines)
	wheels = add_player(Wheels)
	horn = add_player(Horn)

func add_player(stream: AudioStream):
	var player = AudioStreamPlayer3D.new() if reach > 0 else AudioStreamPlayer.new()
	if reach > 0:
		player.max_distance = reach
		player.unit_size = 0.1*reach
	player.stream = stream
	player.volume_db = -80.0
	add_child(player)
	player.play()
	player.stream_paused = true
	return player

# Takes meters per second, the throttle from 0 to 1, whether the engine runs, and whether the horn blows
func play_train(speed: float, new_throttle: float, is_running: bool, has_horn: bool):
	if engine == null:
		return
	var delta = get_process_delta_time()
	throttle = move_toward(throttle, new_throttle, 0.8*delta)
	blowing = move_toward(blowing, float(has_horn), 9.0*delta)
	var pace = clamp(abs(speed)/FULL_SPEED, 0.0, 1.0)
	play(engine, 0.75+0.35*throttle+0.2*pace, 0.35+0.4*throttle if is_running else 0.0)
	play(wheels, 0.6+0.5*pace, 0.8*pow(pace, 0.7))
	play(horn, 1.0, 0.75*blowing)

# Takes the place of the closest wheels, and the place of the locomotive for its engine and horn
func move_to(wheels_place: Vector3, engine_place: Vector3):
	wheels.position = wheels_place
	for player in [ engine, horn ]:
		player.position = engine_place

func play(player, pitch: float, volume: float):
	player.stream_paused = volume < 0.001
	player.pitch_scale = pitch
	player.volume_db = volume_db+linear_to_db(max(volume, 0.0001))
