![Logo](https://github.com/RodZill4/godot-openstreetmap/raw/master/screenshot.png)

# godot-openstreetmap
Rendering 3d scenes from openstreetmap data...

## Setup
1. Copy `env.example` to `.env`. Git ignores `.env`, and it holds what differs between installations.
2. Set `MAP_SERVER_URL` in it to the address of a map server. [Start one](server/README.md) on your own computer, which is what `env.example` expects, or install one for everybody who plays your game.

Exported apps contain the address that's in `.env` during the export, and nothing else from that file. The OpenStreetMap plugin does that, so keep it turned on in the project settings. An environment variable with the same name wins over the file.

## Running
Open the project in Godot 4.8 and run it, then choose a place in the menu. Tiles come from a map server and are cached under `user://tiles3d`. The game waits and tries again when the server is busy. The menu shows how much space that takes and can clear it. Turn on `show_tile_states` on the map to see the loading state of every tile as a sign above it.

- **Driving**: arrow keys to drive, space to brake, and E to get out and in
- **Walking**: arrow keys to walk, and space to jump, also onto cars and low roofs
- **Cycling**: one in three mapped bike racks has a bicycle, and every game picks others. The arrow keys pedal, slow down and steer, and space brakes harder. It turns on the spot when it stands, and its wheels climb edges of up to 9 inches (23 centimeters)
- **Trains**: some sidings, spurs and yards have a train. Get in at the locomotive, use the up and down keys for the speed, and hold space for the horn. Left and right choose the track at the next switch, and crossings close when the train comes. Your train stops by itself before other trains. Passenger trains that run on their own wait 20 seconds at each station, and the boards there tell when the next one comes. Walk in through an open door, or press E beside it, and walk through the cars while the train moves. Press E beside a bench to sit down. At a stop you walk out again. Press E at the front of a train or tram to drive it yourself, from outside while it stands or from the end of the aisle at any time. Its doors open when you stop at a platform, and the train goes on by itself after you leave the controls. The top of the screen tells the next station and how long it takes to get there
- **Flying**: airports have a biplane, a private jet and a helicopter, and helipads have a helicopter. In the planes W and S change the speed, left and right turn, down lifts the nose and up lowers it. In the helicopter W and S climb and descend, and the arrow keys turn and fly forward and back. Space and shift work like W and S. Planes need a few seconds on the runway first, and the jet flies more than twice as fast as the biplane
- **Other cars**: one of ten parking lots has a car to drive
- **Map**: M, a click or a tap opens the small map in the corner, which shows the parked vehicles too. Drag it to move and use the wheel or two fingers to zoom. It has street names and keeps the places that you passed. Zoom out to see about a hundred kilometers around, which needs a map server that draws [wide maps](server/README.md#wide-maps). Choose a place with a click and press "Go here" to start there

The top speed of the car is 75 mph, which `MAX_SPEED` in `vehicle.gd` sets.

Drag the view with the mouse or a finger to look around, or use the right stick of a gamepad. The camera returns behind a moving vehicle after two seconds.

Phones get a stick and buttons on the screen. Upright phones drive the car with the stick alone, where pulling back brakes first and then reverses. The Full screen button is there on computers, where F11 does the same, and in browsers where the page may use it. `openstreetmap_demos/touch_controls.gd` presses the same actions as the keyboard, and it also appears on computers after the first touch.

The red end of the compass at the top points north, and the game shows your speed at the bottom left in real units. `openstreetmap_demos/hud.gd` draws both. `openstreetmap_demos/driver.gd` knows what the player controls, and any vehicle in the group `vehicles` can be next. `openstreetmap_demos/parked_vehicles.gd` puts vehicles on the places that every tile lists. It also picks the bike racks that have a bicycle. In the addon, `vehicle_places.gd` finds those for trains, `parking.gd` those for cars, and `airport_places.gd` those for aircraft, which are parking positions and aprons first, then parking lots and the grass beside a runway. `airfields.gd` draws runways, taxiways and helipads.

The menu lists cities from `openstreetmap_demos/cities.json`, where an optional `heading` sets the compass direction that you face at the start. Other places need a latitude and longitude. The car starts on the closest street when a place without a heading is inside a building or in the water. Enter in one of those boxes starts the game too. `game_state` remembers the place, and `demo.gd` reads it at the start. Central Moscow (55.75, 37.6) has plenty of colored buildings. A flipped car gets back on its wheels after two seconds.

Linux builds use Wayland and fall back to X11 without it. Start them with `--display-driver x11` to choose X11 yourself. The interface follows the scale of the system.

## Map server
The game never downloads from OpenStreetMap itself. A map server does it once for everyone, with limits for disk space and requests, and [server](server/README.md) has it with instructions. Projects that only use the addon can set `openstreetmap/map_server` in the project settings instead of `.env`.

The server can also convert tiles ahead of time, which makes new places appear several times faster. The game downloads finished tiles where it finds them, and converts the others itself from the maps. Finished tiles also contain the meshes of roads, bridges, tracks and the ground from `ready_meshes.gd`, and map objects with changed settings build their own. `osm.finished_format()` tells which ones fit, and the server needs an update whenever `TWM_VERSION` changes.

The map node also downloads the maps around the visible ones, and builds the hidden tiles behind the borders that the center moves to. `rings_ahead` and `build_ahead` on the map change that, and phones with little memory do better without `build_ahead`.

A jump to another place loads everything around it at full speed, with up to three tiles at a time. The map emits `loading_started` and `loading_finished` around that, and the demos pause the game and hide the 3D view behind a loading screen in between. `get_loading_progress()` returns how far it is, from 0 to 1.

Maps stay on the device. Those older than a day get downloaded again while their area is open, and the stored ones stay in use until then and without internet. Set `osm.max_map_age_hours` to change that, and 0 keeps them forever.

## Downloads on the web
The main menu of the web version offers the app for other systems when there's a `downloads` folder beside `index.html`. Put the files there together with a `downloads.json` that lists them, with sizes in bytes. `name` has to be Android, Windows, Linux or macOS for the menu to put the visitor's own system first.

```json
[ { "name": "Windows", "file": "godot-openstreetmap-windows.zip", "size": 97971749 } ]
```

## Building colors
Buildings use the `building:colour` and `roof:colour` tags from OSM, and fall back to a typical color for `building:material` and `roof:material`. Those materials also have a look of their own, with bricks, stone blocks, wood siding, metal ribs, glass panes, concrete panels, plaster, tiles or plants. Add more to `MATERIALS` in `global/osm.gd`. Buildings without any of those tags get neutral walls and roofs. Change `default_color` on a roof material to pick another roof color.

This is also an example of how to bring more OSM data into a scene:
1. `global/osm.gd` reads the tags in `gen_twm`, and `building_parts.gd` picks a color for every part before it's written to the cached tile. Increase `TWM_VERSION` when the layout changes.
2. `scripts/tile3d.gd` reads them back into `data.buildings` in `load_twm`.
3. `buildings.gd` passes them to the mesh as vertex colors.
4. `materials/building_tint.gdshaderinc` applies them to the wall and roof textures. A vertex alpha of zero means the color is unknown, and other values tell the material.

## Building types
The vehicle demo draws houses, churches, shops, offices, government buildings, hospitals, train stations, airport terminals and parking garages in their own style. The type comes from the tags of the building itself, which is the `building` value, or `amenity`, `shop`, `office`, `government` and `parking` when that's just `yes`. Shops and offices that are mapped as points inside a building don't count.

- `building_kinds.gd` lists the tag values for every kind, and the colors for buildings that don't have one in OSM.
- `materials/building_kinds.gdshaderinc` draws the windows, storefronts, pilasters and open parking decks. Add a kind to both files, and its bay width to `buildings.gd` and `mat_building_wall.gdshader`.

## 3D buildings
Buildings follow the [Simple 3D Buildings](https://wiki.openstreetmap.org/wiki/Simple_3D_Buildings) tags. `building:part` areas replace the outline of their building, each with its own `height`, `min_height`, `building:levels`, `building:min_level`, colors and roof. Big Ben (51.5007, -0.1246) and Saint Basil's Cathedral (55.7525, 37.6231) are good places to look at.

- Buildings without a height or level count get one level, and roofs without a shape are flat. Turn off `openstreetmap/literal_buildings` in the project settings (with Advanced Settings on) to guess levels and hipped roofs from the size of the footprint instead. Tiles convert again when this changes.
- Houses and churches are an exception and get a pitched roof when OSM has none for them. This only counts for buildings that are tagged as houses, such as `building=house` or `building=residential`, and for churches. Turn off `openstreetmap/pitched_houses` for flat roofs.
- Levels count as 3 meters each. A mapped roof shape without a height gets a typical one.
- Roofs can be `flat`, `gabled`, `hipped`, `half-hipped`, `pyramidal`, `skillion`, `gambrel`, `mansard`, `saltbox`, `round`, `dome`, `onion` and `cone`. Other shapes are drawn flat.
- `thirdparty/osm2world/` works out heights and roof shapes. It's based on [OSM2World](https://github.com/tordanik/OSM2World), under the MIT License.
- `building_parts.gd` matches parts to buildings when a tile is converted. Towers that start at a `building:min_level` reach down to the roof below them. Toll booths and other small buildings on a road stand on its surface, which `road_decks.gd` knows, and bridge supports without a height end below the deck.
- `buildings.tscn` draws the result.

## Roads
Roads show their real lanes, with center lines, lane lines, turn arrows, bike lanes, parking, stop lines, crossings, curbs and sidewalks. Bike lanes and cycleways are green. Mapped buffers get hatching, `cycleway=track` and `separation` add a low curb or posts, `shared_lane` puts bicycles and arrows on the outer lane, and paths with `segregated=yes` have a separate side for people. Lane lines stop where lanes shift too abruptly, which `MAX_SWERVE` in `roads.gd` sets. Paved streets get raised curbs that drop at crossings and driveways, except for motorways and trunk roads without sidewalks. Lanes come from tags such as `lanes`, `turn:lanes`, `cycleway`, `parking:lane`, `sidewalk` and `placement`. Extra lanes taper in where two ways with different lane counts meet, and markings stop at junctions and crossings.

- `thirdparty/osm2lanes/lanes.gd` turns the tags of a way into lanes. It's a GDScript port of [osm2lanes](https://github.com/a-b-street/osm2streets) by the A/B Street contributors, under the Apache License 2.0.
- `road_network.gd` cuts ways into pieces and junctions when a tile is converted.
- `roads.tscn` draws the result. Add it to the `map_objects` of a map, and turn off `draw_markings` for plain roads.
- `traffic_signs.tscn` draws traffic lights and stop signs from `highway=traffic_signals` and `highway=stop`, one for every direction they're mapped for. OSM only maps where cars stop, so a light stands on the far side of the intersection with a head over every lane, or hangs over the middle where no pole fits. Street names stand on the corners where two streets with different names meet, in green and shortened to names like Winter St SE in the Americas and in blue elsewhere. `sign_names.gd` holds the short forms. Long names lose more letters, like MLK Jr Blvd, and overhead signs split the longest ones in two lines. ONE WAY signs face every road that meets a one-way road, and DO NOT ENTER signs stand at its wrong end. Outside of the Americas these are blue arrows and red no-entry discs. Lit lamps grow with distance and stay visible from far away, which `full_size_distance` on the material controls. Crossings with `crossing=traffic_signals` have signals for people on foot at both ends, which change together with the lights for cars.
- `guide_signs.gd` places overhead signs ahead of highway exits and splits, and `traffic_signs.tscn` draws them. They come from `destination`, `destination:ref`, `destination:ref:to` and `destination:street`, also with `:lanes`, and `turn:lanes` turns their arrows. Exit numbers come from `junction:ref` on a ramp or from `ref` on a `highway=motorway_junction`. Every destination gets one panel above all lanes that lead there. When an exit farther ahead leads to the same place, the panel takes its number, routes and distance from there. Mappers leave out most directions such as I 405 North, and the game finds them on the ramps around. Exits on the left get a yellow LEFT plate.
- `advance_signs.gd` announces exits half a mile and a mile ahead, or 500 meters and a kilometer where speed limits aren't in miles. Exits less than 800 feet apart share a sign that lists them, which follows chapter 2E of the MUTCD. The exits often lie several tiles away, and the map server adds the highways around a tile to its map for this. They never stand before the place where a highway splits from another one, and the first one stands closer to the exit when the space is short. Lanes that only lead to an exit get a yellow EXIT ONLY panel, and a small sign with the number stands where the ramp leaves.
- `small_signs.gd` puts the advised speed (`maxspeed:advisory`) at the start of ramps, and the name of a street on its bridge above a freeway. Guide signs get blue plates for hospitals, parking, fuel, food, lodging and other `SERVICES` in `destination:symbol`.
- `parking.gd` collects open parking lots, and single spaces where OSM has `amenity=parking_space`. Lots without mapped spaces get assumed ones along their aisles. Disabled spaces have a wheelchair symbol, and a striped aisle and a sign where there's room. They only appear where they're mapped as an area or a point, such as `parking_space=disabled`, because `capacity:disabled` on a lot doesn't tell where they are. `roads.tscn` draws all of it.
- `garages.gd` gives parking garages (`building=parking` or `parking=multi-storey`) floors, ramps, parapets and parking spaces to drive on, wherever a driveway leads into them. `building:levels` and `building:min_level` set the floors, and a driveway climbs to garages that start above the ground. Parking spaces fill every floor along the walls, in double rows between them and beside mapped aisles, with a free aisle in front of each. Areas with `parking=underground` around a street tunnel become rooms at the height of that street, and so do those with a `highway=service` tunnel of their own. On a slope the lowest floor is level at one of the driveways, the hill inside the walls goes away, and driveways farther up lead to the floor at their height. Garages that are small or without a driveway keep plain walls, and so do those on a slope across the border of two tiles.
- `bike_racks.gd` draws mapped bike racks (`amenity=bicycle_parking`) with one hoop for every two bicycles in `capacity`, in a row along the closest curb. Bollards and lockers get their own shape, and racks inside buildings or on other levels stay out. Add shapes to `KINDS`.
- `barriers.gd` draws mapped fences, walls, hedges, guard rails, chains and bollards (`barrier=*`) as solid lines with gaps where gates, roads and paths go through. `fence_type`, `wall`, `material`, `height` and `colour` change the look, and fences without a type are chain link. Add kinds to `KINDS` and looks to `STYLES`. Barriers on bridges and in tunnels stay out.
- `platforms.gd` draws railway platforms with `railway=platform` as a low slab with a yellow edge, at the height of raised tracks where those have one. It cuts out tracks and lanes, and adds name plates and a board with the next train from `trains.gd`, its destination and its track. Stops without a mapped platform only get the board. `skirts.gd` adds slopes from low platforms and helipads to the ground around them, `walkways.gd` adds ramps where a footpath meets something a bit higher, and `steps.gd` puts treads on mapped steps.
- `stations.gd` lets people walk through stations with tracks above the ground. It finds the halls around platforms, opens their indoor paths, and tells `elevation.gd` which of them stay on the ground, climb as stairs, or lie on a floor or a platform. `platforms.gd` and `passages.gd` then open platforms and roofs above the stairs. Platforms and paths below the ground stay hidden. Everything at a station is level, which `level_ground.gd` does for the ground and `elevation.gd` for raised tracks and platforms.
- `landmarks.gd` makes some buildings easy to recognize. Canopies with `amenity=fuel` get posts, pumps, concrete around them and the name of the brand, and a building beside them without a known use becomes the store. Churches without a mapped roof get a pitched one, and a steeple with a cross. Control towers get a glass cab at the top, and hospitals, train stations and terminals have facades of their own with their name on them. Other roofs without walls stand on posts. Mapped roofs, parts and heights always win. Add brands to `BRANDS`.
- `roads_poly.tscn` is a simpler choice that draws one flat strip per way in a material of your own.

### Bridges
Bridges rise just far enough to leave room above the roads, railways and paths below, which is the mapped `maxheight` or 5 meters for vehicles and 3 meters for people. Mapped layers only tell which road is on top. Bridges above a creek only rise by about a meter, which `CREEK_CLEARANCE` sets. Where nothing passes below, bridges climb towards 5.5 meters and short ones stay low. Ramps climb at about 6% and continue on the connected roads when a bridge is too short. Heights are smoothed for an even ride, and intersections on a ramp are level. Crosswalks stay on the ground when there's room for the ramp after them.

- `elevation.gd` works out the heights when a tile is converted. Change `SMOOTH_LENGTH` and `SLOPE` there for gentler or shorter ramps. Tiles also use the maps of their neighbors, so that roads line up at the border. High bridges reach farther than that, and tiles that share a corner agree on their heights with `build_tile`. Paths along a bridge lie as high as the road beside them. A tile is converted and drawn again when a neighbor arrives later. A map emits `redraw_started` and `redraw_finished` around that, and the demos keep the car on the road with them.
- `road_surface.gd` joins the decks of roads that split or merge into one surface without steps.
- `bridges.tscn` draws decks, railings and piers. Piers stay off the roads and paths below. Add it to the `map_objects` next to `roads.tscn`.
- `collider.tscn` makes the decks solid. Turn off `bridges` if you don't need that.
- Bridges with two decks, like the Fremont Bridge in Portland, get room for the traffic between them.
- `lane_alignment.gd` lines up the lanes of a road wherever its tags change. Lanes that go on stay in place, new ones open slowly beside them, ramps lead to the outer lanes of a highway, and short stretches without a lane that the road has on both sides get it. Change `DRIFT_TIME` and `TAPER_TIME` there for longer or shorter transitions.
- `bridge_structures.gd` adds what makes a bridge look like its type, from `bridge:structure` on its roads or on the `man_made=bridge` outline around them. Trusses, arches, suspension bridges and cable-stayed bridges get their own shape, and `bridge:movable=lift` adds towers. Suspension and cable-stayed bridges hang from their mapped towers, which are tagged `bridge:support=pylon` or `man_made=tower` with `tower:type=bridge`, and get a usual pair of towers where none are mapped. The cables beyond the towers end at the next mapped `bridge:support`, or where the road bends. Other bridges only have a deck and piers. Trusses stand above the road on bridges with up to four lanes, below it on wider ones, and between the decks where there are two. Parallel roads and paths share one structure. Good examples in Portland are the Hawthorne, Fremont, Marquam and Tilikum bridges (45.5131, -122.6690).
- `height_at` on a map returns the height of the road at a position, and that's how the demos put you on top of a bridge.

Lanes use typical widths, scaled like the rest of the map. Traffic drives on the left where that's the rule, and center lines are yellow in the Americas and white elsewhere.

### Tunnels
City streets go down to their tunnels on ramps between two walls, and everything above stays on the ground. Motorway and trunk tunnels run along the ground in a tube, because the ground is flat and they often go through a hill. So do tunnels that lead straight onto a bridge. Streets that cross above those go up like a bridge, and buildings above them stand on the roof of the tunnel.

- `elevation.gd` picks the tunnels to draw with `MAX_TUNNEL`, because streets above a long one would all go up. `LEVEL_TUNNELS` lists the roads that stay on the ground, and `maxheight` sets how deep the others go.
- `cuttings.gd` opens the ground above ramps. Tiles without any keep a plain square.
- `passages.gd` works out the walls and ceilings when a tile is converted. It also opens buildings where a road runs through, such as `tunnel=building_passage`. Tracks get an opening that trains fit through, and buildings or roofs that are too low for them become higher.
- `bridges.tscn` draws tunnels and passages, and `collider.tscn` makes them solid together with the bridges.

### Railways
`tracks.tscn` draws `railway=rail`, `light_rail`, `tram`, `narrow_gauge` and `subway` where they aren't in a tunnel. Add it to the `map_objects` of a map. Tracks lie on gravel with sleepers, and are flush with the surface where a road or path crosses them or where they run in a street. Railway bridges get decks, piers and structures like those of roads.

`railways.gd` finds the crossings, and `traffic_signs.tscn` draws them. Every road that crosses a track gets a crossbuck, and `crossing:light` and `crossing:barrier` on the crossing add lamps and arms. Tracks that run along a street only get signs where OSM has them.

With [traffic](#traffic) on, `trains.gd` lets a freight or passenger train pass every few minutes on main and branch lines, and light rail, trams, subways and monorails more often. They also run on tracks in a street, where trains and cars stop for each other. The lamps start to blink 15 seconds before it arrives, the arms come down, and cars, cyclists and pedestrians wait. Trains brake for the player. No train enters the track that another one needs to stop. When one comes towards it or stands in its way, a train that runs on its own takes a free track at the next switch, and otherwise it waits for 20 seconds and backs away. With a player on board it waits and opens its doors. `train_route.gd` finds the trains ahead and the way around them. Near a station, the next train always stops there, and it has a schedule up to 90 seconds ahead. Trains stop at the middle of their platform, and pass stations where only other tracks have one. Those that carry people turn back where the track ends. A node in `driver` with `is_driven`, `throttle` and `is_blowing` takes over the running train, like `cab.gd` of the demo. Large stations also use the sidings that have a stop. Doors above a low platform get stairs. The next station may lie far beyond the loaded map, and only our own map server knows it then. Change `pause_min` and `pause_max` in `trains.gd` for more or fewer of them, or turn off `has_trains` on `traffic.tscn`.

## Traffic
Turn on `openstreetmap/traffic` in the project settings (with Advanced Settings on) to get a few cars, cyclists and pedestrians. It's on in the demos and off for other projects, and a map without it does no extra work. Browsers on phones and tablets never get traffic, because it slows them down too much. Settings can differ by platform, and `openstreetmap/traffic.web` with a value of false turns traffic off in all browsers.

- `traffic_lanes.gd` turns the roads and paths of a tile into lanes in the background. Cars use the lanes of streets, cyclists use bike lanes, cycleways and quiet streets, and pedestrians use sidewalks, footways and crossings.
- `traffic.gd` moves everyone around the center of the map. Cars keep to `maxspeed`, turn where the lane allows it, wait at red lights and stop signs, and take turns at junctions. Change `cars`, `cyclists`, `pedestrians` and `radius` on `traffic.tscn` for busier streets.
- Put your own vehicle or character in the group `traffic_obstacles`, and traffic brakes for it. Cars near these nodes are solid, while cyclists and pedestrians aren't.
- `traffic_models.gd` builds the vehicles and people in code, and `CARS` holds the size of every car.

## Car sounds
`car_sounds.tscn` plays the engine, tires and wind of the car as a low hum that rises with its speed. Change `volume_db` on it for a quieter or louder car. `asset_scripts/make_car_sounds.py` synthesizes the recordings, and they're under the license of this project. Import them without compression, because Godot's compressed sounds click at the end of each loop. `aircraft/aircraft_sounds.gd` does the same for the rotor and propeller. `train_sounds.gd` in the addon plays trains, and passing ones get louder as they come closer.

## Artwork
`artworks.tscn` draws `tourism=artwork`, memorials, monuments and obelisks. Add it to the `map_objects` of a map. Statues, busts, sculptures, murals, reliefs, stones, obelisks, plaques, totem poles and crosses each have a shape in `artworks.gd`, and `KINDS` there tells which `artwork_type` or `memorial` gets which one.

- `height`, `min_height`, `colour`, `material` and `direction` count. A statue with `location=roof` stands on the roof below it instead of the ground.
- Without a direction, artwork looks at the closest street, and at the street of its address on a building.
- Names and subjects pick a rider, a pioneer or one of the `ANIMALS`. OSM doesn't describe other artwork, and it gets a plain figure or an abstract shape.
- Murals, reliefs and plaques hang on the closest wall, and murals show a made-up pattern.

## Grass and water
`areas.gd` collects mapped parks, gardens, lawns, woods, cemeteries, school grounds and residential land as grass, plus rivers, lakes and pools as water. Meadows, heath and woods get tall grass in the vehicle demo, and everything else is a mowed lawn. Change its `GREEN` and `WILD` lists to pick other kinds of land. Creeks, canals and ditches that are only mapped as a line get their mapped `width` or a usual one from `CREEKS`, and stay hidden where they run through a tunnel or culvert. A river's outline often continues for miles outside a tile, so the complete outline is downloaded once and shared by every tile along it. `woods.gd` plants simple trees in woods and forests, conifers for `leaf_type=needleleaved`, broad crowns for `broadleaved` and both elsewhere. They keep away from roads, buildings and water, and phones draw half of them. `SPACING` sets how close they stand. `shores.gd` puts water half a meter below the ground with sloped banks, which `DEPTH` and `BANK` set, and lays solid ground below roads and buildings that stand in water without a bridge.

The sea is what lies on the right side of `natural=coastline`. `sea_areas()` closes the coastline along the borders of a tile, and the map server marks tiles that no coastline crosses with `<sea/>` when they are in the sea.

## Hills
Turn on `openstreetmap/terrain` in the project settings (with Advanced Settings on) to get hills. It's off by default because it's new, and the map server needs `MAP_HILLS=1` for it. `terrain.gd` reads the height of the ground from pictures with a pixel about every 7 meters.
- `road_profiles.gd` levels the roads and railways like engineers do. It fills and cuts the hills until every road climbs gradually, and freeways get the longest and flattest slopes. Change `LENGTHS` there for smoother or steeper roads. A road also gets dug in below a bridge when the bridge would otherwise raise several intersections around it, which `MOVED_JUNCTIONS` sets.
- Every road is a smooth surface of its own just above the ground, which gets carved out below it. Roads stand on earth, and on concrete walls where they are higher than `FLUSH_HEIGHT` in `road_network.gd`.
- Bridges reach smoothly from one side of a valley to the other, and tunnels run through a hill.
- Buildings stand level, and their walls reach down to the lowest ground around them.
- `ground_at` and `height_at` of the map node return the height of the ground and of the top road at a place.
- `horizon.gd` continues the ground for a few kilometers around the loaded tiles, with the same hills and with pictures of the ground from above, which show woods, water, roads and buildings. The map server draws those pictures and serves them at `/ground`, and older servers only get plain land. `draw_horizon` of the map node turns it off. Cameras need a far distance of about 6000 to show all of it. Without terrain, `flat_horizon.gd` draws flat land with the same pictures, and rivers and the sea go straight on beyond them.
- Tiles convert again when this changes, and places take two to three times as long to load.

## Known limits
- Tiles in the middle of a lake or wood learn about it from the map server, unless its outline stays outside of the whole region that the server cuts at once.
- The ground is flat unless you turn on hills. Tunnels for railways, paths and service roads aren't drawn, nor are road tunnels longer than about 400 meters. Where three or more street levels lie on top of each other, such as around Wacker Drive in Chicago, some walls still stand across a lane.
- Junction shapes and stop lines are estimated from the roads that meet, because OSM rarely maps them.
- Many buildings have no height or level count in OSM and get a single level.
- Traffic doesn't know turn restrictions, and it stays out of driveways, parking lots and bus lanes.
- Traffic light poles and signs stand where the curb is estimated to be, and nothing collides with them.
- Buildings are only open where a mapped road or path runs through them, and driveways that end inside stop at the wall.
- A multipolygon building is skipped when some of its outer ways are missing from the tile that holds its center.

## Credits
This project is under the [MIT License](LICENSE), copyright 2017 Rodolphe Suescun. It includes work from other projects:

| What | From | License |
| --- | --- | --- |
| Map data, downloaded while running | [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) | ODbL 1.0 |
| `thirdparty/osm2lanes` | [osm2streets](https://github.com/a-b-street/osm2streets) by the A/B Street contributors | [Apache 2.0](addons/openstreetmap/thirdparty/osm2lanes/LICENSE), [changes](addons/openstreetmap/thirdparty/osm2lanes/NOTICE.md) |
| `thirdparty/osm2world` and part of `building_parts.gd` | [OSM2World](https://github.com/tordanik/OSM2World) by the OSM2World contributors | [MIT](addons/openstreetmap/thirdparty/osm2world/LICENSE), [changes](addons/openstreetmap/thirdparty/osm2world/NOTICE.md) |
| Trees and plants in `car/objects/foliage` | [Low-poly foliage](https://www.blendswap.com/blend/7131) by EugeneKiver, which doesn't tell where its photos of leaves and bark come from | CC0 1.0 |
| The person in `openstreetmap_demos/person` | [Animated Human](https://opengameart.org/content/animated-human-low-poly) by Quaternius | CC0 1.0 |
| Textures named `Marek*` for dry grass, dirt and house walls, and `DE19F1FreisingDoor*` | [OSM Texture Library](https://wiki.openstreetmap.org/wiki/Texture_Library) by Marek Strassenburg-Kleciak | Public domain |
| `icon.png` | [Godot logo](https://godotengine.org/press/) by Andrea Calabró | CC BY 4.0 |
| `ca-certificates.crt` | [Mozilla](https://wiki.mozilla.org/CA), extracted by the curl project | MPL 2.0 |

Anything you publish with this addon has to show "© OpenStreetMap contributors". Exported apps contain the license texts above, and `licenses.gd` shows them with those of Godot in the menu of the demo. Names and colors of brands at gas stations belong to their owners. They only show what the map says, and there are no logos.

### Made for this project
These are under the license of this project too, and Claude, an AI model by Anthropic, wrote the scripts that make them. No pictures, recordings or models of others went into them. The scripts are in [asset_scripts](asset_scripts). Run them again after a change there, from the main folder:

| What | Made by | How |
| --- | --- | --- |
| Brick, lawn, water, roof and grass textures, and the rooms behind windows, in `car/materials` | `python3 asset_scripts/make_textures.py` | Paints shapes and noise from random numbers with a fixed start, which gives the same pictures every time |
| Car, fountain and post box in `car/objects` | `godot --headless --path . -s asset_scripts/make_models.gd` | Bends surfaces along a few outlines and joins them with simple shapes |
| Sounds of the car in `car/sounds` | `python3 asset_scripts/make_car_sounds.py` | Adds up the shots of an engine that ring in an exhaust, and shapes noise for tires and wind |
| Sounds of the helicopter, biplane and jet in `aircraft/sounds` | `python3 asset_scripts/make_aircraft_sounds.py` | The same with rotor blades, and filtered noise with a few tones for the jet |
| Sounds of trains in `addons/openstreetmap/sounds` | `python3 asset_scripts/make_train_sounds.py` | The same with wheels on rail joints and the notes of a horn |
| Simple trees for the distance, `tree_*_near.res` and `tree_*_far.res` | `godot --headless --path . -s asset_scripts/make_distant_trees.gd` | Leaves out most leaves of the trees by EugeneKiver and enlarges the others |

The Python scripts need numpy, and the textures also Pillow and scipy.

Everything else has no files, because the code builds it from the map while the game runs. That includes roads, bridges, buildings, signs, fences, forests, traffic with its people (`traffic_models.gd`), trains (`train_models.gd`), aircraft (`aircraft_models.gd`), bicycles, artwork, gas pumps and steeples. Most of them use the simple shapes of `shapes.gd`.

The signs that show the state of a tile, such as `loading.png`, came with the first version by Rodolphe Suescun.

### Elevation
Hills come from [Terrain Tiles](https://github.com/tilezen/joerd/blob/master/docs/attribution.md), which Mapzen made and Amazon hosts. Anything you publish with hills has to show these credits or a link to them, and games may do that in their menu like the demos:

- ArcticDEM terrain data DEM(s) were created from DigitalGlobe, Inc., imagery and funded under National Science Foundation awards 1043681, 1559691, and 1542736
- Australia terrain data © Commonwealth of Australia (Geoscience Australia) 2017
- Austria terrain data © offene Daten Österreichs – Digitales Geländemodell (DGM) Österreich
- Canada terrain data contains information licensed under the Open Government Licence – Canada
- Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers
- Global ETOPO1 terrain data U.S. National Oceanic and Atmospheric Administration
- Mexico terrain data source: INEGI, Continental relief, 2016
- New Zealand terrain data Copyright 2011 Crown copyright (c) Land Information New Zealand and the New Zealand Government (All rights reserved)
- Norway terrain data © Kartverket
- United Kingdom terrain data © Environment Agency copyright and/or database right 2015. All rights reserved
- United States 3DEP (formerly NED) and global GMTED2010 and SRTM terrain data courtesy of the U.S. Geological Survey
