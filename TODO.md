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

## Fix the Golden Gate Bridge
- Clear the road at the north end. The buildings mapped for the tower and its base stand in the way, and nobody can drive through.
- Make the cables fit the towers and the deck.
- Put the toll booths at the south end on top of the road, because they sink into it.

## Better roads
- Draw cul-de-sacs whole, because they cut themselves off.
- Keep the width of roads through intersections with turn lanes. Some still narrow like an hourglass in the middle, but lanes almost never get narrower on real roads, because cars have to fit.
- Leave out lane lines for a stretch where a transition is too complex, because no lines look better than wrong ones.
- Draw bike lanes and paths the way they're mapped, such as painted, buffered, separated by posts or curbs, or shared with cars or pedestrians.

## Woods
- Fill mapped woods and forests with low-poly trees, evergreen or deciduous as `leaf_type` and `leaf_cycle` say. Only trees that are mapped one by one show up so far. Phones need a very simple mesh for this.

## Lower rivers
- Draw rivers and other water at least a few inches below the ground around them, and lower the ground beneath. Many rivers are mapped with `layer=-1` and lie in a bed.

## More to drive
- Make the joystick more forgiving for walking and the helicopter, because it's easy to end up turning in a spiral.
- Hide the "Get out" button on touch screens as soon as the car is fast. It stays until the joystick is released.
- Add bicycles to ride, which stand at some of the mapped bike racks.
- Add trains to drive, which are parked on sidings off the main line.
- Give trains a sound.
- Run light rail, trams, trolleys and monorails on their tracks, also where the tracks lie in a street. Cars and trains there have to stop for each other.
- Park a car that people can drive at 10 percent of the parking lots.

## Better parking
- Turn the symbols on spaces for disabled people so that they're upright from the closest road or aisle.
- Make parking garages drivable. Aisles on an upper level (`layer` or `level`) lie on the ground now, and belong on their floor inside the building with ramps between the floors. Check first which garages are only mapped wrong.
- Open underground garages. The entrance tunnel has to branch into the aisles with `layer=-1` and into the parking area around them, which needs a floor, walls and a ceiling.

## Fences and walls
- Draw mapped fences, walls and other barriers, such as hedges, guard rails, bollards and jersey barriers. Cars and people should bump into them, and gates should leave a gap.

## Recognizable buildings
- Make gas stations look like gas stations, with a roof on posts above the pumps and a convenience store beside it.
- Make hospitals, airport control towers and train stations easy to tell from other buildings.
- Assume that churches have a pitched roof and a simple steeple where the map says nothing about their shape.

## Better map
- The large map only knows the tiles that were loaded since the last start, and forgets the oldest ones after 60.

## Credits
- Show the credits for the maps and the elevation in the main menu, and no longer during the game. Check the attribution guidelines of OpenStreetMap and Terrain Tiles first.

## Web version
- Find out why browsers don't list the web version in their history. The page has an ordinary address and answers with status 200, but its title is still the project name with an old version number. The service worker also loads the page again after an update.
