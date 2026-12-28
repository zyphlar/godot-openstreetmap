# TODO

## Proof of concept for elevation
The ground is flat everywhere. Try real elevation in one small area with hills, such as the West Hills in Portland, before changing everything.

- Look for elevation data with an open license that the map server can store in a few GB, such as USGS 3DEP or the Terrain Tiles on AWS. Check the credits each one asks for.
- Start with the ground and roads. Buildings, bridges, tunnels, water and the collider all expect the ground at zero.
- Ground heights have to match at tile borders, and roads need a smooth grade across the slope.
- Keep it behind a project setting that is off by default. It has to be part of `finished_format()`, and `TWM_VERSION` has to rise.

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
