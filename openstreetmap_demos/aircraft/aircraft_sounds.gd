extends AudioStreamPlayer

# Plays the rotor or propeller of its parent aircraft, higher while it starts and a little louder under power

const FULL_SPEED = 70.0

# Turn this down for a quieter aircraft, or to -80 for silence
@export var full_volume_db : float = -20.0

@onready var aircraft = get_parent()

func _ready():
	volume_db = -80.0
	play()

func _process(_delta):
	stream_paused = aircraft.spin < 0.02
	var pace = clamp(aircraft.linear_velocity.length()/FULL_SPEED, 0.0, 1.0)
	pitch_scale = 0.4+0.5*aircraft.spin+0.15*pace
	volume_db = full_volume_db+linear_to_db(max(aircraft.spin*(0.55+0.45*pace), 0.0001))
