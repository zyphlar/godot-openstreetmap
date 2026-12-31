"""Prepares regions of the map from Geofabrik extracts, one at a time, and tells how long that takes."""

import collections
import json
import math
import os
import shutil
import subprocess
import threading
import time

from extracts import ExtractStore, Unavailable

# Regions are tiles of this zoom level, which are 28 km wide in Oregon
REGION_ZOOM = 10
# Ways that cross a region without a point inside need some space around it
MARGIN = 0.1
MAX_WAITING = 20
# The cutter stops with this code when a region is too dense
TOO_MUCH = 3
# Those get cut in quarters, and quarters that are still too dense once more
MAX_SPLITS = 2
# Old regions that can't be renewed don't get another try for this many seconds
RENEWAL_PAUSE = 6 * 3600
FAILURE_PAUSE = 60
# These make the cutter use less memory
SMALL_QUEUES = {"OSMIUM_MAX_INPUT_QUEUE_SIZE": "2", "OSMIUM_MAX_OSMDATA_QUEUE_SIZE": "2", "OSMIUM_MAX_WORK_QUEUE_SIZE": "2", "OSMIUM_POOL_THREADS": "1"}
# First guesses for the remaining time, in bytes and bytes per second, until the server has measured its own
USUAL_SIZE = 300e6
DOWNLOAD_SPEED = 8e6
CUT_SPEED = 15e6


# The points across a box that the picked extracts have to contain
SAMPLES = 32
# An extract that others fill by this share only repeats them
COMPOUND_SHARE = 0.5


class Extract:
    def __init__(self, feature):
        properties = feature["properties"]
        geometry = feature["geometry"]
        self.id = properties["id"]
        self.name = properties["name"]
        self.url = properties["urls"].get("pbf")
        self.shape = Shape(geometry)


class Shape:
    """A polygon or several, from GeoJSON."""

    def __init__(self, geometry):
        polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
        self.rings = [[(point[1], point[0]) for point in ring] for polygon in polygons for ring in polygon]
        points = [point for ring in self.rings for point in ring]
        self.box = min(p[0] for p in points), min(p[1] for p in points), max(p[0] for p in points), max(p[1] for p in points)

    def contains(self, lat, lon):
        if not (self.box[0] <= lat <= self.box[2] and self.box[1] <= lon <= self.box[3]):
            return False
        is_inside = False
        for ring in self.rings:
            for (lat1, lon1), (lat2, lon2) in zip(ring, ring[1:]):
                if (lat1 > lat) != (lat2 > lat) and lon < (lon2 - lon1) * (lat - lat1) / (lat2 - lat1) + lon1:
                    is_inside = not is_inside
        return is_inside

    def area(self):
        return sum(abs(sum(a[1] * b[0] - b[1] * a[0] for a, b in zip(ring, ring[1:]))) / 2 * math.cos(math.radians(ring[0][0])) for ring in self.rings)

    def points(self, count):
        """Returns points of a grid that are inside."""
        return [point for point in grid(self.box, count) if self.contains(*point)]


def grid(box, count):
    south, west, north, east = box
    return [(south + (north - south) * i / (count - 1), west + (east - west) * j / (count - 1)) for i in range(count) for j in range(count)]


class Extracts:
    def __init__(self, index):
        extracts = [Extract(feature) for feature in json.loads(index)["features"] if feature.get("geometry") and feature["properties"].get("urls", {}).get("pbf")]
        self.by_id = {extract.id: extract for extract in extracts}
        areas = {extract.id: extract.shape.area() for extract in extracts}
        filled = dict.fromkeys(self.by_id, 0.0)
        for extract in extracts:
            inside = extract.shape.points(9) or extract.shape.rings[0][:1]
            middle = inside[len(inside) // 2]
            for other in extracts:
                if areas[other.id] > areas[extract.id] * 1.01 and other.shape.contains(*middle):
                    filled[other.id] += areas[extract.id]
        # From small to large, and without extracts such as whole continents
        self.extracts = sorted((extract for extract in extracts if filled[extract.id] < COMPOUND_SHARE * areas[extract.id]), key=lambda extract: areas[extract.id])

    def find(self, box):
        """Returns the fewest extracts for a box, and none for the open sea."""
        points = grid(box, SAMPLES)
        found = {extract.id: {point for point in points if extract.shape.contains(*point)} for extract in self.extracts if overlap(extract.shape.box, box)}
        result = []
        missing = set().union(*found.values())
        while missing:
            best = max(found, key=lambda id: len(found[id] & missing))
            result.append(self.by_id[best])
            missing -= found[best]
        return result


def tile_box(zoom, place, margin):
    """Returns south, west, north and east."""
    n = 1 << zoom
    latitude = lambda y: math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * min(max(y, 0), n) / n))))
    longitude = lambda x: min(max(x, 0), n) / n * 360 - 180
    x, y = place
    return latitude(y + 1 + margin), longitude(x - margin), latitude(y - margin), longitude(x + 1 + margin)


def overlap(a, b):
    return a[0] <= b[2] and b[0] <= a[2] and a[1] <= b[3] and b[1] <= a[3]


class Refused(Exception):
    """Tells the visitor to come back later, and details get shown by the game."""

    def __init__(self, status, wait, reason, details=None):
        super().__init__(reason)
        self.status = status
        self.wait = max(1, int(math.ceil(wait)))
        self.details = details or {}


class Job:
    """A region on its way, with the state that its remaining time depends on."""

    def __init__(self, place):
        self.place = place
        self.extracts = []
        self.sizes = {}
        # Bytes that still have to arrive, by the id of the extract
        self.missing = {}
        self.uncut = []
        self.cut_start = None

    def name(self):
        return " and ".join(extract.name for extract in self.extracts) or "a new region"


class Regions:
    """Keeps regions in the cache, and prepares what's missing or old in the background."""

    def __init__(self, settings, cache, take, log, arrived):
        self.settings = settings
        self.cache = cache
        # Called with a visitor or None before a region gets prepared, and raises Refused above the limits
        self.take = take
        self.log = log
        # Called with a region that's ready, and with True when it replaces an older version
        self.arrived = arrived
        self.max_age = settings["MAP_MAX_AGE_HOURS"] * 3600
        megabyte = 1000000
        folder = settings["MAP_EXTRACTS"] or cache.folder / "extracts"
        self.extracts = ExtractStore(folder, settings["MAP_EXTRACTS_MB"] * megabyte, settings["MAP_MIN_FREE_MB"] * megabyte, settings["MAP_MAX_EXTRACT_MB"] * megabyte, self.max_age, settings["MAP_USER_AGENT"], settings["MAP_INDEX_URL"], log)
        self.condition = threading.Condition()
        self.waiting = collections.deque()
        # Functions that run while no region waits
        self.spare_work = collections.deque()
        self.running = None
        # The time of the next try and the reason, by place
        self.failures = {}
        self.renewals = {}
        self.download_speed = DOWNLOAD_SPEED
        self.cut_speed = CUT_SPEED
        self.index = None
        self.index_time = 0
        self.is_open = True
        self.worker = threading.Thread(target=self.work, daemon=True)
        self.worker.start()

    @staticmethod
    def name(place):
        return "region_%d_%d" % place

    def get(self, place, visitor):
        """Returns the name of a prepared region, or orders it and raises Refused with the remaining time."""
        name = self.name(place)
        age = self.cache.age(name, "parts.json")
        if age is not None:
            self.cache.touch(name)
            if age > self.max_age and time.monotonic() > self.renewals.get(place, 0):
                self.renewals[place] = time.monotonic() + RENEWAL_PAUSE
                try:
                    self.order(place, None)
                except Refused as refusal:
                    self.log("can't renew a region now, %s" % refusal)
            return name
        raise self.tell(self.order(place, visitor))

    def tell(self, job):
        seconds = self.seconds_until(job)
        return Refused(503, min(5, seconds), "a region isn't ready yet", {"region": job.name(), "seconds": int(math.ceil(seconds))})

    def order(self, place, visitor):
        with self.condition:
            for job in [self.running, *self.waiting]:
                if job and job.place == place:
                    return job
            until, reason = self.failures.get(place, (0, None))
            if time.monotonic() < until:
                raise Refused(503, until - time.monotonic(), "a region failed before", {"problem": reason} if reason else None)
            if len(self.waiting) >= MAX_WAITING:
                raise Refused(503, 60, "too many regions are waiting")
            self.take(visitor)
            job = Job(place)
            self.waiting.append(job)
            self.condition.notify_all()
            return job

    def add_spare_work(self, work):
        with self.condition:
            self.spare_work.append(work)
            self.condition.notify_all()

    def is_expected(self, place):
        with self.condition:
            return any(job and job.place == place for job in [self.running, *self.waiting])

    def seconds_until(self, job):
        """Adds up the regions ahead, and expects that they share no extract."""
        with self.condition:
            jobs = [other for other in [self.running, *self.waiting] if other]
        seconds = 0.0
        for other in jobs:
            size = sum(other.sizes.values()) or USUAL_SIZE
            if other is self.running and other.extracts:
                cut = max(0.0, sum(other.sizes[extract.id] for extract in other.uncut) / self.cut_speed - (time.monotonic() - other.cut_start if other.cut_start else 0))
                seconds += sum(other.missing.values()) / self.download_speed + cut
            else:
                seconds += size / self.download_speed + size / self.cut_speed
            if other is job:
                break
        return max(1.0, seconds)

    def work(self):
        while self.is_open:
            with self.condition:
                self.condition.wait_for(lambda: self.waiting or self.spare_work or not self.is_open)
                if not self.is_open:
                    break
                job = self.running = self.waiting.popleft() if self.waiting else None
                work = None if job else self.spare_work.popleft()
            if work:
                try:
                    work()
                except Exception as error:
                    self.log("failed to do spare work, %s, %s" % (type(error).__name__, error))
                continue
            start = time.monotonic()
            pause, reason = FAILURE_PAUSE, None
            try:
                self.prepare(job)
                pause = 0
                self.log("prepared a region in %.0f s, %d MB stored" % (time.monotonic() - start, self.cache.total // 1000000))
            except Refused as refusal:
                pause, reason = refusal.wait, str(refusal)
                self.log("can't prepare a region, %s" % reason)
            except Exception as error:
                # One failed region must not end the thread
                self.log("failed to prepare a region, %s, %s" % (type(error).__name__, error))
            finally:
                with self.condition:
                    self.running = None
                    self.failures = {place: failure for place, failure in self.failures.items() if failure[0] > time.monotonic()}
                    if pause:
                        self.failures[job.place] = (time.monotonic() + pause, reason)

    def close(self):
        with self.condition:
            self.is_open = False
            self.condition.notify_all()
        # Wide maps stop right away, but nobody waits for a long download
        self.worker.join(2)

    # -- steps

    def prepare(self, job):
        extracts = self.load_index().find(self.box(job.place, 0))
        folder = self.cache.new_folder(self.name(job.place))
        parts, times = [], [time.time()]
        try:
            for extract in extracts:
                job.sizes[extract.id] = self.extracts.size(extract.id) or USUAL_SIZE
                job.missing[extract.id] = job.sizes[extract.id] if self.extracts.is_outdated(extract.id) else 0
            job.uncut = list(extracts)
            job.extracts = extracts
            # Uses one after another, because a small folder can't hold all of them at once
            for extract in extracts:
                with self.extracts.use(extract.id, extract.name, extract.url, self.make_report(job, extract)) as (path, created):
                    job.missing[extract.id] = 0
                    times.append(created)
                    parts += self.cut(job, extract, path, folder, "part%d" % len(parts))
            (folder / "parts.json").write_text(json.dumps(parts))
            os.utime(folder / "parts.json", (min(times), min(times)))
            is_renewed = self.cache.size(self.name(job.place)) > 0
            if not self.cache.adopt(self.name(job.place), folder):
                raise Refused(503, 600, "The map server has no space left for new regions")
            self.arrived(job.place, is_renewed)
        except Unavailable as error:
            raise Refused(503, error.wait, str(error))
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def make_report(self, job, extract):
        """Returns a function that keeps the remaining time of a job up to date during a download, also when another server downloads."""
        start = []

        def report(count, size):
            now = time.monotonic()
            start.extend([] if start else [now, count])
            if size:
                job.sizes[extract.id] = size
                job.missing[extract.id] = max(0, size - count)
            if now - start[0] > 2 and count > start[1]:
                self.download_speed = (count - start[1]) / (now - start[0])

        return report

    def cut(self, job, extract, source, folder, name):
        """Returns the names of the files with the region, and dense ones have several."""
        job.cut_start = time.monotonic()
        parts = self.cut_box(source, folder, name, self.box(job.place, MARGIN), MAX_SPLITS)
        self.cut_speed = 0.5 * self.cut_speed + 0.5 * job.sizes[extract.id] / max(0.1, time.monotonic() - job.cut_start)
        job.uncut.remove(extract)
        job.cut_start = None
        return parts

    def cut_box(self, source, folder, name, box, splits):
        south, west, north, east = box
        output = folder / (name + ".osm.pbf")
        command = ["nice", "-n", "19", self.settings["MAP_CUTTER"], "region", west, south, east, north, self.settings["MAP_MAX_NODES"], output, source]
        result = subprocess.run(list(map(str, command)), env={**os.environ, **SMALL_QUEUES}, stderr=subprocess.PIPE, text=True)
        if result.returncode == TOO_MUCH and splits and self.is_open:
            lat, lon = (south + north) / 2, (west + east) / 2
            quarters = (south, west, lat, lon), (south, lon, lat, east), (lat, west, north, lon), (lat, lon, north, east)
            return [part for i, quarter in enumerate(quarters) for part in self.cut_box(source, folder, "%s_%d" % (name, i), quarter, splits - 1)]
        if result.returncode == TOO_MUCH:
            raise Refused(503, 3600, "The map of this region is too large for the map server")
        if result.returncode:
            raise OSError("the cutter stopped with %d, %s" % (result.returncode, result.stderr[-300:]))
        return [output.name]

    @staticmethod
    def box(place, margin):
        """Returns south, west, north and east."""
        return tile_box(REGION_ZOOM, place, margin)

    def load_index(self):
        """Returns the list of extracts, and keeps it in memory because reading it takes a second."""
        if not self.index or time.time() - self.index_time > self.max_age:
            self.index = Extracts(self.extracts.load_index())
            self.index_time = time.time()
        return self.index
