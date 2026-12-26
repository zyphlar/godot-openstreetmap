#!/usr/bin/env python3
"""Serves OpenStreetMap data for the game in small tiles, and keeps what it gets from Overpass on disk.

Needs Python 3.9 or newer and no other packages. See README.md for how to install it, and SETTINGS for what can be changed in the .env file or with environment variables.
"""

import collections
import gzip
import ipaddress
import json
import math
import os
import re
import shutil
import signal
import socketserver
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ElementTree
from http.server import BaseHTTPRequestHandler
from pathlib import Path

SETTINGS = {
    "MAP_HOST": ("127.0.0.1", "address to listen on"),
    "MAP_PORT": (8016, "port to listen on"),
    "MAP_CACHE": ("cache", "folder for the stored maps, which must not hold anything else"),
    "MAP_CACHE_MB": (2000, "the maps that nobody used for the longest time make room above this size"),
    "MAP_MIN_FREE_MB": (2000, "nothing new gets stored when the disk has less space than this"),
    "MAP_MAX_AGE_HOURS": (24, "older maps get downloaded again when somebody asks for them"),
    "MAP_REQUESTS_PER_MINUTE": (240, "requests for each visitor"),
    "MAP_NEW_AREAS_PER_HOUR": (60, "requests for each visitor that need a download from Overpass"),
    "MAP_DOWNLOADS_PER_DAY": (2000, "downloads from Overpass for all visitors together"),
    "MAP_MAX_DOWNLOAD_MB": (100, "larger answers from Overpass get refused"),
    "MAP_MAX_CONNECTIONS": (64, "connections at the same time"),
    "MAP_TRUST_PROXY": (0, "set to 1 behind a reverse proxy to read the visitor from the last X-Forwarded-For address"),
    "MAP_OVERPASS_URL": ("https://overpass-api.de/api/interpreter", "server to download from"),
    "MAP_USER_AGENT": ("godot-openstreetmap-map-server", "name for the Overpass server, and adding a way to contact you is polite"),
}

# The game asks for tiles of one zoom level, and downloads cover a block of them to keep their number low
TILE_ZOOM = 16
BLOCK_ZOOM = 14
SPLIT = 1 << (TILE_ZOOM - BLOCK_ZOOM)

TILE_PATH = re.compile(r"/%d/(\d{1,5})/(\d{1,5})\.osm\.gz" % TILE_ZOOM)
AREA_PATH = re.compile(r"/area/(\d{1,12})\.osm\.gz")

UPSTREAM_TIMEOUT = 45
# Visitors wait this long for a download that somebody else is ahead of
QUEUE_TIMEOUT = 40
CONNECTION_TIMEOUT = 60
MAX_VISITORS = 20000
# Relations with these tags get downloaded together
AREA_KEYS = {"natural", "water", "waterway", "landuse", "leisure", "amenity", "golf"}
MAX_AREAS = 60
MAX_KNOWN_AREAS = 50000


def read_env_file(path):
    """Returns the values of lines like NAME=value, which may have quotes."""
    result = {}
    if path.is_file():
        for line in path.read_text().splitlines():
            key, separator, value = line.strip().partition("=")
            if separator and not key.startswith("#"):
                value = value.strip()
                if len(value) > 1 and value[0] == value[-1] and value[0] in "\"'":
                    value = value[1:-1]
                result[key.strip()] = value
    return result


def read_settings(environment):
    return {key: type(default)(environment.get(key, default)) for key, (default, _) in SETTINGS.items()}


class Refused(Exception):
    """Tells the visitor to come back later."""

    def __init__(self, status, wait, reason):
        super().__init__(reason)
        self.status = status
        self.wait = max(1, int(math.ceil(wait)))


class RateLimit:
    """Allows a number of events in a period for every key, and they become available again bit by bit."""

    def __init__(self, count, period):
        self.count = float(count)
        self.rate = count / period
        self.entries = collections.OrderedDict()
        self.lock = threading.Lock()

    def take(self, key):
        """Returns zero, or the seconds to wait."""
        with self.lock:
            now = time.monotonic()
            available, last = self.entries.pop(key, (self.count, now))
            available = min(self.count, available + (now - last) * self.rate)
            wait = 0.0 if available >= 1.0 else (1.0 - available) / self.rate
            self.entries[key] = (available if wait else available - 1.0, now)
            while len(self.entries) > MAX_VISITORS:
                self.entries.popitem(last=False)
            return wait


class Cache:
    """Keeps one folder for every download and removes the least recently used ones."""

    def __init__(self, folder, max_bytes, min_free):
        self.folder = Path(folder)
        self.max_bytes = max_bytes
        self.min_free = min_free
        self.lock = threading.Lock()
        self.sizes = collections.OrderedDict()
        self.total = 0
        self.folder.mkdir(parents=True, exist_ok=True)
        entries = []
        for path in self.folder.iterdir():
            if path.name.startswith("new-"):
                shutil.rmtree(path, ignore_errors=True)
            elif path.is_dir():
                entries.append((path.stat().st_atime, path.name, sum(file.stat().st_size for file in path.iterdir())))
        for _, name, size in sorted(entries):
            self.sizes[name] = size
            self.total += size

    def read(self, name, file):
        """Returns the content with its age in seconds, or None."""
        path = self.folder / name
        with self.lock:
            if name not in self.sizes:
                return None
            self.sizes.move_to_end(name)
        try:
            data = (path / file).read_bytes()
            age = time.time() - (path / file).stat().st_mtime
            # Remembers the order for the next start
            os.utime(path, (time.time(), path.stat().st_mtime))
            return data, age
        except OSError:
            return None

    def write(self, name, files):
        size = sum(len(data) for data in files.values())
        if size > self.max_bytes or shutil.disk_usage(self.folder).free - size < self.min_free:
            return False
        new = self.folder / ("new-%s-%d" % (name, threading.get_ident()))
        shutil.rmtree(new, ignore_errors=True)
        new.mkdir()
        for file, data in files.items():
            (new / file).write_bytes(data)
        with self.lock:
            self._remove(name)
            while self.sizes and self.total + size > self.max_bytes:
                self._remove(next(iter(self.sizes)))
            new.rename(self.folder / name)
            self.sizes[name] = size
            self.total += size
        return True

    def _remove(self, name):
        if name in self.sizes:
            self.total -= self.sizes.pop(name)
            shutil.rmtree(self.folder / name, ignore_errors=True)


def tile_corner(x, y, zoom):
    n = 1 << zoom
    return x / n * 360 - 180, math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n))))


def tile_position(lon, lat, zoom):
    n = 1 << zoom
    return n * (lon / 360 + 0.5), n * (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) * 0.5


def block_query(x, y):
    west, north = tile_corner(x, y, BLOCK_ZOOM)
    east, south = tile_corner(x + 1, y + 1, BLOCK_ZOOM)
    return (
        "[out:xml][timeout:30][maxsize:268435456][bbox:%.7f,%.7f,%.7f,%.7f];" % (south, west, north, east)
        + "way->.w;node(if:count_tags()>0)->.n;rel(bw.w)[type=multipolygon]->.r;(.w;.n;node(w.w);.r;);out qt;"
    )


def area_query(ids):
    return "[out:xml][timeout:30][maxsize:268435456];rel(id:%s)[type=multipolygon]->.r;way(r.r)->.w;(.r;.w;node(w.w););out qt;" % ",".join(ids)


def parse(data):
    """Returns the elements of a complete Overpass answer."""
    try:
        root = ElementTree.fromstring(data)
    except ElementTree.ParseError:
        raise Refused(503, 60, "Overpass sent no map")
    if root.tag != "osm" or root.find("remark") is not None:
        raise Refused(503, 60, "Overpass ran out of time or memory")
    return root


def pack(elements):
    root = ElementTree.Element("osm", version="0.6", generator="godot-openstreetmap map server")
    ElementTree.SubElement(root, "note").text = "Map data from OpenStreetMap contributors, openstreetmap.org/copyright, available under the Open Database License"
    root.extend(elements)
    for element in root.iter():
        element.tail = None
        if element.tag != "note":
            element.text = None
    return gzip.compress(ElementTree.tostring(root, encoding="utf-8", xml_declaration=True), 6)


def split_block(root, block_x, block_y):
    """Cuts a block into files for its tiles, with everything that touches a tile."""
    first_x, first_y = block_x * SPLIT, block_y * SPLIT
    tiles = {(first_x + i, first_y + j): (set(), [], []) for i in range(SPLIT) for j in range(SPLIT)}
    nodes, positions = {}, {}
    for node in root.iter("node"):
        id = node.get("id")
        nodes[id] = node
        positions[id] = tile_position(float(node.get("lon")), float(node.get("lat")), TILE_ZOOM)
        tile = tuple(int(math.floor(value)) for value in positions[id])
        if tile in tiles and node.find("tag") is not None:
            tiles[tile][0].add(id)
    tiles_of_way = {}
    for way in root.iter("way"):
        refs = [nd.get("ref") for nd in way.iter("nd") if nd.get("ref") in positions]
        touched = set()
        for a, b in zip(refs, refs[1:] or refs):
            touched |= tiles_on_segment(positions[a], positions[b]) & tiles.keys()
        tiles_of_way[way.get("id")] = touched
        for tile in touched:
            tiles[tile][0].update(refs)
            tiles[tile][1].append(way)
    for relation in root.iter("relation"):
        for tile in set().union(*(tiles_of_way.get(member.get("ref"), ()) for member in relation.iter("member") if member.get("type") == "way")):
            tiles[tile][2].append(relation)
    return {"%d_%d.osm.gz" % tile: pack([nodes[id] for id in sorted(ids)] + ways + relations) for tile, (ids, ways, relations) in tiles.items()}


def split_areas(root, ids):
    """Cuts an answer into a file for every relation, and unknown ones get an empty file."""
    nodes = {node.get("id"): node for node in root.iter("node")}
    ways = {way.get("id"): way for way in root.iter("way")}
    relations = {relation.get("id"): relation for relation in root.iter("relation")}
    result = {}
    for id in ids:
        elements = []
        if id in relations:
            members = [ways[ref] for ref in dict.fromkeys(member.get("ref") for member in relations[id].iter("member") if member.get("type") == "way") if ref in ways]
            refs = dict.fromkeys(nd.get("ref") for way in members for nd in way.iter("nd"))
            elements = [nodes[ref] for ref in refs if ref in nodes] + members + [relations[id]]
        result["area_" + id] = {"area.osm.gz": pack(elements)}
    return result


def incomplete_areas(root):
    """Lists the land and water that reaches out of a block, because the game asks for the rest of it next."""
    ways = {way.get("id") for way in root.iter("way")}
    return [
        relation.get("id")
        for relation in root.iter("relation")
        if any(tag.get("k") in AREA_KEYS for tag in relation.iter("tag")) and any(member.get("type") == "way" and member.get("ref") not in ways for member in relation.iter("member"))
    ]


def tiles_on_segment(a, b):
    """Returns the tiles that a line passes, and a few more next to a diagonal don't matter."""
    steps = max(1, int(math.ceil(4 * max(abs(b[0] - a[0]), abs(b[1] - a[1])))))
    if steps > 4 * 64:
        return {(x, y) for x in _range(a[0], b[0]) for y in _range(a[1], b[1])} if steps < 4 * 1024 else set()
    points = [(a[0] + (b[0] - a[0]) * i / steps, a[1] + (b[1] - a[1]) * i / steps) for i in range(steps + 1)]
    return {tile for p, q in zip(points, points[1:]) for tile in ((x, y) for x in _range(p[0], q[0]) for y in _range(p[1], q[1]))}


def _range(a, b):
    return range(int(math.floor(min(a, b))), int(math.floor(max(a, b))) + 1)


class Maps:
    """Finds maps in the cache, and downloads one missing block at a time."""

    def __init__(self, settings):
        self.settings = settings
        megabyte = 1000000
        self.cache = Cache(settings["MAP_CACHE"], settings["MAP_CACHE_MB"] * megabyte, settings["MAP_MIN_FREE_MB"] * megabyte)
        self.new_areas = RateLimit(settings["MAP_NEW_AREAS_PER_HOUR"], 3600)
        self.downloads = RateLimit(settings["MAP_DOWNLOADS_PER_DAY"], 86400)
        self.upstream = threading.Lock()
        self.resume_time = 0.0
        self.siblings = collections.OrderedDict()

    def get_tile(self, x, y, visitor):
        block = (x // SPLIT, y // SPLIT)
        name = "tile_%d_%d" % block

        def split(root):
            areas = [id for id in incomplete_areas(root) if self.cache.read("area_" + id, "area.osm.gz") is None]
            for i in range(0, len(areas), MAX_AREAS):
                for id in areas[i:i + MAX_AREAS]:
                    self.siblings[id] = areas[i:i + MAX_AREAS]
            while len(self.siblings) > MAX_KNOWN_AREAS:
                self.siblings.popitem(last=False)
            return {name: split_block(root, *block)}

        return self.get(name, "%d_%d.osm.gz" % (x, y), visitor, lambda: block_query(*block), split)

    def get_area(self, id, visitor):
        # A group that turns out to be too large isn't asked for twice
        ids = []

        def query():
            ids.extend(self.siblings.get(id, [id]))
            for other in ids:
                self.siblings.pop(other, None)
            return area_query(ids)

        return self.get("area_" + id, "area.osm.gz", visitor, query, lambda root: split_areas(root, ids))

    def get(self, name, file, visitor, query, split):
        found = self.cache.read(name, file)
        if found and found[1] < self.settings["MAP_MAX_AGE_HOURS"] * 3600:
            return found[0]
        try:
            return self.download(name, file, visitor, query, split)
        except Refused:
            # An old map is better than none
            if found:
                return found[0]
            raise

    def download(self, name, file, visitor, query, split):
        wait = self.resume_time - time.monotonic()
        if wait > 0:
            raise Refused(503, wait, "Overpass is busy")
        if not self.upstream.acquire(timeout=QUEUE_TIMEOUT):
            raise Refused(503, 10, "too many downloads")
        try:
            # Somebody else may have waited for the same block
            found = self.cache.read(name, file)
            if found and found[1] < UPSTREAM_TIMEOUT + QUEUE_TIMEOUT:
                return found[0]
            wait = self.resume_time - time.monotonic()
            if wait > 0:
                raise Refused(503, wait, "Overpass is busy")
            wait = self.new_areas.take(visitor)
            if wait > 0:
                raise Refused(429, wait, "too many new areas for one visitor")
            wait = self.downloads.take("all")
            if wait > 0:
                raise Refused(503, wait, "no more downloads today")
            entries = split(parse(self.fetch(query())))
            for entry, files in entries.items():
                if not self.cache.write(entry, files):
                    log("no space to store a map")
                    break
            return entries[name][file]
        except Refused as refusal:
            if refusal.status == 503 and self.resume_time < time.monotonic():
                self.resume_time = time.monotonic() + min(refusal.wait, 60)
            raise
        finally:
            self.upstream.release()

    def fetch(self, query):
        request = urllib.request.Request(
            self.settings["MAP_OVERPASS_URL"], urllib.parse.urlencode({"data": query}).encode(), {"User-Agent": self.settings["MAP_USER_AGENT"], "Accept-Encoding": "gzip"}
        )
        limit = self.settings["MAP_MAX_DOWNLOAD_MB"] * 1000000
        start = time.monotonic()
        try:
            with urllib.request.urlopen(request, timeout=UPSTREAM_TIMEOUT) as answer:
                body = gzip.GzipFile(fileobj=answer) if answer.headers.get("Content-Encoding") == "gzip" else answer
                data = body.read(limit + 1)
        except urllib.error.HTTPError as error:
            wait = error.headers.get("Retry-After", "")
            raise Refused(503, int(wait) if wait.isdigit() else 15, "Overpass answered %d" % error.code)
        except (OSError, EOFError) as error:
            raise Refused(503, 30, "Overpass can't be reached, %s" % error)
        if len(data) > limit:
            raise Refused(503, 60, "the answer from Overpass is too large")
        log("downloaded %d kB in %.1f s" % (len(data) // 1000, time.monotonic() - start))
        return data


def log(text):
    print(text, flush=True)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "map-server"
    sys_version = ""
    timeout = CONNECTION_TIMEOUT

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/status":
            cache = self.server.maps.cache
            return self.answer(200, json.dumps({"areas": len(cache.sizes), "megabytes": cache.total // 1000000}).encode(), "application/json")
        tile, area = TILE_PATH.fullmatch(path), AREA_PATH.fullmatch(path)
        try:
            wait = self.server.requests.take(self.visitor())
            if wait > 0:
                raise Refused(429, wait, "too many requests")
            if tile and max(map(int, tile.groups())) < 1 << TILE_ZOOM:
                data = self.server.maps.get_tile(*map(int, tile.groups()), self.visitor())
            elif area:
                data = self.server.maps.get_area(area[1], self.visitor())
            else:
                return self.answer(404, b"Not found\n")
        except Refused as refusal:
            log("refused a request, %s" % refusal)
            return self.answer(refusal.status, b"Try again later\n", headers={"Retry-After": str(refusal.wait)})
        self.answer(200, data, "application/gzip", {"Cache-Control": "public, max-age=%d" % (self.server.maps.settings["MAP_MAX_AGE_HOURS"] * 3600)})

    def visitor(self):
        address = self.client_address[0]
        if self.server.trust_proxy:
            address = self.headers.get("X-Forwarded-For", address).split(",")[-1].strip()
        try:
            parsed = ipaddress.ip_address(address)
        except ValueError:
            return "unknown"
        # One home usually has a whole block of IPv6 addresses
        return str(ipaddress.ip_network((parsed, 64), strict=False)) if parsed.version == 6 else address

    def answer(self, status, body, type="text/plain", headers={}):
        self.send_response(status)
        self.send_header("Content-Type", type)
        self.send_header("Content-Length", str(len(body)))
        # Browser games on other sites may use the maps too, within the same limits
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Expose-Headers", "Retry-After")
        self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
        for key, value in headers.items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        # The logs don't collect the addresses and places of visitors
        pass


class Server(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 64

    def __init__(self, settings):
        self.maps = Maps(settings)
        self.requests = RateLimit(settings["MAP_REQUESTS_PER_MINUTE"], 60)
        self.trust_proxy = bool(settings["MAP_TRUST_PROXY"])
        self.connections = threading.BoundedSemaphore(settings["MAP_MAX_CONNECTIONS"])
        super().__init__((settings["MAP_HOST"], settings["MAP_PORT"]), Handler)

    def process_request(self, request, client_address):
        if not self.connections.acquire(blocking=False):
            return self.shutdown_request(request)
        super().process_request(request, client_address)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.connections.release()

    def handle_error(self, request, client_address):
        if not isinstance(sys.exc_info()[1], OSError):
            super().handle_error(request, client_address)


def main():
    if len(sys.argv) > 1:
        print(__doc__)
        for key, (default, text) in SETTINGS.items():
            print("%-24s %s (%s)" % (key, text, default))
        return
    settings = read_settings({**read_env_file(Path(__file__).resolve().with_name(".env")), **os.environ})
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    with Server(settings) as server:
        log("serving maps on http://%s:%d with %d MB stored" % (settings["MAP_HOST"], settings["MAP_PORT"], server.maps.cache.total // 1000000))
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
