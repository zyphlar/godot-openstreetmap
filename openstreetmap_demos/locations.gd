extends GridContainer

# Asks where the demos start, and game_state remembers the answer for the next time

const PLACE_VARIABLE = "Place"
# The latitude and longitude until somebody chooses a place, and some cities add a compass heading in degrees
const DEFAULT_PLACE = [ 48.74034, 9.101 ]
# The map ends before the poles
const LIMITS = { "Latitude": 85.0, "Longitude": 180.0 }
const INVALID_COLOR = Color(1, 0.5, 0.45)

var cities

# Enter in one of the text boxes
signal submitted

func _ready():
	cities = JSON.parse_string(FileAccess.get_file_as_string("res://openstreetmap_demos/cities.json"))
	for c in cities:
		$Country.add_item(c.country)
	for field in [ $Latitude, $Longitude ]:
		field.text_changed.connect(forget_city)
		field.text_submitted.connect(func(_text): submitted.emit())
	show_place(game_state.get_var(PLACE_VARIABLE, DEFAULT_PLACE))

# Low windows only have space for two rows
func set_low(is_low: bool):
	$LatitudeLabel.visible = !is_low
	$LongitudeLabel.visible = !is_low

func show_place(place: Array):
	$Latitude.text = str(place[0])
	$Longitude.text = str(place[1])
	forget_city("")
	for i in range(cities.size()):
		for j in range(cities[i].cities.size()):
			var city = cities[i].cities[j]
			if is_equal_approx(city.lat, place[0]) and is_equal_approx(city.lon, place[1]):
				$Country.select(i)
				list_cities(i)
				$City.select(j)
				return

func list_cities(country: int):
	$City.clear()
	for c in cities[country].cities:
		$City.add_item(c.city)
	$City.disabled = false

func select_country(i):
	list_cities(i)
	select_city(0)

func select_city(i):
	var city = cities[$Country.selected].cities[i]
	$Latitude.text = str(city.lat)
	$Longitude.text = str(city.lon)
	mark_fields()

# The lists shouldn't name a city after somebody types other coordinates
func forget_city(_new_text):
	$Country.select(-1)
	$Country.text = "Country"
	$City.clear()
	$City.text = "City"
	$City.disabled = true
	mark_fields()

func is_valid(field: LineEdit) -> bool:
	return field.text.strip_edges().is_valid_float() and abs(field.text.to_float()) <= LIMITS[field.name]

func mark_fields():
	for field in [ $Latitude, $Longitude ]:
		if is_valid(field):
			field.remove_theme_color_override("font_color")
		else:
			field.add_theme_color_override("font_color", INVALID_COLOR)

# Call this before a demo starts, and it returns false when the coordinates need a correction
func save_place() -> bool:
	for field in [ $Latitude, $Longitude ]:
		if !is_valid(field):
			field.edit.call_deferred()
			field.select_all.call_deferred()
			return false
	var place = [ $Latitude.text.to_float(), $Longitude.text.to_float() ]
	if $Country.selected >= 0 and $City.selected >= 0:
		var city = cities[$Country.selected].cities[$City.selected]
		if city.has("heading"):
			place.append(city.heading)
	game_state.set_var(PLACE_VARIABLE, place)
	game_state.write()
	return true
