"""Keeps the wide maps, which show about a hundred kilometers around stored regions, and draws them while no region waits."""

import contextlib
import fcntl
import json
import os
import re
import shutil
import subprocess
import threading
import time

import geofabrik
from extracts import Unavailable
from geofabrik import REGION_ZOOM, Refused

# Keep these the same in draw_map.cpp and wide_map.gd
AREA_ZOOM = 8
LEVELS = 8, 10, 12
PATH = re.compile(r"/map/(\d{1,2})/(\d{1,4})/(\d{1,4})\.(png|json)")
# Raise this when draw_map.cpp changes what it draws
FORMAT = 1
# An area without anything new gets no other look for this many seconds, and every new region ends that
PAUSE = 6 * 3600
FAILURE_PAUSE = 600
MAX_WAITING = 20
TIMEOUT = 600


class Interrupted(Exception):
    """Tells that a region needs the processor and the memory now."""


class WideMaps:
    def __init__(self, settings, cache, regions, take, log):
        self.settings = settings
        self.cache = cache
        self.regions = regions
        # Called with a visitor before a map gets drawn, and raises Refused above the limit
        self.take = take
        self.log = log
        self.lock = threading.Lock()
        self.waiting = set()
        # The time of the next look, by area
        self.pauses = {}
        self.is_on = shutil.which(settings["MAP_DRAWER"]) is not None
        cache.keep_only("wide", "wide%d_" % FORMAT)

    @staticmethod
    def name(area):
        return "wide%d_%d_%d" % (FORMAT, *area)

    def get(self, zoom, x, y, kind, visitor):
        """Returns a picture or the places of an area, and None for areas that nobody can draw. Raises Refused while a new one gets drawn."""
        if not self.is_on or zoom not in LEVELS or max(x, y) >= 1 << zoom or (kind == "json" and zoom != AREA_ZOOM):
            return None
        area = x >> (zoom - AREA_ZOOM), y >> (zoom - AREA_ZOOM)
        found = self.cache.read(self.name(area), "%d_%d_%d.png" % (zoom, x, y) if kind == "png" else "places.json")
        data = found[0] if found else None
        try:
            is_waiting = self.order(area, visitor)
        except Refused:
            if data is None:
                raise
            is_waiting = False
        if data is None and is_waiting:
            raise Refused(503, 5, "a wide map isn't ready yet", {"drawing": True})
        return data

    def order(self, area, visitor):
        """Returns whether somebody looks after this area soon."""
        with self.lock:
            if area in self.waiting:
                return True
            if time.monotonic() < self.pauses.get(area, 0):
                return False
            if len(self.waiting) >= MAX_WAITING:
                raise Refused(503, 30, "too many wide maps are waiting")
            if visitor:
                self.take(visitor)
            self.waiting.add(area)
        self.regions.add_spare_work(lambda: self.renew(area, visitor))
        return True

    def welcome(self, region):
        """Draws the area of a new region before anyone asks, and has another look at those around it, because its extracts may show more of them."""
        if not self.is_on:
            return
        shift = REGION_ZOOM - AREA_ZOOM
        with self.lock:
            for area in list(self.pauses):
                if all(abs(area[i] - (region[i] >> shift)) <= 1 for i in (0, 1)):
                    del self.pauses[area]
        try:
            self.order((region[0] >> shift, region[1] >> shift), None)
        except Refused:
            # Somebody asks for it later
            pass

    def renew(self, area, visitor):
        pause = FAILURE_PAUSE
        try:
            self.draw(area, visitor)
            pause = PAUSE
        except Interrupted:
            self.regions.add_spare_work(lambda: self.renew(area, visitor))
            return
        except (Refused, Unavailable) as refusal:
            self.log("can't draw a wide map, %s" % refusal)
        except Exception as error:
            self.log("failed to draw a wide map, %s, %s" % (type(error).__name__, error))
        with self.lock:
            self.waiting.discard(area)
            now = time.monotonic()
            self.pauses = {other: end for other, end in self.pauses.items() if end > now}
            self.pauses[area] = now + pause

    def find_extracts(self, area):
        """Returns the stored extracts of an area, and those that its stored regions came from."""
        index = self.regions.load_index()
        count = 1 << (REGION_ZOOM - AREA_ZOOM)
        regions = [(area[0] * count + i, area[1] * count + j) for i in range(count) for j in range(count)]
        found = {extract.id: extract for region in regions if self.cache.size(self.regions.name(region)) for extract in index.find(self.regions.box(region, 0))}
        for extract in index.find(geofabrik.tile_box(AREA_ZOOM, area, 0)):
            if self.regions.extracts.created(extract.id) is not None:
                found.setdefault(extract.id, extract)
        return [found[id] for id in sorted(found)]

    def draw(self, area, visitor):
        extracts = self.find_extracts(area)
        ids = [extract.id for extract in extracts]
        name = self.name(area)
        found = self.cache.read(name, "extracts.json")
        known, age = (json.loads(found[0]), found[1]) if found else ([], 0)
        times = [self.regions.extracts.created(id) for id in ids]
        # The list has the time of the drawing, and regions renew the extracts
        is_current = time.time() - age > max(filter(None, times), default=0)
        if not extracts or (set(ids) <= set(known) and is_current):
            return
        if None in times:
            # Another download counts like a new region
            self.regions.take(visitor)
        start = time.monotonic()
        folder = self.cache.new_folder(name)
        try:
            self.run(area, folder, extracts, [], [time.time()])
            (folder / "extracts.json").write_text(json.dumps(ids))
            if not self.cache.adopt(name, folder):
                raise Refused(503, FAILURE_PAUSE, "the map server has no space left for wide maps")
            self.log("drew a wide map in %.0f s" % (time.monotonic() - start))
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    @contextlib.contextmanager
    def hold(self, extract):
        """Gives the path and the time of an extract like ExtractStore.use, but leaves the renewal of old ones to the regions."""
        store = self.regions.extracts
        if store.created(extract.id) is not None:
            name = extract.id.replace("/", "-")
            with store.lock(name + ".used", fcntl.LOCK_SH):
                created = store.created(extract.id)
                if created is not None:
                    yield store.folder / (name + ".osm.pbf"), created
                    return
        with store.use(extract.id, extract.name, extract.url) as found:
            yield found

    def run(self, area, folder, extracts, paths, times):
        """Holds all extracts at once, because no picture is complete without all of them."""
        if extracts:
            extract = extracts[0]
            with self.hold(extract) as (path, created):
                return self.run(area, folder, extracts[1:], [*paths, path], [*times, created])
        command = ["nice", "-n", "19", self.settings["MAP_DRAWER"], *area, folder, *paths]
        end = time.monotonic() + TIMEOUT
        with subprocess.Popen(list(map(str, command)), env={**os.environ, **geofabrik.SMALL_QUEUES}, stderr=subprocess.PIPE, text=True) as process:
            while True:
                try:
                    problem = process.communicate(timeout=0.2)[1]
                    break
                except subprocess.TimeoutExpired:
                    if self.regions.waiting or not self.regions.is_open or time.monotonic() > end:
                        process.kill()
                        if time.monotonic() > end:
                            raise Refused(503, FAILURE_PAUSE, "drawing took too long")
                        raise Interrupted()
        if process.returncode == geofabrik.TOO_MUCH:
            raise Refused(503, FAILURE_PAUSE, "the area is too dense")
        if process.returncode:
            raise Refused(503, FAILURE_PAUSE, "the program stopped with %d, %s" % (process.returncode, problem[-300:]))
        for path in folder.iterdir():
            os.utime(path, (min(times), min(times)))
