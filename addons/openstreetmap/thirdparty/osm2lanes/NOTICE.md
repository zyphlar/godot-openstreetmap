# osm2lanes
`lanes.gd` is a GDScript port of the osm2lanes crate from [osm2streets](https://github.com/a-b-street/osm2streets), based on `osm2lanes/src/algorithm.rs` at commit `ddc26753b3`.

Copyright A/B Street contributors. Licensed under the Apache License 2.0, see [LICENSE](LICENSE).

## Changes from the original
- Two way roads with `lanes=1` get a single shared lane.
- Lane counts fall back to `turn:lanes`, and odd counts include the center turn lane.
- Sidewalks also come from `sidewalk:left`, `sidewalk:right` and `sidewalk:both`, and aren't inferred when tags are missing.
- Parking also comes from `parking:left`, `parking:right` and `parking:both`, and keeps its orientation.
- Lane widths depend on the road class and are typical values in meters.
- Highways, ramps and single-lane one-way roads get shoulders, and there are always two car widths of room.
- Turn lanes are ordered correctly when driving on the left.
- Railways aren't handled.
- Bike lanes get a buffer from `buffer`, `separation` and `track`, which knows its barrier, and `shared_lane` marks the outer driving lane.
- Paths with `segregated=yes` have separate lanes for bicycles and people, and cycleways that people may walk on are shared.
