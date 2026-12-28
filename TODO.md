# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. Tiles that a device converts itself still take 0.4 seconds each for their meshes on a fast computer, and `ready_meshes.gd` only helps with finished tiles.
- Short residential streets on steep hills climb by up to 20 percent, and nothing limits that.
- Ramps that leave a road at another height still overlap it with a step of up to 0.2 meters at a few places, such as along Barbur Boulevard in Portland.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea. Telling both apart needs the coastline, and neighboring tiles have to agree on it.
- Distant hills are a single color without woods, roads or buildings.

## Better flying
- Large airports whose outline is mapped without any runway get no aircraft, because a tile inside of them doesn't know about it.
- Park aircraft at a mapped parking position or on the apron near the tower. Airports without either get them on a parking lot, or beside the middle of the runway, and no longer at its end.
- Draw helipads on top of the roads, taxiways and roofs they lie on.
- Make the planes quieter.
- The ground beyond the loaded tiles has no roads, woods or lakes, and rivers go straight on. Flying shows that, and simple pictures of more distant tiles would help.

## Straighten the lanes
Lane lines and road widths wiggle more than they did when the lane parser from osm2lanes was new. Real roads don't get painted with sudden shifts or built with bottlenecks like an hourglass.

- Match the lanes of a whole street before drawing it, and let through lanes go straight on where another lane opens or ends. Every mapped way gets its width from its own tags now, and `lane_bounds` in `road_network.gd` centers it on the mapped line, which moves all lanes sideways when the number changes.
- Fill in short stretches that are narrower than the road before and after them, because they often only miss a tag for lanes, shoulders or parking.
- Make shifts longer on fast roads. `TAPER` is 18 meters everywhere, and short ways only get half of their length.
- Measure how much lane lines move sideways per meter before and after, and compare that with the first version in e729941.

## Fix the exit signs
All of these show on I-405 in Portland, at exits 1A, 1C and 2A.

- Advance signs show up too early and on the wrong side. The one for exit 1A already stands on I-5 before I-405 splits off.
- Signs in the gore of these exits point to the right although the exit is on the other side.
- "Exit only" needs arrows that tell which lanes it means. Exit 1C says it before the lane of the ramp from I-5 South has even joined.

## More to drive
- Make the joystick more forgiving for walking and the helicopter, because it's easy to end up turning in a spiral.
- Add bicycles to ride, which stand at some of the mapped bike racks.
- Add trains to drive, which are parked on sidings off the main line.
- Give trains a sound.
- Park a car that people can drive at 10 percent of the parking lots.

## Better parking
- Turn the symbols on spaces for disabled people so that they're upright from the closest road or aisle.

## Better map
- The large map only knows the tiles that were loaded since the last start, and forgets the oldest ones after 60.

## Ideas
- Woods are green ground with tall grass and only get the trees that are mapped one by one. Scattered trees would look better, but they need a simple mesh for phones.
