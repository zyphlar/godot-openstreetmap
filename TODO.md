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
