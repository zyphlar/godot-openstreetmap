extends "res://openstreetmap_demos/aircraft/plane.gd"

# Slow enough for short grass runways

func _init():
	super()
	title = "Biplane"
	add_sound(preload("res://openstreetmap_demos/aircraft/sounds/propeller.wav"), -23.0)
	add_model(Models.biplane())
	blades[add_model(Models.propeller(), Vector3(0, 1.35, 2.4))] = Vector3.BACK
	add_hull(Vector3(1.9, 1.9, 2.6), Vector3(0, 0.95, 1.1))
	add_shape(Vector3(Models.WING_SPAN, 0.3, 1.3), Vector3(0, 2.75, 0.95))
	add_shape(Vector3(0.6, 1.4, 3.8), Vector3(0, 0.95, -2.1))

func get_doors() -> Array:
	return [ Vector3(1.7, 0.5, -1.2), Vector3(-1.7, 0.5, -1.2), Vector3(0, 0.5, -5.2), Vector3(0, 0.5, 3.6) ]
