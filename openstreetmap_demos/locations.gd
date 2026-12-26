extends GridContainer

var cities
var country_index

signal new_location(lat, lon)
# Only phones close the form
signal closed

var is_phone_layout = false

func _ready():
	var f : FileAccess = FileAccess.open("res://openstreetmap_demos/cities.json",FileAccess.READ)
	cities = JSON.parse_string(f.get_as_text())
	f.close()
	for c in cities:
		$Country.add_item(c.country)

# Turns the form into a panel below the buttons
func use_phone_layout(phone_theme: Theme):
	is_phone_layout = true
	theme = phone_theme
	for list in [ $Country, $City ]:
		list.fit_to_longest_item = false
		list.clip_text = true
	$Country.text = "Country"
	add_child(Control.new())
	var button = Button.new()
	button.text = "Go"
	button.pressed.connect(go)
	add_child(button)
	for field in [ $Latitude, $Longitude ]:
		field.text_changed.connect(forget_city)
	resized.connect(queue_redraw)
	get_window().size_changed.connect(place_panel)
	place_panel()

func place_panel():
	var width = min(get_viewport_rect().size.x-24, 460)
	set_anchors_preset(PRESET_TOP_RIGHT)
	offset_left = -width-12
	offset_right = -12
	offset_top = 72

func _draw():
	if is_phone_layout:
		draw_rect(Rect2(Vector2.ZERO, size).grow(10), Color(0.08, 0.12, 0.15, 0.85))

func select_country(i):
	country_index = i
	$City.clear()
	for c in cities[i].cities:
		$City.add_item(c.city)
	select_city(0)

# Phones only fill in the coordinates here, and load the map when people press Go
func select_city(i):
	$Latitude.text = str(cities[country_index].cities[i].lat)
	$Longitude.text = str(cities[country_index].cities[i].lon)
	if !is_phone_layout:
		commit_location("")

func go():
	commit_location("")
	closed.emit()

# The lists shouldn't name a city after somebody types other coordinates
func forget_city(_new_text):
	$Country.select(-1)
	$Country.text = "Country"
	$City.clear()

# Shows coordinates that didn't come from the city list
func show_location(lat, lon):
	$Latitude.text = str(lat)
	$Longitude.text = str(lon)
	$Country.select(-1)
	$City.clear()

func submit_location(_unused_param):
	show_location(float($Latitude.text), float($Longitude.text))
	commit_location("")
	closed.emit()

func commit_location(_unused_param):
	emit_signal("new_location", float($Latitude.text), float($Longitude.text))
	# Hand the arrow keys back to the demo
	get_viewport().gui_release_focus.call_deferred()
