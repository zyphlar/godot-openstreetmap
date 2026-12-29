# TODO

## Check the freeway signs
- Drive the I-405 and I-5 loop around downtown Portland in both directions, compare every sign with street-level photos, and fix the differences in place, text, arrows and lanes.

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Short residential streets on steep hills climb by up to 20 percent, and nothing limits that.
- Ramps that leave a road at another height still overlap it with a step of up to 0.2 meters at a few places, such as along Barbur Boulevard in Portland.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.
- Distant hills are a single color without woods, roads or buildings.

## Better flying
- The ground beyond the loaded tiles has no roads, woods or lakes, and rivers go straight on. Flying shows that, and simple pictures of more distant tiles would help.

## Better parking
- Open garages on slopes. `garages.gd` leaves them closed where the ground below falls more than `MAX_DROP`, and they need a level ground floor cut into the hill.
- Open underground garages that have a tunnel of their own from the street, because only those beside a street tunnel have a room now.

## Fences and walls
- Draw mapped fences, walls and other barriers, such as hedges, guard rails, bollards and jersey barriers. Cars and people should bump into them, and gates should leave a gap.

## Recognizable buildings
- Make gas stations look like gas stations, with a roof on posts above the pumps and a convenience store beside it.
- Make hospitals, airport control towers and train stations easy to tell from other buildings.
- Assume that churches have a pitched roof and a simple steeple where the map says nothing about their shape.

## Better map
- The large map only knows the tiles that were loaded since the last start, and forgets the oldest ones after 60.
