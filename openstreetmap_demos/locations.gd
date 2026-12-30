extends GridContainer

# Asks where the demos start, and game_state remembers the answer for the next time

const PLACE_VARIABLE = "Place"
# The latitude and longitude until somebody chooses a place, and some cities add a compass heading in degrees
const DEFAULT_PLACE = [ 48.74034, 9.101 ]
# The map ends before the poles
const LIMITS = { "Latitude": 85.0, "Longitude": 180.0 }
const INVALID_COLOR = Color(1, 0.5, 0.45)

var cities
# Length of the text before the last change, because pasted text arrives at once
var last_length = 0

# Enter in one of the text boxes
signal submitted

func _ready():
	cities = JSON.parse_string(FileAccess.get_file_as_string("res://openstreetmap_demos/cities.json"))
	for c in cities:
		$Country.add_item(c.country)
	for field in [ $Latitude, $Longitude ]:
		field.text_changed.connect(notice_paste)
		field.focus_entered.connect(func(): last_length = field.text.length())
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

func notice_paste(text: String):
	if abs(text.length()-last_length) > 1 or last_length == 0:
		read_pair(text)
	last_length = text.length()

# Fills both boxes when somebody pastes a pair of coordinates or a map link into one of them
func read_pair(text: String):
	var pair = parse_pair(text)
	if !pair.is_empty():
		$Latitude.text = str(pair[0])
		$Longitude.text = str(pair[1])

# Understands pairs such as 21.32, -157.91 and 21°19'16"N 157°54'52"W, and links to common maps. Returns an empty list for anything else
static func parse_pair(text: String) -> Array:
	var number = "(-?\\d{1,3}(?:\\.\\d+)?)"
	for pattern in [ "#map=[\\d.]+/%s/%s", "@%s,%s", "!3d%s!4d%s", "[?&](?:q|ll|query|mlat)=%s(?:,|%%2C|&mlon=)%s", "^\\s*(?:geo:)?[\\(\\[]?\\s*%s\\s*°?\\s*[,;\\s]\\s*%s\\s*°?\\s*[\\)\\]]?(?:[;?].*)?\\s*$" ]:
		var found = RegEx.create_from_string(pattern % [ number, number ]).search(text)
		if found != null:
			return _checked_pair(found.get_string(1).to_float(), found.get_string(2).to_float())
	var part = "(\\d{1,3}(?:\\.\\d+)?)\\s*°?\\s*(?:(\\d{1,2}(?:\\.\\d+)?)\\s*['′’]\\s*)?(?:(\\d{1,2}(?:\\.\\d+)?)\\s*(?:\"|″|”|'')\\s*)?"
	var found = RegEx.create_from_string("^\\s*%s([NSns])[,;\\s]*%s([EWew])\\s*$" % [ part, part ]).search(text)
	if found == null:
		return [ ]
	var result = [ ]
	for i in [ 1, 5 ]:
		var value = found.get_string(i).to_float()+found.get_string(i+1).to_float()/60.0+found.get_string(i+2).to_float()/3600.0
		result.append(snappedf(-value if found.get_string(i+3).to_upper() in [ "S", "W" ] else value, 0.000001))
	return _checked_pair(result[0], result[1])

static func _checked_pair(latitude: float, longitude: float) -> Array:
	return [ latitude, longitude ] if abs(latitude) <= LIMITS.Latitude and abs(longitude) <= LIMITS.Longitude else [ ]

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
	# Typed pairs stay in one box until now
	for text in [ $Latitude.text, $Longitude.text ]:
		read_pair(text)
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
