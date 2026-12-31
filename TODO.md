# TODO

- Fix incomplete osm2world/osm2street/etc licensing info and remove blank godot-openstreetmap section

## Easier browsing and loading new spots

1. Jumping from the large map starts again in the car. Keep the current vehicle instead, at a sane height above the ground, so that aircraft arrive in the air above hills and buildings.
2. When loading a new location from the main menu, provide more detailed status/progress info
3. Pick destinations anywhere in the world on a slippy map with online OSM tiles in the main menu. The default cities are highlighted there and easy to click. The tiles need credit and have to follow the usage policy of their server. The wide maps of our own server only show areas around stored regions.

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Bridges and ramps that overlap at different heights still have a step of up to 0.25 meters at a few places, such as the west end of the Hawthorne Bridge in Portland.
- Road tunnels longer than 420 meters stay hidden unless a hill of at least 15 meters lies above them, because the streets above a flat one would have to rise. All railway tunnels stay hidden.
- Avoid dips at tunnels. Place the entry where the road is still flat and in line with the tunnel, even when that moves it away from its mapped place.
- Flatten the lakes that still have waves of up to 50 feet, and the beaches with sand dunes of 50 feet. `level_ground.gd` only levels the sea and airfields so far.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.

## Flight controls
- Helipads should always be flat and level
- The up/down controls separate from the D-pad should look llike what they do (throttle, elevation, etc)
- Find out why people and planes seem less nimble when they turn left than when they turn right, with the joystick straight to the side (90 degrees). The code treats both sides the same at first sight, so look at the touch stick too, whose left side is close to the edge of the screen.
- Put hang gliders on the tallest points in about 100 kilometers.

## People
- Add the sound of footsteps.
- Give the player a random race, gender and clothing.

## Trains
- Let people take control of a train when they're near the locomotive.
- Put other passengers on the seats and platforms.
- Platforms should extend to match the elevation of their surroundings so players don't get caught at the lip. It's better for them to be a little wider and non-level than a short blocky bar that's hard to walk around
- Let several trains run at the same time, now that they keep out of each other's way. Boards could then show the next train at every station.
- Train stations are often hollow with no inner texture, causing z-fighting. Multi-level footways are often glitchy, diaconnected, and unwalkable. Some train platforms also become formed into many indoor tunnels, when there should be no wall presumed (building_passage doesn't imply walls). Check for steps support.
- Ensure train stop locations are for the direction in question so they stop in the middle of the station not the end.
- Show which track trains are arriving on and the destination.
- Allow the player to sit in the train car and walk in or out of the open doors to board/disembark. If there's a large vertical gap, extend stairs from doors.
- Show next station and ETA inside the train car (this exists for light rail but not amtrak etc)
- Draw signals beside the tracks that show whether the way ahead is free.
- The track on SW Yamhill Street in Portland lies up to a meter too low where the street climbs to the bridge over I-405. Tracks in a street should follow its ramps.

## Loading in flight
- Keep the picture of the ground from above visible until a tile is ready. Over new areas the land turns into plain brown ground at first, which looks worse than the simple picture, above all from a plane. `horizon.gdshader` hides the simple ground below the whole square of tiles, also below those that are still empty, so it needs to know which tiles are drawn. `show_data` in `tile3d.gd` also shows the ground of a tile several frames before `generate_ground_texture` gives it colors. Swap both at once, or fade from one to the other.
- Show more gently that tiles are on their way, such as a small symbol on the minimap or a faint outline or shimmer on the tiles themselves. It could tell apart whether the server prepares a place, the download runs or the game builds the tile. Today there's only the text "Loading map, 3 of 9", and only while the tile below the player is missing.

## Automobiles
- Add buses, and articulated semis / buses. Randomize the type of drivable cars found in parking lots. Always ensure all assets for this project are made from scripts which are saved in the repo.
- Add ATVs where off-road tracks and paths meet roads or parking lots in mapped natural parks (not city parks)

## World regions
- Add basic biomes for the whole world, with their own kinds of trees and colors of ground and grass. Always honor if a type of vegetation is specified (Hawaii does have evergreen trees and San Francisco has a few palm trees!)
- Add basic cultures, where various models look a little different and traffic behaves differently. `LEFT_DRIVING_REGIONS` in `osm.gd` already tells where people drive on the left.

## Water
- Let a car sink slowly in water, and put it back on the closest safe land afterwards.
- Put usable boats at some of the mapped docks and piers, at random like the bicycles at bike racks.
- Let the player swim.

## Indoor areas and access
- Make elevators work, and indoor areas in general. That includes doors to everything that people can use, such as elevators, stairs, rooms and buildings with indoor mapping, and parking garages, and transit.
- Find out why the parking garage at Honolulu airport (HNL) is stacked so high. Its tags may be wrong.
- Make stairs passable where they aren't, such as at the Lagoon Drive station of the Skyline trains near HNL, and at many entrances to elevated walkways in Portland.
- Draw stations below the ground with their platforms and trains, such as Grand Central and Penn Station in New York, the subways of Tokyo and the lower level of Berlin Hbf. Only their buildings and streets are there now.
- Reach the last few raised platforms without a mapped path, such as three at Tokyo Station, three at Shinjuku and some platform parts at Berlin Hbf.

## Land use and barriers
- Show gates as real gates that are held open. `barriers.gd` only leaves a gap for them today.
- Render bollards. `barriers.gd` has a model for them, so check where mapped ones are still missing.
- Render fountains mapped as areas (just resize the existing model)
- Render farmland and the other major types of land use.
- Color roads without a mapped surface halfway between dark asphalt and gray concrete, so that people can tell an assumed surface from a mapped one. `surface_of` in `road_network.gd` returns asphalt for them today.

## Highway barricades
- Avoid spotty barricades where the land barely rises to the level of the road. `bridges.gd` decides for every short piece on its own, by whether the road is more than `OPEN_HEIGHT` (0.5 meters) above the ground. Use hysteresis, with a higher limit to start a barricade and a lower one to end it, and leave out short gaps and short pieces. Neighboring tiles have to agree at their border.
- Always have barricades on motorways, whatever the height of the land beside them. Leave them open where ramps join and leave.

## Business names
- Display the name and type of a business on its building.
- Merge a POI with its building when it's the only POI inside, so that the building gets its name and type. `building_kinds.gd` and `landmarks.gd` already read these tags from the building itself.
- Support grounds as well, such as those of hospitals and schools, which can be closed ways or multipolygon relations. Their buildings often have no name or type of their own.

## Building levels
- Stores with `building:levels=5` can end up with a single level. This happens when a `building:part` with the same height, such as a parking garage, covers only some of the building. `_add_remainder` in `building_parts.gd` then drops the height of the outline, because the height of a building may be that of its highest part. The rest should keep its mapped levels unless something shows that they only belong to the part. Towers above low buildings, such as capitols, still have to work.
- Handle all level tags as the OSM wiki describes them:
  - `building:levels` counts the levels above the ground without the roof, and includes the ones that a raised part skips. `building:min_level` is the number of skipped levels. `heights.gd` already does both.
  - `min_level` and `max_level` number the lowest and highest floor inside, where 0 is the ground floor. They must not raise a building off the ground. Without other height tags, `max_level` + 1 can stand in for `building:levels`. The rare `building:max_level` means the same as `max_level`.
  - `level` tells where something is inside a building and says nothing about its height.
  - Test buildings with every combination, also with levels below the ground and lists such as `0;1`.
