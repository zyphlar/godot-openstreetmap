# TODO

## Finish the elevation prototype
Hills work behind the project setting `openstreetmap/terrain`, which is off by default. The README explains them, and `terrain.gd` explains how heights work. The map server needs `MAP_HILLS=1`. San Francisco and the West Hills in Portland are good places to test.

- Load even faster. A place with finished tiles takes 1.7 to 3.5 seconds on a fast computer, and flat ground 0.5 to 1.1 seconds. Most of it goes into cutting roads and curbs along the bends of the ground.
- Roads tilt sideways by up to 40 percent beside tile borders that they come close to without crossing. The neighbor would have to know them. Hairpins such as those of Lombard Street in San Francisco tilt as much, because their lanes are closer together than the pixels.
- Road tunnels longer than 420 meters stay hidden, and so do all railway tunnels.
- Places below sea level end up at sea level, because the pictures also contain the floor of the sea.
- Distant hills are a single color without woods, roads or buildings.

## Smaller things
- The touch controls are about 20 percent smaller in the Android app than in mobile browsers. Make them as large in the app.
- Cars in the traffic often make sudden U-turns without a reason, and that leads to accidents.
- The grass is far too bright. Tone it down.
- Disabled parking spaces show up where nobody mapped any, and some mapped ones are missing.
- Let players look around freely by dragging the view, with a finger, the mouse or the right stick of a gamepad.

## Better flying
- Aircraft make no sound.
- The ground ends at the edge of the loaded tiles on flat ground, which is easy to see from the air. Hills already have `horizon.gd` for that.
- Airports whose outline is mapped without any runway get no aircraft, because a tile inside of them doesn't know about it.
- Runways have no numbers.

## Minimap in the vehicle demo
Remove the simple demo and show its map view as a minimap in the vehicle demo.

- The minimap sits in a corner and expands to a large map with a click, a tap or a key. The large map keeps the drag, rotate and zoom controls of the simple demo.
- It follows the player and shows where they are and which way they face.
- Phones and browsers have little time left for a second view. Try a flat picture of the ground and roads first, and draw it less often than the main view.
- The vehicle demo uses `test.gd`, `fountains.tscn`, `post_boxes.tscn` and the grass from `simple/`, so move those before deleting the folder.
- With both demos gone, the main menu only needs the place and a start button. Update the README too.
