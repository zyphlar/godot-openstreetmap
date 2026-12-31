# Map server
The game gets its maps from this server and never contacts OpenStreetMap itself. The server downloads the free [Geofabrik extract](https://download.geofabrik.de/) of a state or country when somebody drives there for the first time, cuts a region of about 28 by 28 km out of it, and keeps both on disk for everyone else.

That takes about a minute for a new state and 10 to 30 seconds for another region in it, and the game shows the time that's left. Everything inside of a region is ready after that. While it cuts a region, it also follows the tracks out of it and writes the next station on each of them, up to 300 km away. The server also prepares the next region before somebody reaches it.

It can also convert tiles for the game, which is most of the work of loading a place. The server does that once with Godot, and phones only download the finished tile. That's optional, and the game converts every tile itself that the server hasn't finished.

The server needs Python 3.9 or newer without other packages, and `cut-map` and `draw-map`, two small programs that come with it. The converter also needs the Godot editor for Linux with the version of the project, but no graphics card or screen.

## Try it on your own computer
```sh
cp server/env.example server/.env
docker compose -f server/compose.yaml up --build
```
Then copy `env.example` in the main folder to `.env`, which points the game to this server.

Without Docker, build both programs first. The headers come from `libosmium2-dev` on Debian and Ubuntu, and `libosmium` on others.
```sh
sudo apt install g++ libosmium2-dev zlib1g-dev
g++ -std=c++17 -O2 -o server/cut-map server/cut_map.cpp -lz -lpthread
g++ -std=c++17 -O2 -o server/draw-map server/draw_map.cpp -lz -lpthread
MAP_CUTTER=server/cut-map MAP_DRAWER=server/draw-map python3 server/map_server.py
```
Add `MAP_GODOT=/path/to/godot` in front of the command to convert tiles as well.

## Install it
Copy `env.example` in this folder to `.env` and change it first. Git ignores `.env`, and it's the place for everything that belongs to your installation. Behind a reverse proxy, set `MAP_TRUST_PROXY=1`. Then pick one of these and add the reverse proxy below.

**With systemd**, after building both programs as above
```sh
sudo install -D -t /opt/godot-osm-maps map_server.py geofabrik.py extracts.py elevation.py wide_maps.py cut-map draw-map
sudo cp -r converter /opt/godot-osm-maps/
sudo mkdir -p /opt/godot-osm-maps/addons
sudo cp -r ../addons/openstreetmap /opt/godot-osm-maps/addons/
sudo install -m 644 .env /opt/godot-osm-maps/.env
sudo install -m 644 godot-osm-maps.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now godot-osm-maps
```
Set `MAP_CUTTER=/opt/godot-osm-maps/cut-map` and `MAP_DRAWER=/opt/godot-osm-maps/draw-map` in `.env`. Set `MAP_GODOT` to the Godot editor to convert tiles, and put it in a place that every user can read, such as `/opt/godot-osm-maps/godot`. Export templates don't work.

**With Docker**
```sh
docker compose up -d --build
```
The image contains Godot and converts tiles. It needs the whole repository to build, and set `MAP_GODOT=` in `.env` to turn the converter off.
Set `MAP_PUBLISH` when the reverse proxy runs on another computer, and make sure that only the proxy can reach that address.

**Reverse proxy.** Browsers only load maps over https when the game itself uses https. This serves them below the web version of the game with nginx, and `/game/` stands for your path:
```nginx
location ^~ /game/maps/ {
    proxy_pass http://127.0.0.1:8016/;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_read_timeout 120s;
}
```
The address for `MAP_SERVER_URL` in the `.env` of the game is then `https://your-site/game/maps`.

`$remote_addr` has to be the real visitor. When another proxy sits in front, set up `real_ip` first, as everybody shares one limit otherwise.

The web version loads maps without freezing when the browser may use threads, which takes two headers on the pages of the game. Without them it still works.
```nginx
location /game/ {
    add_header Cross-Origin-Opener-Policy same-origin;
    add_header Cross-Origin-Embedder-Policy require-corp;
}
```
Leave `MAP_TRUST_PROXY` at 0 when the server is reachable without a proxy, because visitors could make up their address otherwise.

To move to new hardware, copy `.env`, install it there and change the proxy. The cache can stay behind, as it fills itself again.

## Converted tiles
The game asks which tiles around a place are finished. The server puts the others in line, closest first, and converts them in the background with the scripts in `addons/openstreetmap`. When their region isn't ready, it starts with them as soon as it is. Browsers wait for these tiles, because they take much longer to convert them, and other devices do it themselves in the meantime. Every converter needs about 250 MB of memory. Those stop after five minutes without work.

Update the server together with the game. Both have a `TWM_VERSION` in `addons/openstreetmap/global/osm.gd`, and the game ignores the finished tiles of a server with another one. Raise it with every change that makes different tiles, because the server throws away its old ones then. `literal_buildings` in `converter/project.godot` also has to match the project settings of the game.

Finished tiles share `MAP_CACHE_MB` with the maps. A dense city center takes about 1 MB for each tile, because most of that is ready-made meshes, and other places take 400 kB or less. Tiles older than `MAP_MAX_AGE_HOURS` stay in use while the server checks their maps, and only get converted again when something changed.

Ask for a place once to have it ready before anyone visits, with its tile numbers and up to 8 rings around it:
```sh
curl http://127.0.0.1:8016/tiles/53-3/16/32745/21794/3.json
```

## Hills
Set `MAP_HILLS=1` when the game has `openstreetmap/terrain` turned on, and `0` when it doesn't, because the finished tiles only fit one of them. The server then downloads elevation pictures from [Terrain Tiles on AWS](https://registry.opendata.aws/terrain-tiles/) as soon as a tile needs them, and never again while they stay in the cache. One picture covers 16 tiles and takes about 100 kB, so a region needs about 30 MB. They share `MAP_CACHE_MB` with the maps.

Devices that convert their own tiles get the same pictures from this server. `MAP_ELEVATION_URL` can name another source of Terrarium pictures.

## Wide maps
The large map of the game shows about a hundred kilometers around every stored region, and people can jump anywhere on it. `draw_map.cpp` draws these pictures from the extracts that the server has anyway, once for everyone, and `wide_maps.py` keeps them for as long as other maps. The area of a new region gets drawn right after it, and one takes up to 30 seconds, 400 MB of memory and 10 MB on the disk. New regions interrupt that. A neighboring area appears when one of its extracts is stored.

## Limits
Change these in `.env` or with environment variables. `python3 map_server.py --help` lists all of them.

| Setting | Default | What it protects |
| --- | --- | --- |
| `MAP_CACHE_MB` | 3000 | Your disk. The maps that nobody used for the longest time get removed first. A region takes 10 MB around a town or 120 MB in Paris. |
| `MAP_EXTRACTS_MB` | 3000 | Your disk. The same for extracts, which take 100 to 1000 MB each. |
| `MAP_MIN_FREE_MB` | 2000 | Your disk. Maps still get served but not stored when less space is left. |
| `MAP_NEW_REGIONS_PER_HOUR` | 12 | Geofabrik and your processor, from a single visitor who scans the map. Regions that are already stored don't count. |
| `MAP_VISITOR_REGIONS_PER_DAY` | 30 | Other visitors, from one who uses up the regions of the day. |
| `MAP_NEW_REGIONS_PER_DAY` | 100 | Geofabrik and your processor, from all visitors together. |
| `MAP_NEW_BLOCKS_PER_HOUR` | 300 | Your processor, from a single visitor. A block has 8 by 8 tiles, and up to four of them get cut together, which takes a few seconds in a city and counts once. |
| `MAP_MAX_EXTRACT_MB` | 1500 | Your disk. Only a few countries without smaller extracts are larger. |
| `MAP_MAX_NODES` | 15000000 | Your memory. Paris needs about 350 MB. Regions with more points, such as Tokyo, get cut in up to 16 parts, which takes longer and no more memory. |
| `MAP_NEW_WIDE_MAPS_PER_HOUR` | 30 | Your processor, from a single visitor who scans the large map. |
| `MAP_CONVERTERS` | 0 | Your processor and memory. Every converter keeps one core busy while tiles wait, and 0 means one for each core up to 2. |
| `MAP_TILES_PER_HOUR` | 1500 | Your processor, from a single visitor. Devices convert the tiles above this number. |
| `MAP_TILES_PER_DAY` | 15000 | Your processor, from all visitors together. |
| `MAP_NEW_PICTURES_PER_HOUR` | 600 | The source of the elevation pictures, from a single visitor. |
| `MAP_REQUESTS_PER_MINUTE` | 240 | Your connection, from a single visitor. |
| `MAP_MAX_CONNECTIONS` | 64 | Memory. |
| `MAP_MAX_AGE_HOURS` | 168 | Geofabrik. Older maps stay in use while the server prepares new ones, or when Geofabrik is unavailable. |

The server prepares one region at a time. Visitors above a limit get status 429 or 503 with a `Retry-After` header, and the game waits that long. Put a way to contact you into `MAP_USER_AGENT` when the server is public.

The server doesn't log addresses or places. `/status` shows how much is stored, and how many regions and tiles wait.

## Share extracts with other servers
The Overpass server in the `server` folder of overpass-turbo works with the same extracts. On one computer both can share a folder, which saves the second download and the space for it. With Docker that happens on its own, because both use the volume `geofabrik-extracts`. Otherwise set `MAP_EXTRACTS` and `OVERPASS_EXTRACTS` to the same folder, and run both servers as the same user.

- Use the same `MAP_EXTRACTS_MB` and `OVERPASS_EXTRACTS_MB`, because every server makes room by its own limit.
- `extracts.py` has to be the same in both projects. It explains the files in the folder, such as the ones that remember when somebody used an extract.
- The folder has to be on a disk of this computer, because locks may not work on network drives.

## Paths
- `/16/<x>/<y>.osm.gz` has everything that touches a tile of zoom level 16, as gzipped OSM XML. Tiles with a motorway or trunk road also have a `highways` element, with all of those roads in about 2 kilometers as JSON. Tracks have the tags `next_station:forward` and `next_station:backward`, with the latitude, longitude and name of the next station beyond their last and their first node.
- `/area/<relation>.osm.gz` has a complete multipolygon, such as a river, when it touches a stored region.
- `/tiles/<format>/16/<x>/<y>/<rings>.json` has a 1 for every finished tile around a place, a 2 for those that get finished soon and a 0 for the others, row by row. The format is the `TWM_VERSION` with the sum of 1 for literal buildings, 2 for pitched houses and 4 for hills, such as `54-3`.
- `/tile/<format>/16/<x>/<y>.twm.gz` is a finished tile.
- `/elevation/14/<x>/<y>.png` is an elevation picture of zoom level 14 in the Terrarium format, when `MAP_HILLS` is on.
- `/ground/14/<x>/<y>.png` shows woods, water, roads and buildings of the same place from above, for the ground beyond the loaded tiles. `cut_map.cpp` draws it together with the tiles, and places in regions that aren't ready have none.
- `/map/<zoom>/<x>/<y>.png` is a part of a wide map, with zoom level 8, 10 or 12 and 512 by 512 pixels. `/map/8/<x>/<y>.json` lists the towns and airports in it with their kind, population, latitude and longitude. Both get status 503 while the server draws them, and 404 where it has no extract.

Tiles of a region that isn't ready, and areas that may be in it, get status 503 with JSON such as `{"region": "Oregon", "seconds": 42}`, and the list of finished tiles has the same under `preparing`. A region that can't be prepared has a `problem` with a text for the player.

## Test it
```sh
MAP_CUTTER=./cut-map MAP_DRAWER=./draw-map python3 test_map_server.py
python3 test_extracts.py
```

## Credits
`cut_map.cpp` and `draw_map.cpp` read the extracts with [libosmium](https://osmcode.org/libosmium/) and [protozero](https://github.com/mapbox/protozero), under the Boost Software License and the BSD License. [Geofabrik](https://download.geofabrik.de/) offers the extracts for free.

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the Open Database License. The elevation pictures have [their own credits](../README.md#elevation).
