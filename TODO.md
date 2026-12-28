# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. A place with finished tiles takes 1.7 to 3.5 seconds on a fast computer, and flat ground 0.5 to 1.1 seconds. Most of it goes into cutting roads and curbs along the bends of the ground.
- Some driveways and alleys on steep slopes still tilt sideways by up to 25 percent, and so do short connections between two streets at different heights.
- The ground covers a few spots at the edges of roads where several of them run beside each other at different heights, such as at the west end of the Ross Island Bridge in Portland.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.
- Distant hills are a single color without woods, roads or buildings.

## Better flying
- Large airports whose outline is mapped without any runway get no aircraft, because a tile inside of them doesn't know about it.
- The ground beyond the loaded tiles has no roads, woods or lakes, and rivers go straight on. Flying shows that, and simple pictures of more distant tiles would help.

## Better map
- The large map only knows the tiles that were loaded since the last start, and forgets the oldest ones after 60.

## Ideas
- Woods are green ground with tall grass and only get the trees that are mapped one by one. Scattered trees would look better, but they need a simple mesh for phones.
