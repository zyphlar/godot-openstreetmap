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
- Biplane: use W and S (or another common pair) for the throttle, and the arrow keys for pitch and roll. Today the up and down keys change the speed, and W/S or space/shift climb and descend, which is the other way around. The throttle should stay where the player leaves it, and the HUD could show it.
- Helicopter: keep W and S for the height, and use the arrow keys to fly forward, back, left and right. Today left and right turn it, and it can't fly sideways, so turning needs keys of its own such as A and D.
- Decide whether the down key lifts the nose like a real control stick. Then match the touch controls, gamepad sticks and the README, because they share `get_climb` in `aircraft.gd` and the actions `climb` and `descend`.
