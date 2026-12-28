# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The setting is part of `finished_format()`, and tiles without it stay the same as before. `terrain.gd` explains how heights work.

To try it, turn the setting on and put Terrarium pictures of zoom 14 into `user://tiles3d/dem` as `14_x_y.png`. They come from `https://s3.amazonaws.com/elevation-tiles-prod/terrarium/14/x/y.png`, and one of them covers 16 tiles with about 100 kB. San Francisco and the West Hills in Portland are good places to test.

- Load faster. Cutting roads along the bends of the ground turns 143,000 triangles into 775,000 and takes about half a second per tile, so a place loads in 4 to 8 seconds where flat ground needs about one. Cut only where the ground bends, or let the map server do it.
- The map server has to download, store and serve the pictures. The converter needs those around a tile too, and tiles without a picture count as sea level at the moment.
- Add the credits that Terrain Tiles asks for. Each country has its own source, and the list is in `docs/attribution.md` of the tilezen/joerd repository.
- Raise `TWM_VERSION` before a release turns the setting on.
- Roads still tilt sideways by up to 44 percent in a few places. Some lie beside tile borders that a road comes close to without crossing, and the neighbor would have to know it. The others need a closer look.
- Steep hills need smoother roads. Cars get shaken more than on flat ground.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea.
- Hills end visibly at the edge of the loaded tiles. Simple ground from the pictures could continue them into the distance.

## Walking, helicopters and biplanes in the vehicle demo
Remove the third person demo and let players get out of the car and walk in the vehicle demo.

- One button gets in and out of the nearest vehicle, on the keyboard and as a touch button. The car stays where it was left.
- Walking players can jump onto things such as cars, walls and low roofs. Those need a collider that carries a person.
- The camera follows a walking person much like it follows the car (`car/follow_camera.gd`).
- `third_person/player.gd` and `human.tscn` have the person and the animations. `house.tscn` in the plugin and the roof material of the vehicle demo also use files from that folder, so move those before deleting it.
- A helicopter that players can fly stands on every mapped helipad (`aeroway=helipad`) and at every airport (`aeroway=aerodrome`), also at airports without a mapped helipad. Every airport has a biplane too, next to a runway or on an apron. Nothing reads `aeroway` yet, and the models need an open license and a line in the credits.
- Flying is faster and higher than driving. Check how far ahead tiles load, how far away they show, and what the 75 mph limit applies to.

## Minimap in the vehicle demo
Remove the simple demo and show its map view as a minimap in the vehicle demo.

- The minimap sits in a corner and expands to a large map with a click, a tap or a key. The large map keeps the drag, rotate and zoom controls of the simple demo.
- It follows the player and shows where they are and which way they face.
- Phones and browsers have little time left for a second view. Try a flat picture of the ground and roads first, and draw it less often than the main view.
- The vehicle demo uses `test.gd`, `fountains.tscn`, `post_boxes.tscn` and the grass from `simple/`, so move those before deleting the folder.
- With both demos gone, the main menu only needs the place and a start button. Update the README too.
