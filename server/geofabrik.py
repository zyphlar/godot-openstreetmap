"""Prepares regions of the map from Geofabrik extracts, one at a time, and tells how long that takes."""

import collections
import hashlib
import json
import math
import os
import shutil
import subprocess
import threading
import time
import urllib.request

INDEX_URL = "https://download.geofabrik.de/index-v1.json"
INDEX_FILE = "index.json"
DOWNLOAD_TIMEOUT = 60
# Regions are tiles of this zoom level, which are 28 km wide in Oregon
REGION_ZOOM = 10
# Ways that cross a region without a point inside need some space around it
MARGIN = 0.1
MAX_WAITING = 20
# The cutter stops with this code when a region is too dense
TOO_MUCH = 3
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
    """Keeps extracts and regions in the cache, and prepares what's missing or old in the background."""

    def __init__(self, settings, cache, take, log, forget):
        self.settings = settings
        self.cache = cache
        # Called with a visitor or None before a region gets prepared, and raises Refused above the limits
        self.take = take
        self.log = log
        # Called with a region after its new version arrived
        self.forget = forget
        self.max_age = settings["MAP_MAX_AGE_HOURS"] * 3600
        self.condition = threading.Condition()
        self.waiting = collections.deque()
        self.running = None
        # The time of the next try and the reason, by place
        self.failures = {}
        self.renewals = {}
        self.download_speed = DOWNLOAD_SPEED
        self.cut_speed = CUT_SPEED
        self.index = None
        self.index_time = 0
        self.is_open = True
        threading.Thread(target=self.work, daemon=True).start()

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
                self.condition.wait_for(lambda: self.waiting or not self.is_open)
                if not self.is_open:
                    break
                job = self.running = self.waiting.popleft()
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

    # -- steps

    def prepare(self, job):
        extracts = self.load_index().find(self.box(job.place, 0))
        folder = self.cache.new_folder(self.name(job.place))
        names = [self.extract_name(extract) for extract in extracts]
        try:
            with self.cache.hold(names):
                for extract, name in zip(extracts, names):
                    is_current = (self.cache.age(name, "map.osm.pbf") or self.max_age) < self.max_age
                    job.sizes[extract.id] = self.cache.size(name) or USUAL_SIZE
                    job.missing[extract.id] = 0 if is_current else job.sizes[extract.id]
                job.uncut = list(extracts)
                job.extracts = extracts
                for extract, name in zip(extracts, names):
                    if job.missing[extract.id]:
                        self.renew_extract(job, extract, name)
                created = min((time.time() - self.cache.age(name, "map.osm.pbf") for name in names), default=time.time())
                parts = []
                for extract, name in zip(extracts, names):
                    parts.append("part%d.osm.pbf" % len(parts))
                    self.cut(job, extract, self.cache.folder / name / "map.osm.pbf", folder / parts[-1])
            (folder / "parts.json").write_text(json.dumps(parts))
            os.utime(folder / "parts.json", (created, created))
            if not self.cache.adopt(self.name(job.place), folder):
                raise Refused(503, 600, "The map server has no space left for new regions")
            self.forget(job.place)
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def cut(self, job, extract, source, output):
        job.cut_start = time.monotonic()
        south, west, north, east = self.box(job.place, MARGIN)
        command = ["nice", self.settings["MAP_CUTTER"], "region", west, south, east, north, self.settings["MAP_MAX_NODES"], output, source]
        result = subprocess.run(list(map(str, command)), env={**os.environ, **SMALL_QUEUES}, stderr=subprocess.PIPE, text=True)
        if result.returncode == TOO_MUCH:
            raise Refused(503, 3600, "The map of this region is too large for the map server")
        if result.returncode:
            raise OSError("the cutter stopped with %d, %s" % (result.returncode, result.stderr[-300:]))
        self.cut_speed = 0.5 * self.cut_speed + 0.5 * job.sizes[extract.id] / max(0.1, time.monotonic() - job.cut_start)
        job.uncut.remove(extract)
        job.cut_start = None

    @staticmethod
    def box(place, margin):
        """Returns south, west, north and east."""
        n = 1 << REGION_ZOOM
        latitude = lambda y: math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * min(max(y, 0), n) / n))))
        longitude = lambda x: min(max(x, 0), n) / n * 360 - 180
        x, y = place
        return latitude(y + 1 + margin), longitude(x - margin), latitude(y - margin), longitude(x + 1 + margin)

    @staticmethod
    def extract_name(extract):
        return "extract_" + extract.id.replace("/", "-")

    def renew_extract(self, job, extract, name):
        try:
            self.download_extract(job, extract, name)
        except (OSError, Refused) as error:
            if self.cache.age(name, "map.osm.pbf") is None:
                raise
            self.log("keeping an old extract, %s" % error)
        job.missing[extract.id] = 0

    def download_extract(self, job, extract, name):
        folder = self.cache.new_folder(name)
        try:
            with self.open(extract.url) as answer:
                size = int(answer.headers.get("Content-Length") or 0)
                if size:
                    job.sizes[extract.id] = job.missing[extract.id] = size
                if size > self.settings["MAP_MAX_EXTRACT_MB"] * 1000000:
                    raise Refused(503, 3600, "The map of %s is too large for the map server" % extract.name)
                if not self.cache.make_room(size):
                    raise Refused(503, 600, "The map server has no space left for the map of %s" % extract.name)
                digest, count, start = hashlib.md5(), 0, time.monotonic()
                with open(folder / "map.osm.pbf", "wb") as file:
                    while data := answer.read(1 << 20):
                        file.write(data)
                        digest.update(data)
                        count += len(data)
                        job.missing[extract.id] = max(0, size - count)
                        if time.monotonic() - start > 2:
                            self.download_speed = count / (time.monotonic() - start)
                url = answer.geturl()
            if size and count != size:
                raise OSError("a download ended early")
            # The latest file redirects to one with a date, whose checksum stays valid during an update
            with self.open(url + ".md5") as answer:
                if answer.read(1000).split()[:1] != [digest.hexdigest().encode()]:
                    raise OSError("a download is damaged")
            if not self.cache.adopt(name, folder):
                raise Refused(503, 600, "The map server has no space left for the map of %s" % extract.name)
            self.log("downloaded an extract with %d MB in %.0f s" % (count // 1000000, time.monotonic() - start))
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def open(self, url):
        return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": self.settings["MAP_USER_AGENT"]}), timeout=DOWNLOAD_TIMEOUT)

    def load_index(self):
        """Returns the list of extracts, which changes a few times each year."""
        if self.index and time.time() - self.index_time < self.max_age:
            return self.index
        path = self.cache.folder / INDEX_FILE
        if not path.is_file() or time.time() - path.stat().st_mtime > self.max_age:
            try:
                with self.open(self.settings["MAP_INDEX_URL"]) as answer:
                    data = answer.read()
                Extracts(data)
                path.write_bytes(data)
            except (OSError, ValueError, KeyError):
                if not path.is_file():
                    raise
                self.log("can't renew the list of extracts")
        self.index = Extracts(path.read_bytes())
        self.index_time = time.time()
        return self.index
