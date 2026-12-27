# TODO

## Bike path and ramp onto Naito Parkway in Portland
North of Columbia Street, the bike path and ramp at the west end of the Hawthorne Bridge run together into a pile that nobody can ride through. It continues into curbs on Naito Parkway that can't be crossed.

- Places to look at are 45.51361,-122.67444 (ramp down to Naito, way 30260241) and 45.51431,-122.67447 (bridge paths across Naito, ways 150590784 to 150590786).
- The bike lanes along Naito are separate ways there, such as 1349770056 and 1161558136.

## Gray pitched roofs for houses
Assume that houses without a mapped roof have a gray pitched roof. Put this behind a project setting that is on by default, next to `openstreetmap/literal_buildings`.

- Mapped roof shapes and colors still win.
- The setting changes the finished tiles of the map server. Add it to `finished_format()` and raise `TWM_VERSION`.

## Sign pole in an exit near Macadam Avenue in Portland
The overhead sign for "405 North, 26 West, City Center" and "5 North to 84, Seattle" has a pole in the middle of the exit. The barricade beside the road also disappears there.

- The split is probably the one on northbound I-5 at 45.49865,-122.67320, where way 30474373 begins (tile 10436/23446).
- `signs_at` in `guide_signs.gd` is the first place to look. When no post position is free, it places both posts half a meter beside the road without another check. A longer gantry, a single post or a spot farther ahead of the split could solve it.
- Check whether the barricade ends because of the junction shape or because two decks overlap (`_deck_overlap` in `road_network.gd`).

## Bumpy Marquam Bridge in Portland
The I-5 bridge over the Willamette is extremely bumpy and can flip a car, for example on the way north from the sign near Macadam Avenue to OMSI.

- The northbound deck consists of ways 30474374, 356882079, 595610338, 123689401, 5520326 and 98833361, from 45.50307,-122.67342 to 45.51200,-122.66732. The ramp from I-405 joins through 44762903 and 356882080.
- The first suspect is the merge near 45.50690,-122.67090. The `layer` drops there from 4 to 3 on I-5 and from 5 to 3 on the ramp, within pieces of only about 20 meters, and the southbound deck splits right beside it. `elevation.gd` computes the heights.
- The borders between tiles are the second suspect, since the bridge crosses several of them.
- The lower deck collapses into the upper deck on the way south. That deck consists of ways 239364258, 123689393, 98833497, 5528057, 5520348 and 356882082, from 45.51273,-122.66796 to 45.50288,-122.67455. Most of it has `layer` 2 and changes to 3 at 45.50677,-122.67114, below decks with 3 and 4. The decks need `CLEARANCE` between them along the whole bridge.
- Test it by driving both ways at 27 and 75 mph, from I-5 and from the I-405 ramp.

## Advance signs ahead of highway exits
Exits and splits only have a sign about 30 meters ahead (`DISTANCE` in `guide_signs.gd`), which leaves no room to change lanes. Add advance signs like those in the MUTCD, chapter 2E. The section numbers and distances below come from the Texas edition of 2025, which follows the federal 11th edition.

- Most exits get signs 1 mile and 1/2 mile ahead, and a third one 2 miles ahead where there's space. Minor exits get one between 1/2 mile and 1 mile ahead (2E.23).
- Signs keep at least 800 feet between each other (2E.21).
- Advance signs show the same text as the sign at the exit, with the distance as the last line, such as "1/2 MILE". Within 1000 feet they show feet (2E.23).
- Exits less than 800 feet apart share a sign that lists the next two or three with their distances (2E.24).
- Splits with a lane that can go both ways have one arrow per lane on their signs, about 1/2 mile and 1 mile ahead (2E.40).

More ideas from the same chapter:
- A yellow "EXIT ONLY" panel for lanes that end at an exit (2E.28)
- A small "EXIT" sign with its number where the ramp leaves the road (2E.26)
- Signs for the road that goes straight on, where that isn't obvious (2E.27)
- Exit numbers on a plaque above the sign, on the side of the exit (2E.23)

Signs a mile ahead often belong to an exit several tiles away, and tiles are only about 400 meters wide. The converter needs a way to find exits outside its own maps first.

## Bridges that look like their type
All bridges have the same deck, railings and piers. Read `bridge:structure` and draw a plain version of each type.

- The stored maps of Portland have `beam`, `truss`, `arch`, `suspension` and `girder`. Good examples are the Fremont Bridge (arch) and the Hawthorne Bridge (truss).
- The Marquam Bridge is the difficult case. It's a truss with two decks, and none of its road ways in the stored maps has `bridge:structure`. Look for the tag on a `man_made=bridge` outline too, and choose a sane default without it.
- Several ways often form one bridge, such as both directions or a path beside the road. They need to share one structure.
- `bridges.gd` draws the bridges now.

## Traffic in desktop web browsers
`traffic.web=false` in `project.godot` turns cars, cyclists and pedestrians off in every browser. Desktop browsers can generally handle them.

- Godot has separate feature tags for phones, `web_android` and `web_ios`, that can replace `web` in the setting.
- Tablets often claim to be desktop computers, and fingerprinting protection can hide the real system. Test both.

## Walkways above parking garages
A complex walkway above a parking garage juts into the road.

- The garage is way 241719008 (`building=yes`, two levels). Around it are footways, steps, gardens and walls with `layer=1`, and others with `layer=-1`.
- The steps 1206016180 and 1206016181 and the tunnel 1206016184 are closest to the intersection. The footway bridge 241719009 is about 90 meters away.
- Check whether the paths rise on ramps that reach into the street. They should start at the height of the garage roof, and steps should climb the whole way within their own length.

## Triple signals at some intersections
Three sets of traffic lights show up at some intersections.

- The intersection itself has a signal (node 338839041), and three crossings within about 20 meters have `crossing=traffic_signals` (nodes 1806799792, 1806799823 and 7501550698).
- The crossings probably each add their own lights in `road_network.gd`, where `piece.signs` gets `traffic_signals`. Crossings that belong to an intersection with signals shouldn't.

## Train crossings and trains
Railways aren't drawn yet. Draw the tracks first, then crossings, and then a train every now and then.

- `railway=level_crossing` (roads) and `railway=crossing` (paths) nodes mark the crossings. `crossing:barrier`, `crossing:light` and `crossing:bell` tell what they have.
- Some streets have tracks in the road.
- Trains belong behind the traffic setting. Barriers have to close early enough, and cars from `traffic.gd` have to stop.

## Flickering where footways overlap
Footways that lie on top of each other flicker (z-fighting).

- `FOOTWAY_LAYERS` in `roads.gd` only separates different surfaces, so two footways with the same surface have the same height.
- Merging footways of one surface into one shape per tile would avoid the overlap. A tiny height difference per way is the simpler choice, but it can still flicker from far away.

## Disabled parking spaces that stand out
Disabled spaces only have blue lines instead of white ones (`parking.gd` and `roads.gd`).

- Paint the wheelchair symbol on the ground, with a blue background or blue lines.
- Add a striped access aisle beside the space, and a sign at its end where there's room.
- Use `capacity:disabled` for lots without mapped spaces.

## Proof of concept for elevation
The ground is flat everywhere. Try real elevation in one small area with hills, such as the West Hills in Portland, before changing everything.

- Look for elevation data with an open license that the map server can store in a few GB, such as USGS 3DEP or the Terrain Tiles on AWS. Check the credits each one asks for.
- Start with the ground and roads. Buildings, bridges, tunnels, water and the collider all expect the ground at zero.
- Ground heights have to match at tile borders, and roads need a smooth grade across the slope.
- Keep it behind a project setting that is off by default. It has to be part of `finished_format()`, and `TWM_VERSION` has to rise.
