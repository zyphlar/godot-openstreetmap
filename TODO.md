# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Bridges and ramps that overlap at different heights still have a step of up to 0.25 meters at a few places, such as the west end of the Hawthorne Bridge in Portland.
- Road tunnels longer than 420 meters stay hidden unless a hill of at least 15 meters lies above them, because the streets above a flat one would have to rise. All railway tunnels stay hidden.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.
