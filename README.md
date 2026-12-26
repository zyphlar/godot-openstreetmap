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

## Known limits
- `building:part` isn't drawn, only the outline of the whole building.
- A multipolygon building is skipped when some of its outer ways are missing from the tile that holds its center.
