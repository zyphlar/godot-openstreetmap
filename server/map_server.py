#!/usr/bin/env python3
"""Serves OpenStreetMap data for the game in small tiles, which it cuts out of Geofabrik extracts and keeps on disk.

Also converts tiles for the game when MAP_GODOT names a Godot program. Needs Python 3.9 or newer and the program made from cut_map.cpp. See README.md for how to install it, and SETTINGS for what can be changed in the .env file or with environment variables.
"""

import collections
import contextlib
import gzip
import hashlib
import ipaddress
import json
import math
import os
import re
import shutil
import signal
import socketserver
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler
from pathlib import Path

import elevation
import extracts
import geofabrik
import wide_maps
from geofabrik import REGION_ZOOM, Refused

SETTINGS = {
    "MAP_HOST": ("127.0.0.1", "address to listen on"),
    "MAP_PORT": (8016, "port to listen on"),
    "MAP_CACHE": ("cache", "folder for the stored maps, which must not hold anything else"),
    "MAP_CACHE_MB": (3000, "the maps that nobody used for the longest time make room above this size"),
    "MAP_EXTRACTS": ("", "folder for the extracts from Geofabrik, which other servers can share, and without one it's a part of MAP_CACHE"),
    "MAP_EXTRACTS_MB": (3000, "the extracts that nobody used for the longest time make room above this size"),
    "MAP_MIN_FREE_MB": (2000, "nothing new gets stored when the disk has less space than this"),
    "MAP_MAX_AGE_HOURS": (168, "older maps stay in use until a new version is ready"),
    "MAP_REQUESTS_PER_MINUTE": (240, "requests for each visitor"),
    "MAP_NEW_REGIONS_PER_HOUR": (12, "regions to prepare for each visitor"),
    "MAP_VISITOR_REGIONS_PER_DAY": (30, "regions to prepare for each visitor on a day"),
    "MAP_NEW_REGIONS_PER_DAY": (100, "regions to prepare for all visitors together"),
    "MAP_NEW_BLOCKS_PER_HOUR": (300, "blocks of tiles to cut out of the regions for each visitor"),
    "MAP_NEW_WIDE_MAPS_PER_HOUR": (30, "wide maps to draw for each visitor"),
    "MAP_MAX_EXTRACT_MB": (1500, "larger extracts from Geofabrik don't get downloaded"),
    "MAP_MAX_NODES": (15000000, "largest region to prepare, and a dense metro area has about this many nodes"),
    "MAP_MAX_CONNECTIONS": (64, "connections at the same time"),
    "MAP_TRUST_PROXY": (0, "set to 1 behind a reverse proxy to read the visitor from the last X-Forwarded-For address"),
    "MAP_GODOT": ("", "Godot program that converts tiles for the game, and without one every device converts its own"),
    "MAP_ADDON": ("", "folder of the openstreetmap addon, when it's neither in addons beside this file nor in the repository"),
    "MAP_CONVERTERS": (0, "tiles to convert at the same time, where each one keeps a processor core busy, and 0 means up to 2"),
    "MAP_TILES_PER_HOUR": (1500, "tiles to convert for each visitor"),
    "MAP_TILES_PER_DAY": (15000, "tiles to convert for all visitors together"),
    "MAP_HILLS": (0, "set to 1 to convert tiles with hills, which has to match the project settings of the game"),
    "MAP_ELEVATION_URL": ("https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png", "source of the elevation pictures"),
    "MAP_NEW_PICTURES_PER_HOUR": (600, "elevation pictures to download for each visitor"),
    "MAP_CUTTER": ("cut-map", "the program made from cut_map.cpp"),
    "MAP_DRAWER": ("draw-map", "the program made from draw_map.cpp, and without it the game has no wide maps"),
    "MAP_INDEX_URL": (extracts.INDEX_URL, "list of the extracts"),
    "MAP_USER_AGENT": ("godot-openstreetmap-map-server", "name for Geofabrik, and adding a way to contact you is polite"),
}

# The game asks for tiles of one zoom level, and a block of them gets cut together because that takes as long as one
TILE_ZOOM = 16
# Blocks have this many tiles on each side
SPLIT = 8
# Raise this when cut_map.cpp changes what it writes, and the server cuts all blocks again
BLOCK_FORMAT = 6
REGION_TILES = 1 << (TILE_ZOOM - REGION_ZOOM)
# Regions get prepared before visitors reach them, at this many tiles from their border
TILES_AHEAD = 6
MAX_POSTPONED = 100

TILE_PATH = re.compile(r"/%d/(\d{1,5})/(\d{1,5})\.osm\.gz" % TILE_ZOOM)
AREA_PATH = re.compile(r"/area/(\d{1,12})\.osm\.gz")
# Tiles that Godot converted, and the first part names their format
FINISHED_PATH = re.compile(r"/tile/(\d{1,4}-\d)/%d/(\d{1,5})/(\d{1,5})\.twm\.gz" % TILE_ZOOM)
# Tells which tiles around a place are finished, and orders the others
FINISHED_LIST_PATH = re.compile(r"/tiles/(\d{1,4}-\d)/%d/(\d{1,5})/(\d{1,5})/([0-8])\.json" % TILE_ZOOM)
FINISHED_FILE = "tile.twm.gz"
# Devices that convert their own tiles ask for elevation pictures
PICTURE_PATH = re.compile(r"/elevation/%d/(\d{1,5})/(\d{1,5})\.png" % elevation.PICTURE_ZOOM)
# Shows the ground of the same place from above
GROUND_PATH = re.compile(r"/ground/%d/(\d{1,5})/(\d{1,5})\.png" % elevation.PICTURE_ZOOM)
TILES_PER_PICTURE = 1 << (TILE_ZOOM - elevation.PICTURE_ZOOM)
# Long bridges may need more pictures than those around their tile, up to this many
MAX_PICTURES = 40

# The game and the converter need this many tiles around every tile, and blocks that far away get cut together because that takes hardly longer than one
TILES_AROUND = 4
# The game shows a message about regions this close to its center
TILES_IN_VIEW = 2

# Visitors wait this long for a block that somebody else is ahead of
QUEUE_TIMEOUT = 40
CUTTER_TIMEOUT = 120
CONNECTION_TIMEOUT = 60
# Browsers ask for a tile again after this many seconds
BROWSER_AGE = 86400
MAX_VISITORS = 20000
# Tiles that wait for a converter, and the oldest orders make room for new ones
MAX_ORDERS = 600
CONVERTER_TIMEOUT = 180
# Converters stop after this many seconds without work, and restart after this many tiles to give back memory
CONVERTER_IDLE = 300
CONVERTER_TILES = 300
MAX_CONVERTER_FILES = 60
# Tiles that failed don't get another chance for this many seconds
BROKEN_TIME = 6 * 3600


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
    """Keeps one folder for every region, block, area and finished tile, and removes the least recently used ones."""

    def __init__(self, folder, max_bytes, min_free):
        self.folder = Path(folder)
        self.max_bytes = max_bytes
        self.min_free = min_free
        self.lock = threading.Lock()
        self.sizes = collections.OrderedDict()
        self.total = 0
        # Counts who needs a folder right now
        self.holds = collections.Counter()
        self.folder.mkdir(parents=True, exist_ok=True)
        entries = []
        for path in self.folder.iterdir():
            if path.name.startswith(("new-", "tile_")):
                shutil.rmtree(path, ignore_errors=True)
            elif path.is_dir() and path.name != "extracts":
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

    def touch(self, name):
        """Counts as using an entry without reading it."""
        path = self.folder / name
        with self.lock:
            if name not in self.sizes:
                return
            self.sizes.move_to_end(name)
        try:
            os.utime(path, (time.time(), path.stat().st_mtime))
        except OSError:
            pass

    def age(self, name, file):
        """Returns the seconds since the content was new, or None."""
        with self.lock:
            if name not in self.sizes:
                return None
        try:
            return time.time() - (self.folder / name / file).stat().st_mtime
        except OSError:
            return None

    def renew(self, name, file):
        """Makes the content count as new."""
        try:
            os.utime(self.folder / name / file)
        except OSError:
            pass

    def keep_only(self, prefix, wanted):
        """Removes everything that starts with one prefix but not with the other."""
        with self.lock:
            for name in [name for name in self.sizes if name.startswith(prefix) and not name.startswith(wanted)]:
                self._remove(name)

    def size(self, name):
        with self.lock:
            return self.sizes.get(name, 0)

    def names(self, prefix):
        """Returns the most recently used ones first."""
        with self.lock:
            return [name for name in reversed(self.sizes) if name.startswith(prefix)]

    @contextlib.contextmanager
    def hold(self, names):
        """Keeps folders from making room for others, and counts as using them."""
        for name in names:
            self.touch(name)
        with self.lock:
            self.holds.update(names)
        try:
            yield
        finally:
            with self.lock:
                self.holds.subtract(names)
                self.holds += collections.Counter()

    def _make_room(self, size):
        """Removes what's needed for an entry that's already on the disk, or returns False when it can't fit."""
        missing = max(self.total + size - self.max_bytes, self.min_free - shutil.disk_usage(self.folder).free)
        if missing > sum(bytes for name, bytes in self.sizes.items() if not self.holds[name]):
            return False
        for name in [name for name in self.sizes if not self.holds[name]]:
            if missing <= 0:
                break
            missing -= self.sizes[name]
            self._remove(name)
        return True

    def new_folder(self, name):
        """Returns an empty folder to fill, which adopt() turns into an entry."""
        folder = self.folder / ("new-%s-%d" % (name, threading.get_ident()))
        shutil.rmtree(folder, ignore_errors=True)
        folder.mkdir()
        return folder

    def adopt(self, name, folder):
        size = sum(file.stat().st_size for file in folder.iterdir())
        with self.lock:
            if not self._make_room(size - self.sizes.get(name, 0)):
                return False
            self._remove(name)
            folder.rename(self.folder / name)
            self.sizes[name] = size
            self.total += size
        return True

    def write(self, name, files):
        folder = self.new_folder(name)
        try:
            for file, data in files.items():
                (folder / file).write_bytes(data)
            return self.adopt(name, folder)
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def remove(self, names):
        with self.lock:
            for name in names:
                self._remove(name)

    def _remove(self, name):
        if name in self.sizes:
            self.total -= self.sizes.pop(name)
            shutil.rmtree(self.folder / name, ignore_errors=True)


EMPTY_MAP = gzip.compress(b'<osm version="0.6" generator="godot-openstreetmap map server"></osm>')


def make_plain_picture(size, color):
    """Returns a PNG file with a single color."""
    chunks = [(b"IHDR", struct.pack(">IIBBBBB", size, size, 1, 3, 0, 0, 0)), (b"PLTE", bytes(color)), (b"IDAT", zlib.compress(bytes((size // 8 + 1) * size), 9)), (b"IEND", b"")]
    return elevation.PNG + b"".join(struct.pack(">I", len(content)) + type + content + struct.pack(">I", zlib.crc32(type + content)) for type, content in chunks)


# The size and the color of water in cut_map.cpp
EMPTY_GROUND = make_plain_picture(512, (60, 122, 159))


class Maps:
    """Cuts blocks of tiles out of prepared regions, one at a time."""

    def __init__(self, settings):
        self.settings = settings
        megabyte = 1000000
        self.cache = Cache(settings["MAP_CACHE"], settings["MAP_CACHE_MB"] * megabyte, settings["MAP_MIN_FREE_MB"] * megabyte)
        self.cache.keep_only("block", "block%d_" % BLOCK_FORMAT)
        self.new_blocks = RateLimit(settings["MAP_NEW_BLOCKS_PER_HOUR"], 3600)
        self.new_regions = RateLimit(settings["MAP_NEW_REGIONS_PER_HOUR"], 3600)
        self.visitor_regions = RateLimit(settings["MAP_VISITOR_REGIONS_PER_DAY"], 86400)
        self.all_regions = RateLimit(settings["MAP_NEW_REGIONS_PER_DAY"], 86400)
        self.cutter = threading.Lock()
        self.new_pictures = RateLimit(settings["MAP_NEW_PICTURES_PER_HOUR"], 3600)
        self.pictures = elevation.Pictures(self.cache, settings["MAP_ELEVATION_URL"], settings["MAP_USER_AGENT"], self.take_picture, log)
        # Called with a region that visitors may already wait for
        self.when_ready = lambda region: None
        self.regions = geofabrik.Regions(settings, self.cache, self.take_region, log, self.welcome)
        self.new_wide_maps = RateLimit(settings["MAP_NEW_WIDE_MAPS_PER_HOUR"], 3600)
        self.wide_maps = wide_maps.WideMaps(settings, self.cache, self.regions, self.take_wide_map, log)
        if not shutil.which(settings["MAP_CUTTER"]):
            log("the program %s is missing, see README.md" % settings["MAP_CUTTER"])

    def take_region(self, visitor):
        wait = self.new_regions.take(visitor) or self.visitor_regions.take(visitor) if visitor else 0
        if wait > 0:
            raise Refused(429, wait, "too many new regions for one visitor")
        wait = self.all_regions.take("all")
        if wait > 0:
            raise Refused(503, wait, "no more regions today")

    def welcome(self, region, is_renewed):
        """Removes what came from the last version of a region, and lets others use the new one."""
        self.wide_maps.welcome(region)
        blocks = REGION_TILES // SPLIT
        names = [self.block_name(region[0] * blocks + i, region[1] * blocks + j) for i in range(blocks) for j in range(blocks)]
        # The thread that prepares regions can't wait for a method that asks for others
        threading.Timer(0, self.when_ready, [region]).start()
        if not is_renewed:
            # Neighboring regions share areas with it
            return
        with self.cutter:
            self.cache.remove(names + ["area_%d" % id for id in self.list_areas(self.regions.name(region))])

    def look_ahead(self, x, y, visitor):
        """Prepares the regions around a tile, and returns what the game shows about those in view, or None when they're ready."""
        result = None
        center, in_view, corners = ({((x + i) // REGION_TILES, (y + j) // REGION_TILES) for i in (-distance, 0, distance) for j in (-distance, 0, distance)} for distance in (0, TILES_IN_VIEW, TILES_AHEAD))
        for region in sorted(corners, key=lambda place: (place not in center, place not in in_view)):
            if 0 <= min(region) and max(region) < 1 << REGION_ZOOM:
                try:
                    self.regions.get(region, visitor)
                except Refused as refusal:
                    if region in in_view:
                        result = result or refusal.details
        return result

    def is_ready(self, x, y):
        return self.cache.size(self.block_name(x // SPLIT, y // SPLIT)) > 0 or self.cache.size(self.regions.name((x // REGION_TILES, y // REGION_TILES))) > 0

    def get_tile(self, x, y, visitor):
        region, file = (x // REGION_TILES, y // REGION_TILES), "%d_%d.osm.gz" % (x, y)
        name = self.block_name(x // SPLIT, y // SPLIT)
        found = self.cache.read(name, file)
        if found:
            if found[1] > self.regions.max_age:
                try:
                    self.regions.get(region, visitor)
                except Refused:
                    # An old map is better than none
                    pass
            return found[0]
        source = self.regions.get(region, visitor)
        with self.wait_for_cutter():
            # Somebody else may have waited for the same block
            found = self.cache.read(name, file)
            if found:
                return found[0]
            self.take_block(visitor)
            return self.cut(source, self.find_missing_blocks(x, y), file)

    def get_ground(self, x, y, visitor):
        """Returns a picture of the ground from above, or None while its region isn't prepared."""
        x, y, file = x * TILES_PER_PICTURE, y * TILES_PER_PICTURE, "ground_%d_%d.png" % (x, y)
        found = self.cache.read(self.block_name(x // SPLIT, y // SPLIT), file)
        if found:
            return found[0]
        if not self.is_ready(x, y):
            return None
        self.get_tile(x, y, visitor)
        found = self.cache.read(self.block_name(x // SPLIT, y // SPLIT), file)
        return found[0] if found else None

    @staticmethod
    def block_name(x, y):
        return "block%d_%d_%d" % (BLOCK_FORMAT, x, y)

    def find_missing_blocks(self, x, y):
        """Returns the smallest rectangle of blocks that holds everything missing around a tile, within its region."""
        first, last = [[min(max(i + distance, i // REGION_TILES * REGION_TILES), (i // REGION_TILES + 1) * REGION_TILES - 1) // SPLIT for i in (x, y)] for distance in (-TILES_AROUND, TILES_AROUND)]
        missing = [(i, j) for i in range(first[0], last[0] + 1) for j in range(first[1], last[1] + 1) if not self.cache.size(self.block_name(i, j))]
        left, top = (min(block[axis] for block in missing) for axis in (0, 1))
        return left, top, max(i for i, _ in missing) + 1 - left, max(j for _, j in missing) + 1 - top

    def get_area(self, id, visitor):
        """Returns None for areas outside of the prepared regions."""
        found = self.cache.read("area_" + id, "area.osm.gz")
        if found:
            return found[0]
        with self.wait_for_cutter():
            source = next((name for name in self.cache.names("region_") if int(id) in self.list_areas(name)), None)
            if not source:
                preparing = self.regions.running
                if preparing:
                    # Devices with a stored map ask for its areas before its region is back
                    raise self.regions.tell(preparing)
                return None
            self.take_block(visitor)
            return self.cut(source, id, "area_%s.osm.gz" % id)

    @contextlib.contextmanager
    def wait_for_cutter(self):
        if not self.cutter.acquire(timeout=QUEUE_TIMEOUT):
            raise Refused(503, 10, "too many blocks are waiting")
        try:
            yield
        finally:
            self.cutter.release()

    def take_block(self, visitor):
        wait = self.new_blocks.take(visitor)
        if wait > 0:
            raise Refused(429, wait, "too many new blocks for one visitor")

    def take_wide_map(self, visitor):
        wait = self.new_wide_maps.take(visitor)
        if wait > 0:
            raise Refused(429, wait, "too many new wide maps for one visitor")

    def take_picture(self, visitor):
        wait = self.new_pictures.take(visitor)
        if wait > 0:
            raise Refused(429, wait, "too many new elevation pictures for one visitor")

    def list_areas(self, region):
        """Returns the ids of the areas that a region has completely."""
        return {int(line) for path in (self.cache.folder / region).glob("*.areas") for line in path.read_text().split()}

    def cut(self, region, target, wanted):
        """Stores a rectangle of blocks and their areas, or the area with an id, and returns the wanted file."""
        folder = self.cache.new_folder("cut")
        start = time.monotonic()
        try:
            with self.cache.hold([region]):
                source = self.cache.folder / region
                try:
                    age = (source / "parts.json").stat().st_mtime
                    parts = [source / part for part in json.loads((source / "parts.json").read_text())]
                except OSError:
                    raise Refused(503, 1, "a region made room for another one")
                blocks = [] if isinstance(target, str) else [(target[0] + i, target[1] + j) for i in range(target[2]) for j in range(target[3])]
                if parts:
                    command = ["tiles", *(SPLIT * number for number in target)] if blocks else ["area", target]
                    result = subprocess.run(list(map(str, [self.settings["MAP_CUTTER"], *command, folder, *parts])), env={**os.environ, **geofabrik.SMALL_QUEUES}, stderr=subprocess.PIPE, text=True, timeout=CUTTER_TIMEOUT)
                    if result.returncode:
                        log("the cutter stopped with %d, %s" % (result.returncode, result.stderr[-300:]))
                        raise Refused(503, 60, "the cutter failed")
                else:
                    # The open sea has no extracts
                    for x, y in blocks:
                        for i in range(SPLIT * SPLIT):
                            (folder / ("%d_%d.osm.gz" % (x * SPLIT + i % SPLIT, y * SPLIT + i // SPLIT))).write_bytes(EMPTY_MAP)
                        pictures = SPLIT // TILES_PER_PICTURE
                        for i in range(pictures * pictures):
                            (folder / ("ground_%d_%d.png" % (x * pictures + i % pictures, y * pictures + i // pictures))).write_bytes(EMPTY_GROUND)
            data = (folder / wanted).read_bytes() if (folder / wanted).exists() else None
            folders = {block: self.cache.new_folder(self.block_name(*block)) for block in blocks}
            for path in list(folder.iterdir()):
                os.utime(path, (age, age))
                if path.name.startswith("area_"):
                    area = path.name.split(".")[0]
                    moved = self.cache.new_folder(area)
                    path.rename(moved / "area.osm.gz")
                    if not self.cache.adopt(area, moved):
                        shutil.rmtree(moved)
                elif path.name.startswith("ground_"):
                    x, y = (int(number) * TILES_PER_PICTURE // SPLIT for number in path.stem.split("_")[1:])
                    path.rename(folders[x, y] / path.name)
                else:
                    x, y = map(int, path.name.split(".")[0].split("_"))
                    path.rename(folders[x // SPLIT, y // SPLIT] / path.name)
            # The block that somebody waits for comes last, because it may need the space of the others
            for block in sorted(blocks, key=lambda block: (folders[block] / wanted).exists()):
                if not self.cache.adopt(self.block_name(*block), folders[block]):
                    shutil.rmtree(folders[block])
                    log("no space to store a block")
            log("cut %s in %.1f s" % ("%d blocks" % len(blocks) if blocks else "an area", time.monotonic() - start))
            return data
        except subprocess.TimeoutExpired:
            raise Refused(503, 60, "the cutter takes too long")
        finally:
            shutil.rmtree(folder, ignore_errors=True)


class Converter:
    """Runs Godot with the scripts of the game, and restarts it whenever that's needed."""

    def __init__(self, godot, addon, has_hills=False):
        self.godot = godot
        self.addon = addon
        self.has_hills = has_hills
        self.process = None
        self.folder = None
        self.files = collections.OrderedDict()
        # The latest content of all files, also of those that made room for others
        self.digests = {}
        self.pictures = collections.OrderedDict()
        self.count = 0

    def start(self):
        """Returns the format of the tiles that this version of the game makes."""
        if self.process:
            return self.format
        self.folder = tempfile.TemporaryDirectory(prefix="converter-")
        folder = Path(self.folder.name)
        project = folder / "project"
        shutil.copytree(Path(__file__).resolve().with_name("converter"), project)
        (project / "addons").mkdir()
        (project / "addons" / "openstreetmap").symlink_to(self.addon, target_is_directory=True)
        if self.has_hills:
            (project / "override.cfg").write_text("[openstreetmap]\n\nterrain=true\n")
        environment = {"PATH": os.environ.get("PATH", os.defpath), "HOME": str(folder), "XDG_DATA_HOME": str(folder / "data"), "XDG_CONFIG_HOME": str(folder / "config"), "XDG_CACHE_HOME": str(folder / "cache")}
        # Visitors who download maps come first, and regions that get prepared come last
        command = ([shutil.which("nice"), "-n", "5"] if shutil.which("nice") else []) + [self.godot, "--headless", "--audio-driver", "Dummy"]
        self.process = subprocess.Popen(command, cwd=project, env=environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.count = 0
        greeting = self.read_answer()
        if "format" not in greeting:
            self.stop()
            raise OSError("Godot doesn't start, or the addon doesn't fit to this server")
        self.format, self.maps, self.picture_folder = greeting["format"], Path(greeting["maps"]), Path(greeting.get("pictures", ""))
        return self.format

    def stop(self):
        process, self.process = self.process, None
        self.files.clear()
        self.digests.clear()
        self.pictures.clear()
        if process:
            process.kill()
            process.wait()
            process.stdin.close()
            process.stdout.close()
        if self.folder:
            self.folder.cleanup()
            self.folder = None

    def read_answer(self):
        """Returns an empty answer when Godot ends or takes too long."""
        timer = threading.Timer(CONVERTER_TIMEOUT, self.process.kill)
        timer.daemon = True
        timer.start()
        try:
            for line in self.process.stdout:
                if line.startswith(b"@"):
                    return json.loads(line[1:])
        except ValueError:
            pass
        finally:
            timer.cancel()
        return {}

    def convert(self, x, y, files, pictures={}):
        """Returns the finished tile or None, and the areas and elevation pictures that Godot needs besides the given ones."""
        self.start()
        new_files, is_changed = [], False
        for name, data in files.items():
            digest = hashlib.sha256(data).digest()
            if self.files.get(name) != digest:
                (self.maps / name).write_bytes(data)
                new_files.append("user://tiles3d/osm/" + name)
            self.files[name] = digest
            is_changed = is_changed or self.digests.get(name, digest) != digest
            self.digests[name] = digest
            self.files.move_to_end(name)
        while len(self.files) > max(MAX_CONVERTER_FILES, len(files)):
            name, _ = self.files.popitem(last=False)
            (self.maps / name).unlink(missing_ok=True)
            new_files.append("user://tiles3d/osm/" + name)
        has_new_pictures = False
        for place, data in pictures.items():
            if place not in self.pictures and data:
                (self.picture_folder / ("%d_%d_%d.png" % (elevation.PICTURE_ZOOM, *place))).write_bytes(data)
                has_new_pictures = True
                self.pictures[place] = True
            if data:
                self.pictures.move_to_end(place)
        while len(self.pictures) > max(MAX_CONVERTER_FILES, len(pictures)):
            place, _ = self.pictures.popitem(last=False)
            (self.picture_folder / ("%d_%d_%d.png" % (elevation.PICTURE_ZOOM, *place))).unlink(missing_ok=True)
        output = Path(self.folder.name) / "tile.twm"
        output.unlink(missing_ok=True)
        try:
            self.process.stdin.write(json.dumps({"x": x, "y": y, "new_files": new_files, "is_changed": is_changed, "has_new_pictures": has_new_pictures, "output": str(output)}).encode() + b"\n")
            self.process.stdin.flush()
            answer = self.read_answer()
        except OSError:
            answer = {}
        if not answer:
            self.stop()
        tile = output.read_bytes() if answer.get("is_done") else None
        self.count += 1
        if self.count >= CONVERTER_TILES:
            self.stop()
        return tile, [str(int(id)) for id in answer.get("areas", [])], [(int(place[0]), int(place[1])) for place in answer.get("pictures", [])]


class FinishedTiles:
    """Converts tiles in the background and keeps them in the cache of the maps."""

    def __init__(self, settings, maps):
        self.maps = maps
        self.cache = maps.cache
        self.has_hills = bool(settings["MAP_HILLS"])
        self.max_age = settings["MAP_MAX_AGE_HOURS"] * 3600
        self.visitor_tiles = RateLimit(settings["MAP_TILES_PER_HOUR"], 3600)
        self.all_tiles = RateLimit(settings["MAP_TILES_PER_DAY"], 86400)
        self.condition = threading.Condition()
        self.orders = {}
        # The latest question about places whose region isn't ready
        self.postponed = collections.OrderedDict()
        self.running = set()
        self.broken = collections.OrderedDict()
        self.number = 0
        self.is_open = True
        self.format = ""
        self.converters = []
        maps.when_ready = self.continue_list
        if settings["MAP_GODOT"]:
            try:
                self.start(settings)
            except OSError as error:
                # Devices convert their own tiles until somebody repairs it
                log("no tiles get converted, %s" % error)

    def start(self, settings):
        here = Path(__file__).resolve().parent
        addons = [Path(settings["MAP_ADDON"]).resolve()] if settings["MAP_ADDON"] else [here / "addons/openstreetmap", here.parent / "addons/openstreetmap"]
        addon = next((path for path in addons if (path / "global/osm.gd").is_file()), None)
        if not addon:
            raise OSError("the addon folder of the game is missing")
        converters = [Converter(settings["MAP_GODOT"], addon, self.has_hills) for _ in range(settings["MAP_CONVERTERS"] or min(2, os.cpu_count() or 1))]
        self.format = converters[0].start()
        self.converters = converters
        self.cache.keep_only("done_", "done_%s_" % self.format)
        for converter in converters:
            threading.Thread(target=self.work, args=(converter,), daemon=True).start()

    def name(self, x, y):
        return "done_%s_%d_%d" % (self.format, x, y)

    def read(self, x, y):
        found = self.cache.read(self.name(x, y), FINISHED_FILE)
        return found[0] if found else None

    def list(self, center_x, center_y, rings, visitor):
        """Returns a 1 for every finished tile, a 2 for those that get finished soon and a 0 for the others, row by row, and orders what's missing or old."""
        ages, places = {}, [(x, y) for y in range(center_y - rings, center_y + rings + 1) for x in range(center_x - rings, center_x + rings + 1)]
        postponed = set()
        with self.condition:
            self.number += 1
            # The limits may not be enough for all of them
            for x, y in sorted(places, key=lambda place: max(abs(place[0] - center_x), abs(place[1] - center_y))):
                age = ages[x, y] = self.cache.age(self.name(x, y), FINISHED_FILE)
                if (age is None or age > self.max_age) and 0 < x < (1 << TILE_ZOOM) - 1 and 0 < y < (1 << TILE_ZOOM) - 1:
                    if self.maps.is_ready(x, y):
                        self.order((x, y), max(abs(x - center_x), abs(y - center_y)), visitor)
                    elif self.converters and self.maps.regions.is_expected((x // REGION_TILES, y // REGION_TILES)):
                        postponed.add((x, y))
                        self.postponed[x // REGION_TILES, y // REGION_TILES] = (center_x, center_y, rings, visitor)
            while len(self.postponed) > MAX_POSTPONED:
                self.postponed.popitem(last=False)
            while len(self.orders) > MAX_ORDERS:
                del self.orders[max(self.orders, key=lambda place: self.orders[place][0])]
            self.condition.notify_all()
            return "".join("1" if ages[place] is not None else "2" if place in postponed or place in self.orders or place in self.running else "0" for place in places)

    def continue_list(self, region):
        """Converts the tiles that somebody asked for before their region was ready."""
        question = self.postponed.pop(region, None)
        if question:
            self.list(*question)

    def order(self, place, distance, visitor):
        if not self.converters or place in self.running or time.monotonic() < self.broken.get(place, 0):
            return
        if place not in self.orders and (self.visitor_tiles.take(visitor) or self.all_tiles.take("all")):
            return
        # The latest question comes first, and in it the tiles closest to the center
        self.orders[place] = ((-self.number, distance), visitor)

    def work(self, converter):
        last = (0, 0)
        while self.is_open:
            with self.condition:
                if not self.orders and not self.condition.wait_for(lambda: self.orders or not self.is_open, CONVERTER_IDLE):
                    converter.stop()
                    continue
                if not self.is_open:
                    break
                # Tiles beside the last one are faster, because the converter remembers what they share
                place = last = min(self.orders, key=lambda place: (self.orders[place][0], abs(place[0] - last[0]) + abs(place[1] - last[1])))
                _, visitor = self.orders.pop(place)
                self.running.add(place)
            try:
                self.finish(converter, *place, visitor)
            except Refused as refusal:
                # Tiles at the border of a region wait for the next one, and the game asks again
                if not refusal.details:
                    log("can't convert a tile yet, %s" % refusal)
            except Exception as error:
                # One strange map must not end the thread
                log("the converter failed, %s" % type(error).__name__)
                converter.stop()
                self.remember_broken(place)
            finally:
                with self.condition:
                    self.running.discard(place)
        converter.stop()

    def finish(self, converter, x, y, visitor):
        """Tiles need the maps of their neighbors, because bridges reach across the border."""
        files = {"tile_%d_%d_%d.osm" % (TILE_ZOOM, i, j): self.maps.get_tile(i, j, visitor) for j in range(y - 1, y + 2) for i in range(x - 1, x + 2)}
        name = self.name(x, y)
        found = self.cache.read(name, "source.json")
        source = json.loads(found[0]) if found else {"areas": []}
        for id in source["areas"]:
            files["area_%s.osm" % id] = self.maps.get_area(id, visitor) or EMPTY_MAP
        if found and source["digest"] == self.digest(files):
            return self.cache.renew(name, FINISHED_FILE)
        pictures = {}
        if self.has_hills:
            for i, j in {((x + i) // TILES_PER_PICTURE, (y + j) // TILES_PER_PICTURE) for i in (-TILES_AROUND, 0, TILES_AROUND) for j in (-TILES_AROUND, 0, TILES_AROUND)}:
                pictures[i, j] = self.maps.pictures.get(i, j, visitor)
        # The converter finds out in up to two steps what else it needs
        for _ in range(3):
            start = time.monotonic()
            tile, areas, places = converter.convert(x, y, files, pictures)
            missing = [id for id in areas if "area_%s.osm" % id not in files] if tile is None else []
            new_places = [place for place in places if place not in pictures and 0 <= min(place) and max(place) < 1 << elevation.PICTURE_ZOOM][:MAX_PICTURES - len(pictures)]
            if not missing and not new_places:
                break
            for id in missing:
                files["area_%s.osm" % id] = self.maps.get_area(id, visitor) or EMPTY_MAP
            for place in new_places:
                pictures[place] = self.maps.pictures.get(*place, visitor)
        if tile is None:
            log("a tile can't be converted")
            return self.remember_broken((x, y))
        used = {file: data for file, data in files.items() if not file.startswith("area_") or file[5:-4] in areas}
        if not self.cache.write(name, {FINISHED_FILE: gzip.compress(tile, 6), "source.json": json.dumps({"areas": areas, "digest": self.digest(used)}).encode()}):
            log("no space to store a tile")
        log("converted a tile in %.1f s, %d more" % (time.monotonic() - start, len(self.orders)))

    @staticmethod
    def digest(files):
        result = hashlib.sha256()
        for name in sorted(files):
            # Compressed files also contain the time of their creation
            result.update(name.encode() + hashlib.sha256(gzip.decompress(files[name])).digest())
        return result.hexdigest()

    def remember_broken(self, place):
        with self.condition:
            self.broken[place] = time.monotonic() + BROKEN_TIME
            while len(self.broken) > MAX_ORDERS:
                self.broken.popitem(last=False)

    def close(self):
        with self.condition:
            self.is_open = False
            self.condition.notify_all()
        for converter in self.converters:
            process = converter.process
            if process:
                process.kill()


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
            tiles = sum(name.startswith("done_") for name in list(cache.sizes))
            regions = self.server.maps.regions
            status = {"regions": len(cache.names("region_")), "tiles": tiles, "waiting": len(self.server.finished.orders), "waiting_regions": len(regions.waiting) + (regions.running is not None), "megabytes": cache.total // 1000000, "megabytes_of_extracts": regions.extracts.total() // 1000000}
            return self.answer(200, json.dumps(status).encode(), "application/json")
        tile, area = TILE_PATH.fullmatch(path), AREA_PATH.fullmatch(path)
        picture, ground = PICTURE_PATH.fullmatch(path), GROUND_PATH.fullmatch(path)
        wide = wide_maps.PATH.fullmatch(path)
        finished, finished_list = FINISHED_PATH.fullmatch(path), FINISHED_LIST_PATH.fullmatch(path)
        try:
            wait = self.server.requests.take(self.visitor())
            if wait > 0:
                raise Refused(429, wait, "too many requests")
            if tile and max(map(int, tile.groups())) < 1 << TILE_ZOOM:
                data = self.server.maps.get_tile(*map(int, tile.groups()), self.visitor())
            elif area:
                data = self.server.maps.get_area(area[1], self.visitor())
            elif picture and self.server.finished.has_hills and max(map(int, picture.groups())) < 1 << elevation.PICTURE_ZOOM:
                data = self.server.maps.pictures.get(*map(int, picture.groups()), self.visitor())
            elif ground and max(map(int, ground.groups())) < 1 << elevation.PICTURE_ZOOM:
                data = self.server.maps.get_ground(*map(int, ground.groups()), self.visitor())
            elif wide:
                data = self.server.maps.wide_maps.get(*map(int, wide.groups()[:3]), wide[4], self.visitor())
            elif finished_list and finished_list[1] == self.server.finished.format:
                x, y, rings = map(int, finished_list.groups()[1:])
                preparing = self.server.maps.look_ahead(x, y, self.visitor())
                answer = {"tiles": self.server.finished.list(x, y, rings, self.visitor()), **({"preparing": preparing} if preparing else {})}
                return self.answer(200, json.dumps(answer).encode(), "application/json", {"Cache-Control": "no-store"})
            else:
                data = self.server.finished.read(int(finished[2]), int(finished[3])) if finished and finished[1] == self.server.finished.format else None
            if data is None:
                return self.answer(404, b"Not found\n", headers={"Cache-Control": "no-store"})
        except Refused as refusal:
            headers = {"Retry-After": str(refusal.wait), "Cache-Control": "no-store"}
            if refusal.details:
                return self.answer(refusal.status, json.dumps(refusal.details).encode(), "application/json", headers)
            log("refused a request, %s" % refusal)
            return self.answer(refusal.status, b"Try again later\n", headers=headers)
        self.answer(200, data, "image/png" if picture or ground or (wide and wide[4] == "png") else "application/json" if wide else "application/gzip", {"Cache-Control": "public, max-age=%d" % BROWSER_AGE})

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
        self.finished = FinishedTiles(settings, self.maps)
        self.requests = RateLimit(settings["MAP_REQUESTS_PER_MINUTE"], 60)
        self.trust_proxy = bool(settings["MAP_TRUST_PROXY"])
        self.connections = threading.BoundedSemaphore(settings["MAP_MAX_CONNECTIONS"])
        super().__init__((settings["MAP_HOST"], settings["MAP_PORT"]), Handler)

    def server_close(self):
        super().server_close()
        self.finished.close()
        self.maps.regions.close()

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
