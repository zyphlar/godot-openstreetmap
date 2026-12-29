extends RefCounted

# Tells what a building is used for from its tags, and gives every kind a typical look

# The wall shader draws these, and the order has to match building_kinds.gdshaderinc
enum { PLAIN, HOUSE, CHURCH, RETAIL, OFFICE, GOVERNMENT, PARKING, HOSPITAL, STATION, TERMINAL }

const TYPES = {
	house = HOUSE, detached = HOUSE, semidetached_house = HOUSE, semi = HOUSE, terrace = HOUSE, residential = HOUSE, bungalow = HOUSE, duplex = HOUSE, farm = HOUSE, cabin = HOUSE,
	church = CHURCH, chapel = CHURCH, cathedral = CHURCH, religious = CHURCH, basilica = CHURCH,
	retail = RETAIL, supermarket = RETAIL, shop = RETAIL, mall = RETAIL,
	office = OFFICE, commercial = OFFICE,
	government = GOVERNMENT, civic = GOVERNMENT, public = GOVERNMENT, townhall = GOVERNMENT, courthouse = GOVERNMENT, library = GOVERNMENT,
	parking = PARKING, parking_garage = PARKING,
	hospital = HOSPITAL, clinic = HOSPITAL, train_station = STATION, airport_terminal = TERMINAL,
}
const AMENITIES = {
	parking = PARKING, townhall = GOVERNMENT, courthouse = GOVERNMENT, library = GOVERNMENT, police = GOVERNMENT, public_building = GOVERNMENT,
	restaurant = RETAIL, fast_food = RETAIL, cafe = RETAIL, bar = RETAIL, pub = RETAIL, bank = RETAIL, pharmacy = RETAIL, ice_cream = RETAIL, fuel = RETAIL,
	hospital = HOSPITAL, clinic = HOSPITAL,
}
# Buildings without a mapped color or material pick one of these, each with a kind from osm.MATERIAL_KINDS
const LOOKS = {
	HOUSE: [ [ "wood", "d9d3c4" ], [ "wood", "b9c4c9" ], [ "wood", "c9bfa5" ], [ "wood", "a9b5a0" ], [ "wood", "e4e1d8" ], [ "wood", "8f9ba6" ], [ "smooth", "d8cbb0" ] ],
	CHURCH: [ [ "stone", "b8ad98" ], [ "smooth", "e6e2d8" ], [ "brick", "a08672" ] ],
	RETAIL: [ [ "smooth", "d2c6b0" ], [ "smooth", "bfb8ac" ], [ "brick", "9c8470" ], [ "concrete", "c4c0b6" ] ],
	OFFICE: [ [ "concrete", "bdbab2" ], [ "smooth", "a9adb0" ], [ "smooth", "cbc4b6" ] ],
	GOVERNMENT: [ [ "stone", "d6d0c0" ], [ "stone", "c8c2b4" ] ],
	PARKING: [ [ "concrete", "b4b1aa" ], [ "concrete", "c2bcae" ] ],
	HOSPITAL: [ [ "smooth", "e9e7e1" ], [ "smooth", "dfe3e5" ], [ "smooth", "e4dccd" ] ],
	STATION: [ [ "brick", "a4735a" ], [ "brick", "9a6650" ], [ "stone", "c9bfa9" ] ],
	TERMINAL: [ [ "smooth", "d5d8da" ], [ "smooth", "c7ccd0" ] ],
}

static func kind_of(tags: Dictionary, type: String) -> int:
	if TYPES.has(type):
		return TYPES[type]
	return kind_of_use(tags) if type == "yes" else PLAIN

# Buildings that only say yes may tell their use with other tags of their own
static func kind_of_use(tags: Dictionary) -> int:
	var amenity = tags.get("amenity", "")
	if amenity == "place_of_worship":
		return CHURCH if tags.get("religion", "christian") == "christian" else PLAIN
	if AMENITIES.has(amenity):
		return AMENITIES[amenity]
	if tags.get("railway", "") == "station" or tags.get("public_transport", "") == "station" and tags.get("bus", "no") == "no" and amenity != "bus_station":
		return STATION
	if tags.get("aeroway", "") == "terminal":
		return TERMINAL
	if tags.get("parking", "") == "multi-storey":
		return PARKING
	if tags.has("government") or tags.get("office", "") == "government":
		return GOVERNMENT
	if tags.get("shop", "no") not in [ "no", "vacant" ]:
		return RETAIL
	return OFFICE if tags.get("office", "no") != "no" else PLAIN

# The seed keeps the color of a building the same whenever its tile gets converted
static func default_color(kind: int, seed: int, material_kinds: Array) -> Color:
	if !LOOKS.has(kind):
		return Color(0, 0, 0, 0)
	var look = LOOKS[kind][posmod(seed, LOOKS[kind].size())]
	return Color(Color.html(look[1]), 1.0-material_kinds.find(look[0])/51.0)
