# OSM2World
`heights.gd` and `roofs.gd` are based on [OSM2World](https://github.com/tordanik/OSM2World) at commit `ac4473ce0c`, and rewritten in GDScript.

Copyright OSM2World contributors. Licensed under the MIT License, see [LICENSE](LICENSE).

- `heights.gd` follows `LevelAndHeightData.java` and `BuildingDefaults.java`.
- `roofs.gd` follows the classes in `org.osm2world.world.modules.building.roof`.
- `building_parts.gd` in the addon folder follows `Building.java` in how it finds the parts of a building.

## Changes from the original
- Roofs with a ridge are the lowest of a few planes instead of a triangulation along inner lines.
- Hipped roofs use the straight skeleton of this addon, and fall back to the ridge when that fails.
- Buildings without a mapped height get one level and a flat roof. With `literal_buildings` off they get a level count from their footprint, and small ones without a roof shape get a hipped roof.
- Towers that start at a `building:min_level` reach down to the roof below them.
- The default roof height is limited on narrow buildings.
- Only the space that parts leave open is filled when parts don't cover the whole building, and the building keeps its own roof when all of its parts start above the ground.
- Indoor levels, sawtooth, chimney, side hipped and mapped roof lines aren't handled.
