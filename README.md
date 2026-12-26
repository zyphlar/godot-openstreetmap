![Logo](https://github.com/RodZill4/godot-openstreetmap/raw/master/screenshot.png)

# godot-openstreetmap
Rendering 3d scenes from openstreetmap data...

## Running
Open the project in Godot 4.8 and run it, then pick a demo from the menu. Tiles are downloaded from the OpenStreetMap API and cached under `user://tiles3d`.

- **Simple demo**: map view, arrow keys to move, drag to rotate, wheel to zoom
- **Vehicle demo**: arrow keys to drive, space to brake
- **Third person demo**: arrow keys to run

Type a latitude and longitude at the top right and press Enter to go anywhere. In the vehicle demo this also puts a flipped car back on its wheels. Central Moscow (55.75, 37.6) has plenty of colored buildings.

## Building colors
Buildings use the `building:colour` and `roof:colour` tags from OSM, and fall back to a typical color for `building:material` and `roof:material`. Buildings without any of those tags get neutral walls and roofs. Change `default_color` on a roof material to pick another roof color.

This is also an example of how to bring more OSM data into a scene:
1. `global/osm.gd` reads the tags in `gen_twm` and writes them to the cached tile. Increase `TWM_VERSION` when the layout changes.
2. `scripts/tile3d.gd` reads them back in `load_twm` and adds them to `data.buildings`.
3. `buildings.gd` passes them to the mesh as vertex colors.
4. `materials/building_tint.gdshaderinc` applies them to the wall and roof textures. A vertex alpha of zero means the color is unknown.

## Roads
Roads show their real lanes, with center lines, lane lines, turn arrows, bike lanes, parking, stop lines, crossings, curbs and sidewalks. Lanes come from tags such as `lanes`, `turn:lanes`, `cycleway`, `parking:lane`, `sidewalk` and `placement`. Extra lanes taper in where two ways with different lane counts meet, and markings stop at junctions and crossings.

- `thirdparty/osm2lanes/lanes.gd` turns the tags of a way into lanes. It's a GDScript port of [osm2lanes](https://github.com/a-b-street/osm2streets) by the A/B Street contributors, under the Apache License 2.0.
- `road_network.gd` cuts ways into pieces and junctions when a tile is converted.
- `roads.tscn` draws the result. Add it to the `map_objects` of a map, and turn off `draw_markings` for plain roads.
- `roads_poly.tscn` is a simpler choice that draws one flat strip per way in a material of your own.

Lanes use typical widths, scaled like the rest of the map. Traffic drives on the left where that's the rule, and center lines are yellow in the Americas and white elsewhere.

## Known limits
- Roads are flat, so bridges are drawn just above the road they cross and tunnels aren't drawn.
- Junction shapes and stop lines are estimated from the roads that meet, because OSM rarely maps them.
- `building:part` isn't drawn, only the outline of the whole building.
- A multipolygon building is skipped when some of its outer ways are missing from the tile that holds its center.
