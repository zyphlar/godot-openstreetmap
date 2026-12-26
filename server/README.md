# Map server
The game gets its maps from this server and never contacts OpenStreetMap itself. The server downloads small areas from [Overpass](https://wiki.openstreetmap.org/wiki/Overpass_API) when somebody drives there for the first time, cuts them into tiles, and keeps them on disk for everyone else.

It's a single Python file without dependencies, and needs Python 3.9 or newer.

## Try it on your own computer
```sh
python3 server/map_server.py
```
Then copy `env.example` in the main folder to `.env`, which points the game to this server.

## Install it
Copy `env.example` in this folder to `.env` and change it first. Git ignores `.env`, and it's the place for everything that belongs to your installation. Behind a reverse proxy, set `MAP_TRUST_PROXY=1`. Then pick one of these and add the reverse proxy below.

**With systemd**
```sh
sudo install -D map_server.py /opt/godot-osm-maps/map_server.py
sudo install -m 644 .env /opt/godot-osm-maps/.env
sudo install -m 644 godot-osm-maps.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now godot-osm-maps
```

**With Docker**
```sh
docker compose up -d
```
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

## Limits
Change these in `.env` or with environment variables. `python3 map_server.py --help` lists all of them.

| Setting | Default | What it protects |
| --- | --- | --- |
| `MAP_CACHE_MB` | 2000 | Your disk. The maps that nobody used for the longest time get removed first. A town center takes about 1 MB for 1.7 by 1.7 km. |
| `MAP_MIN_FREE_MB` | 2000 | Your disk. Maps still get served but not stored when less space is left. |
| `MAP_NEW_AREAS_PER_HOUR` | 60 | Overpass, from a single visitor who scans the map. Areas that are already stored don't count. |
| `MAP_DOWNLOADS_PER_DAY` | 2000 | Overpass, from all visitors together. |
| `MAP_REQUESTS_PER_MINUTE` | 240 | Your connection, from a single visitor. |
| `MAP_MAX_CONNECTIONS` | 64 | Memory. |
| `MAP_MAX_AGE_HOURS` | 24 | Nothing, but older maps get downloaded again when somebody asks for them. They stay in use while Overpass is unavailable. |

Only one download from Overpass runs at a time, and the server pauses when Overpass asks for it. Visitors above a limit get status 429 or 503 with a `Retry-After` header, and the game waits that long. Put a way to contact you into `MAP_USER_AGENT` when the server is public.

The server doesn't log addresses or places. `/status` shows how much is stored.

## Paths
- `/16/<x>/<y>.osm.gz` has everything that touches a tile of zoom level 16, as gzipped OSM XML.
- `/area/<relation>.osm.gz` has a complete multipolygon, such as a river.

## Test it
```sh
python3 test_map_server.py
```

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the Open Database License.
