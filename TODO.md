# TODO

## Train crossings and trains
Railways aren't drawn yet. Draw the tracks first, then crossings, and then a train every now and then.

- `railway=level_crossing` (roads) and `railway=crossing` (paths) nodes mark the crossings. `crossing:barrier`, `crossing:light` and `crossing:bell` tell what they have.
- Some streets have tracks in the road.
- Trains belong behind the traffic setting. Barriers have to close early enough, and cars from `traffic.gd` have to stop.

## Proof of concept for elevation
The ground is flat everywhere. Try real elevation in one small area with hills, such as the West Hills in Portland, before changing everything.

- Look for elevation data with an open license that the map server can store in a few GB, such as USGS 3DEP or the Terrain Tiles on AWS. Check the credits each one asks for.
- Start with the ground and roads. Buildings, bridges, tunnels, water and the collider all expect the ground at zero.
- Ground heights have to match at tile borders, and roads need a smooth grade across the slope.
- Keep it behind a project setting that is off by default. It has to be part of `finished_format()`, and `TWM_VERSION` has to rise.
