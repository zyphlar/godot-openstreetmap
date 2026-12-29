# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Bridges and ramps that overlap at different heights still have a step of up to 0.25 meters at a few places, such as the west end of the Hawthorne Bridge in Portland.
- Road tunnels longer than 420 meters stay hidden unless a hill of at least 15 meters lies above them, because the streets above a flat one would have to rise. All railway tunnels stay hidden.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.

## Walking
- People stop dead at the edge of the service road in front of the parked biplane at the airport in Honolulu (21.321339, -157.91447) and have to jump over it. The edge is only 9 centimeters high, and vehicles roll over it. `person.gd` has no way to climb steps, and the round end of its capsule probably meets such an edge at just over the 45 degrees that still count as a floor. Let people step up at least as high as a curb, everywhere.

## Flight controls
Keep the simple turning with the camera behind the aircraft. The goal is only to keep other controls, such as the throttle, off the keys that steer.

- Biplane: W and S (or another common pair) change the speed. The arrow keys steer: left and right turn and bank as they do today, and up and down point the nose up or down. Today it's the other way around, with the speed on the up and down keys and the climb on W/S and space/shift.
- Helicopter: W and S change the height, and the arrow keys fly forward and back and turn. The keyboard already works this way.
- Give the touch controls and gamepads the same split. On touch screens the biplane's joystick should steer and climb, and its two buttons should change the speed. Update the README too.

## Loading in flight
- Keep the picture of the ground from above visible until a tile is ready. Over new areas the land turns into plain brown ground at first, which looks worse than the simple picture, above all from a plane. `horizon.gdshader` hides the simple ground below the whole square of tiles, also below those that are still empty, so it needs to know which tiles are drawn. `show_data` in `tile3d.gd` also shows the ground of a tile several frames before `generate_ground_texture` gives it colors. Swap both at once, or fade from one to the other.
- Show more gently that tiles are on their way, such as a small symbol on the minimap or a faint outline or shimmer on the tiles themselves. It could tell apart whether the server prepares a place, the download runs or the game builds the tile. Today there's only the text "Loading map, 3 of 9", and only while the tile below the player is missing.

## Building levels
- Stores with `building:levels=5` can end up with a single level. This happens when a `building:part` with the same height, such as a parking garage, covers only some of the building. `_add_remainder` in `building_parts.gd` then drops the height of the outline, because the height of a building may be that of its highest part. The rest should keep its mapped levels unless something shows that they only belong to the part. Towers above low buildings, such as capitols, still have to work.
- Handle all level tags as the OSM wiki describes them:
  - `building:levels` counts the levels above the ground without the roof, and includes the ones that a raised part skips. `building:min_level` is the number of skipped levels. `heights.gd` already does both.
  - `min_level` and `max_level` number the lowest and highest floor inside, where 0 is the ground floor. They must not raise a building off the ground. Without other height tags, `max_level` + 1 can stand in for `building:levels`. The rare `building:max_level` means the same as `max_level`.
  - `level` tells where something is inside a building and says nothing about its height.
  - Test buildings with every combination, also with levels below the ground and lists such as `0;1`.
