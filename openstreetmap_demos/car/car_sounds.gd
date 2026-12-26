extends Node

# Plays the engine, tires and wind of its parent vehicle, louder and higher the faster it goes

const IDLE_RPM = 850.0
const SHIFT_UP_RPM = 2700.0
# Added to the shift point under full throttle
const SHIFT_UP_EXTRA = 900.0
const SHIFT_DOWN_RPM = 1450.0
# Engine turns per minute for every meter per second, one number per gear
const GEARS = [ 330.0, 190.0, 128.0, 92.0, 70.0 ]
# These match the engine speeds that make_sounds.py uses
const LOW_RPM = 1200.0
const HIGH_RPM = 3200.0
# Tires and wind are at full volume from this speed on, in meters per second
const FULL_ROAD_SPEED = 38.0

# Turn this down for a quieter car, or to -80 for silence
@export var volume_db : float = -13.0

var rpm = IDLE_RPM
var gear = 0
var throttle = 0.0

@onready var car = get_parent()

func _process(delta):
	var speed = car.linear_velocity.length()/get_units_per_meter()
	throttle = move_toward(throttle, clamp(abs(car.engine_force)/max(car.max_engine_force, 1.0), 0.0, 1.0), 4.0*delta)
	if speed*GEARS[gear] > SHIFT_UP_RPM+SHIFT_UP_EXTRA*throttle and gear < GEARS.size()-1:
		gear += 1
	elif gear > 0 and speed*GEARS[gear] < SHIFT_DOWN_RPM:
		gear -= 1
	# The clutch slips when the car starts to move
	var target = max(speed*GEARS[gear], IDLE_RPM+700.0*throttle)
	rpm = lerp(rpm, target, 1.0-exp(-7.0*delta))
	var pace = clamp(speed/FULL_ROAD_SPEED, 0.0, 1.0)
	var mix = clamp((rpm-LOW_RPM)/(HIGH_RPM-LOW_RPM), 0.0, 1.0)
	var engine = 0.22+0.3*throttle+0.45*pace
	play($EngineLow, rpm/LOW_RPM, engine*sqrt(1.0-mix))
	play($EngineHigh, rpm/HIGH_RPM, engine*sqrt(mix))
	play($Road, 0.75+0.5*pace, 0.9*pow(pace, 1.3))

func get_units_per_meter() -> float:
	return osm.units_per_meter(int(car.map.reference_position.y+car.position.z/osm.TILE_SIZE)) if car.map != null else 1.0

func play(player: AudioStreamPlayer, pitch: float, volume: float):
	player.pitch_scale = max(pitch, 0.1)
	player.volume_db = volume_db+linear_to_db(max(volume, 0.0001))
