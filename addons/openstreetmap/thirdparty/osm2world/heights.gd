extends RefCounted

# Works out how high a building part starts and ends from its tags, see NOTICE.md for origin and license

const LEVEL_HEIGHT = 3.0
const RIDGE_HEIGHT = 5.0
const ROOF_THICKNESS = 0.3
const FOOTPRINT_HEIGHT = 0.1

const WINDOWLESS = [ "greenhouse", "garage", "garages", "carport", "roof", "church", "chapel", "cathedral", "hangar", "industrial", "warehouse", "shed", "silo", "storage_tank", "chimney" ]
const SINGLE_LEVEL = [ "greenhouse", "garage", "garages", "carport", "hut", "shed", "cabin", "roof", "kiosk" ]
const WALLLESS = [ "carport", "roof" ]

# Returns meters, or a negative number when the value isn't a length
static func parse_length(value: String) -> float:
	var text = value.strip_edges().to_lower().replace(",", ".")
	var factor = 1.0
	if text.contains("'"):
		var parts = text.split("'")
		var inches = parts[1].trim_suffix("\"").strip_edges()
		if parts[0].is_valid_float():
			return 0.3048*float(parts[0])+(0.0254*float(inches) if inches.is_valid_float() else 0.0)
		return -1.0
	for unit in { "ft": 0.3048, "feet": 0.3048, "m": 1.0 }:
		if text.ends_with(unit):
			factor = 1.0 if unit == "m" else 0.3048
			text = text.trim_suffix(unit).strip_edges()
			break
	return factor*float(text) if text.is_valid_float() else -1.0

static func _length(tags: Dictionary, key: String) -> float:
	return parse_length(tags.get(key, ""))

static func _number(tags: Dictionary, key: String) -> float:
	var value = tags.get(key, "").strip_edges()
	return float(value) if value.is_valid_float() else -1.0

static func building_type(tags: Dictionary) -> String:
	var type = tags.get("building:part", "yes")
	return tags.get("building", "yes") if type == "yes" else type

# Parts with any height tag of their own don't inherit those of the building
static func _height_tags(part_tags: Dictionary, building_tags: Dictionary) -> Dictionary:
	if part_tags.has("building:levels") or part_tags.has("roof:levels") or part_tags.has("height"):
		return part_tags
	return part_tags.merged(building_tags)

static func has_height(part_tags: Dictionary, building_tags: Dictionary) -> bool:
	var tags = _height_tags(part_tags, building_tags)
	return _number(tags, "building:levels") >= 0 or [ "height", "building:height", "est_height" ].any(func(key): return _length(tags, key) >= 0)

# Bottom, eave and rise are in meters, suggested_rise comes from the angle of the roof, and zero default_levels keep unknown heights flat
static func resolve(part_tags: Dictionary, building_tags: Dictionary, shape: String, size: float, suggested_rise: float, default_levels: int) -> Dictionary:
	var all_tags = part_tags.merged(building_tags)
	var type = building_type(all_tags)
	var tags = _height_tags(part_tags, building_tags)
	var min_level = max(0.0, _number(tags, "building:min_level"))
	if default_levels == 0 and !has_height(part_tags, building_tags):
		var base = max(0.0, _length(tags, "min_height"), LEVEL_HEIGHT*min_level)
		return { bottom = base, eave = base+FOOTPRINT_HEIGHT, rise = 0.0, rows = 1.0, has_windows = false }
	var height = -1.0
	for key in [ "height", "building:height", "est_height" ]:
		if height < 0:
			height = _length(tags, key)
	var rise = 0.0
	if shape != "flat":
		rise = _length(tags, "roof:height")
		if rise < 0:
			rise = suggested_rise
	var levels = _number(tags, "building:levels")
	if levels < 0:
		if height > 0 and height > max(rise, 0.0):
			levels = max(min_level+1, round((height-max(rise, 0.0))/LEVEL_HEIGHT))
		elif height > 0:
			levels = 0.0
		elif min_level > 0:
			levels = min_level+1
		else:
			levels = 1.0 if type in SINGLE_LEVEL else float(default_levels)
	levels = ceil(levels)
	if rise < 0:
		if levels == 0 and height > 0:
			rise = height
		elif _number(tags, "roof:levels") > 0:
			rise = LEVEL_HEIGHT*_number(tags, "roof:levels")
		elif shape == "dome":
			rise = 0.5*size
		else:
			rise = 1.0 if levels == 1 else min(RIDGE_HEIGHT, 0.35*size)
	if height < 0:
		height = levels*LEVEL_HEIGHT+rise
	height = max(height, 0.1)
	rise = min(rise, height)
	var eave = height-rise
	var bottom = _length(tags, "min_height")
	var has_walls = !(type in WALLLESS)
	if bottom < 0:
		bottom = 0.0
		if min_level > 0 and levels > 0:
			bottom = eave/levels*min_level
		elif !has_walls:
			bottom = eave-ROOF_THICKNESS
	if bottom > eave:
		bottom = max(0.0, eave-0.1)
	var rows = levels-min_level if levels > min_level else round((eave-bottom)/LEVEL_HEIGHT)
	return { bottom = bottom, eave = eave, rise = rise, rows = max(1.0, rows), has_windows = has_walls and !(type in WINDOWLESS) and all_tags.get("window", all_tags.get("building:windows", "yes")) != "no" and eave-bottom > 1.5 }
