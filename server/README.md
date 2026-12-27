# Map server
The game gets its maps from this server and never contacts OpenStreetMap itself. The server downloads small areas from [Overpass](https://wiki.openstreetmap.org/wiki/Overpass_API) when somebody drives there for the first time, cuts them into tiles, and keeps them on disk for everyone else.

It can also convert tiles for the game, which is most of the work of loading a place. The server does that once with Godot, and phones only download the finished tile. That's optional, and the game converts every tile itself that the server hasn't finished.

The server is a single Python file without dependencies, and needs Python 3.9 or newer. The converter also needs the Godot editor for Linux with the version of the project, but no graphics card or screen.

## Try it on your own computer
```sh
python3 server/map_server.py
```
Then copy `env.example` in the main folder to `.env`, which points the game to this server. Add `MAP_GODOT=/path/to/godot` in front of the command to convert tiles as well.

## Install it
Copy `env.example` in this folder to `.env` and change it first. Git ignores `.env`, and it's the place for everything that belongs to your installation. Behind a reverse proxy, set `MAP_TRUST_PROXY=1`. Then pick one of these and add the reverse proxy below.

**With systemd**
```sh
sudo install -D map_server.py /opt/godot-osm-maps/map_server.py
sudo cp -r converter /opt/godot-osm-maps/
sudo mkdir -p /opt/godot-osm-maps/addons
sudo cp -r ../addons/openstreetmap /opt/godot-osm-maps/addons/
sudo install -m 644 .env /opt/godot-osm-maps/.env
sudo install -m 644 godot-osm-maps.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now godot-osm-maps
```
Set `MAP_GODOT` in `.env` to the Godot editor to convert tiles, and put it in a place that every user can read, such as `/opt/godot-osm-maps/godot`. Export templates don't work.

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
The game asks which tiles around a place are finished. The server puts the others in line, closest first, and converts them in the background with the scripts in `addons/openstreetmap`. It uses the lowest priority for that, and about 250 MB of memory for each converter. Those stop after five minutes without work.

Update the server together with the game. Both have a `TWM_VERSION` in `addons/openstreetmap/global/osm.gd`, and the game ignores the finished tiles of a server with another one. Raise it with every change that makes different tiles, because the server throws away its old ones then. `literal_buildings` in `converter/project.godot` also has to match the project settings of the game.

Finished tiles share `MAP_CACHE_MB` with the maps. A dense city center takes about 200 kB for each tile. Tiles older than `MAP_MAX_AGE_HOURS` stay in use while the server checks their maps, and only get converted again when something changed.

Ask for a place once to have it ready before anyone visits, with its tile numbers and up to 8 rings around it:
```sh
curl http://127.0.0.1:8016/tiles/41-1/16/32745/21794/3.json
```

## Limits
Change these in `.env` or with environment variables. `python3 map_server.py --help` lists all of them.

| Setting | Default | What it protects |
| --- | --- | --- |
| `MAP_CACHE_MB` | 2000 | Your disk. The maps that nobody used for the longest time get removed first. A town center takes about 1 MB for 1.7 by 1.7 km. |
| `MAP_MIN_FREE_MB` | 2000 | Your disk. Maps still get served but not stored when less space is left. |
| `MAP_NEW_AREAS_PER_HOUR` | 60 | Overpass, from a single visitor who scans the map. Areas that are already stored don't count. |
| `MAP_DOWNLOADS_PER_DAY` | 2000 | Overpass, from all visitors together. |
| `MAP_CONVERTERS` | 1 | Your processor and memory. Every converter keeps one core busy while tiles wait. |
| `MAP_TILES_PER_HOUR` | 1500 | Your processor, from a single visitor. Devices convert the tiles above this number. |
| `MAP_TILES_PER_DAY` | 15000 | Your processor, from all visitors together. |
| `MAP_REQUESTS_PER_MINUTE` | 240 | Your connection, from a single visitor. |
| `MAP_MAX_CONNECTIONS` | 64 | Memory. |
| `MAP_MAX_AGE_HOURS` | 24 | Nothing, but older maps get downloaded again when somebody asks for them. They stay in use while Overpass is unavailable. |

Only one download from Overpass runs at a time, and the server pauses when Overpass asks for it. Visitors above a limit get status 429 or 503 with a `Retry-After` header, and the game waits that long. Put a way to contact you into `MAP_USER_AGENT` when the server is public.

The server doesn't log addresses or places. `/status` shows how much is stored, and how many tiles wait for the converter.

## Paths
- `/16/<x>/<y>.osm.gz` has everything that touches a tile of zoom level 16, as gzipped OSM XML.
- `/area/<relation>.osm.gz` has a complete multipolygon, such as a river.
- `/tiles/<format>/16/<x>/<y>/<rings>.json` has a 1 for every finished tile around a place and a 0 for the others, row by row. The format is the `TWM_VERSION` with a 1 for literal buildings, such as `41-1`.
- `/tile/<format>/16/<x>/<y>.twm.gz` is a finished tile.

## Test it
```sh
python3 test_map_server.py
```

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the Open Database License.
