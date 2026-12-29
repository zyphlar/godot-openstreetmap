# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Bridges and ramps that overlap at different heights still have a step of up to 0.25 meters at a few places, such as the west end of the Hawthorne Bridge in Portland.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels. The branch `long-tunnels` has a map server that marks complete tunnels with `tunnel:complete`, and `short_tunnels` in `elevation.gd` still has to let those through when a hill lies above them. Interstate H-3 in Hawaii is a good test, because it just ends in the dirt at its tunnels.
- Interstate H-1 in Honolulu has major obstructions near Red Hill, Fort Shafter, Queen Emma Street and Punchbowl Crater. Drive it in both directions and find out what blocks the lanes.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.
- Water near Waikiki in Honolulu looks like tidal waves about 15 meters high. The sea has to be level everywhere, whatever the elevation pictures show there.

## Aircraft
- Planes hit something hard just in front of the parked biplane near the start in Honolulu (21.321339, -157.91447), although cars drive through it and people can jump over it. Find out what stands there, and let all vehicles treat it the same way.
- Airports need level ground. Honolulu's is so hilly that planes can't use the runways. Runways, taxiways and aprons could get smooth profiles like the roads in `road_profiles.gd`, with the ground around them leveled to match.
