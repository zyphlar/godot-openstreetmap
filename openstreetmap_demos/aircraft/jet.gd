extends "res://openstreetmap_demos/aircraft/plane.gd"

# A private jet, which flies more than twice as fast and higher than the biplane and needs more runway

func _init():
	super()
	title = "Private jet"
	max_speed = 180.0
	takeoff_speed = 42.0
	acceleration = 17.0
	braking = 26.0
	max_height = 1500.0
	add_sound(preload("res://openstreetmap_demos/aircraft/sounds/jet.wav"), -22.0)
	add_model(Models.jet())
	for side in [ -1, 1 ]:
		blades[add_model(Models.fan(), Vector3(side*Models.ENGINE.x, Models.ENGINE.y, Models.ENGINE.z+1.38))] = Vector3.BACK
	add_hull(Vector3(2.6, 1.4, 9.0), Vector3(0, 0.7, 0.8))
	add_shape(Vector3(1.9, 1.7, 13.0), Vector3(0, 1.7, 0.2))
	add_shape(Vector3(Models.JET_SPAN, 0.3, 2.6), Vector3(0, 1.4, -0.6))
	add_shape(Vector3(4.2, 1.1, 2.6), Vector3(0, Models.ENGINE.y, Models.ENGINE.z))
	add_shape(Vector3(0.4, 2.0, 2.2), Vector3(0, 3.5, -5.9))
	set_view(3.4, 17.0, 4.6)

func get_doors() -> Array:
	return [ Vector3(1.9, 0.5, 4.2), Vector3(-1.9, 0.5, 4.2), Vector3(0, 0.5, 8.2), Vector3(0, 0.5, -8.4) ]
