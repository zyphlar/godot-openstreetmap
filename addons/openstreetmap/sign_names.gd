extends RefCounted

# Shortens names the way American signs do. Long names lose more letters, step by step until they fit
# Add names with an official short form to PHRASES, and words to WORDS with the ones that are the easiest to read first

const STREET_TYPES = {
	"Alley": "Aly", "Avenue": "Ave", "Boulevard": "Blvd", "Circle": "Cir", "Court": "Ct", "Crescent": "Cres", "Drive": "Dr", "Expressway": "Expy", "Freeway": "Fwy",
	"Highway": "Hwy", "Lane": "Ln", "Parkway": "Pkwy", "Place": "Pl", "Plaza": "Plz", "Road": "Rd", "Square": "Sq", "Street": "St", "Terrace": "Ter", "Trail": "Trl",
}
const DIRECTIONS = { "North": "N", "South": "S", "East": "E", "West": "W", "Northeast": "NE", "Northwest": "NW", "Southeast": "SE", "Southwest": "SW" }
const BOUNDS = { "Northbound": "NB", "Southbound": "SB", "Eastbound": "EB", "Westbound": "WB" }
# Names at the start of a place that signs always shorten
const SAINTS = { "Saint": "St", "Mount": "Mt", "Fort": "Ft", "Doctor": "Dr", "Dr.": "Dr" }
const PHRASES = {
	"Martin Luther King Junior": "MLK Jr", "Martin Luther King Jr.": "MLK Jr", "Martin Luther King Jr": "MLK Jr", "Martin Luther King": "MLK", "John Fitzgerald Kennedy": "JFK", "John F. Kennedy": "JFK", "John F Kennedy": "JFK",
	"Oregon Museum of Science and Industry": "OMSI", "Oregon Health & Science University": "OHSU", "Oregon Health and Science University": "OHSU", "United States": "US", "Veterans Affairs": "VA", "Veterans Administration": "VA",
}
const WORDS = {
	"Northeast": "NE", "Northwest": "NW", "Southeast": "SE", "Southwest": "SW", "and": "&", "And": "&", "Junior": "Jr", "Senior": "Sr", "National": "Natl", "International": "Intl", "University": "Univ", "Junction": "Jct", "Recreation": "Rec", "District": "Dist", "Hospital": "Hosp", "Mountain": "Mtn", "Heights": "Hts", "Frontage": "Frtg",
	"Industrial": "Ind", "Memorial": "Mem", "Pedestrian": "Ped", "Exposition": "Expo", "Center": "Ctr", "Centre": "Ctr", "Convention": "Conv", "Government": "Govt", "Military": "Mil", "Metropolitan": "Metro", "Transportation": "Transp", "Association": "Assn", "Department": "Dept",
	"Bridge": "Br", "Station": "Sta", "Terminal": "Term", "Springs": "Spgs", "Gardens": "Gdns", "Garden": "Gdn", "Beach": "Bch", "Valley": "Vly", "Point": "Pt", "Connector": "Conn", "Veterans": "Vets", "School": "Sch", "College": "Coll", "Parking": "Pkg", "Hills": "Hls",
}
# Lines of overhead signs and the plates of street names have room for this many characters
const LINE_LENGTH = 22
const PLATE_LENGTH = 20

# Letters from here on are missing in the font of the engine
const FOREIGN = 0x0590

# Returns the name of a station from its tags, with the English one behind it when many fonts can't write the local one
static func name_of(tags: Dictionary) -> String:
	var result = tags.get("name", "")
	var english = tags.get("name:en", tags.get("int_name", tags.get("name:ja-Latn", "")))
	if result == "" or english == "" or !range(result.length()).any(func(i): return result.unicode_at(i) >= FOREIGN) or result.contains(english):
		return result
	return result+" "+english

static func shorten(place: String, limit: int = PLATE_LENGTH, shorter_words: bool = true) -> String:
	var words = Array(place.split(" ", false))
	# The last word tells what kind of street it is, unless a direction follows it. Names like North Street keep their only word
	var last = words.size()-1
	if last > 0 and (DIRECTIONS.has(words[last]) or BOUNDS.has(words[last])):
		words[last] = DIRECTIONS.get(words[last], BOUNDS.get(words[last]))
		last -= 1
	if last > 0 and STREET_TYPES.has(words[last]) and words[0] != "The":
		words[last] = STREET_TYPES[words[last]]
	if last > 1 and DIRECTIONS.has(words[0]):
		words[0] = DIRECTIONS[words[0]]
	for i in range(last):
		if SAINTS.has(words[i]):
			words[i] = SAINTS[words[i]]
	var result = " ".join(words)
	if result.length() <= limit:
		return result
	for phrase in PHRASES:
		if (" "+result+" ").contains(" "+phrase+" "):
			result = (" "+result+" ").replace(" "+phrase+" ", " "+PHRASES[phrase]+" ").strip_edges()
	# Streets named after another street, such as Ford Street Drive, and then ordinary words
	for list in [ STREET_TYPES, WORDS ] if shorter_words else [ ]:
		for word in list:
			if result.length() <= limit:
				return result
			var parts = Array(result.split(" "))
			for i in range(1 if list == STREET_TYPES else 0, parts.size()):
				if parts[i] == word:
					parts[i] = list[word]
			result = " ".join(parts)
	return result

# Returns one or two lines for an overhead sign. Names that need two lines anyway keep their full words when those fit
static func get_lines(place: String) -> Array:
	var line = shorten(place, LINE_LENGTH)
	if line.length() <= LINE_LENGTH:
		return [ line ]
	var lines = split_name(shorten(place, LINE_LENGTH, false))
	return lines if lines.all(func(part): return part.length() <= LINE_LENGTH) else split_name(line)

# Splits a long name in two lines at the space, dash or slash that leaves the shortest ones
static func split_name(place: String, limit: int = LINE_LENGTH) -> Array:
	if place.length() <= limit:
		return [ place ]
	var best = [ place ]
	for i in range(1, place.length()-1):
		if !(place[i] in [ " ", "-", "/" ]):
			continue
		var lines = [ place.left(i+(0 if place[i] == " " else 1)).strip_edges(), place.substr(i+1).strip_edges() ]
		if max(lines[0].length(), lines[1].length()) < best.reduce(func(longest, line): return max(longest, line.length()), 0):
			best = lines
	return best
