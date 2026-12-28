"""Downloads elevation pictures for hills once, and keeps them in the cache of the maps."""

import collections
import threading
import time
import urllib.error
import urllib.request

from geofabrik import Refused

# Pictures are tiles of this zoom level, and one of them takes about 100 kB
PICTURE_ZOOM = 14
MAX_BYTES = 1000000
TIMEOUT = 20
PNG = b"\x89PNG\r\n\x1a\n"
# Pictures that don't exist don't get another try for this many seconds
MISSING_TIME = 86400
MAX_MISSING = 10000
# The source gets this much rest after it failed
PAUSE = 60


class Pictures:
    def __init__(self, cache, url, agent, take, log):
        self.cache = cache
        self.url = url
        self.agent = agent
        # Counts new pictures for a visitor, and raises Refused above the limit
        self.take = take
        self.log = log
        self.lock = threading.Lock()
        self.missing = collections.OrderedDict()
        self.retry_at = 0.0

    def get(self, x, y, visitor):
        """Returns a picture, or None when there isn't one for this place."""
        name = "elevation_%d_%d_%d" % (PICTURE_ZOOM, x, y)
        found = self.cache.read(name, "picture.png")
        if found:
            return found[0]
        with self.lock:
            # Somebody else may have waited for the same picture
            found = self.cache.read(name, "picture.png")
            if found:
                return found[0]
            if time.monotonic() < self.missing.get((x, y), 0):
                return None
            if time.monotonic() < self.retry_at:
                raise Refused(503, PAUSE, "the elevation pictures are unavailable")
            self.take(visitor)
            data = self.download(x, y)
            if data is None:
                self.missing[x, y] = time.monotonic() + MISSING_TIME
                while len(self.missing) > MAX_MISSING:
                    self.missing.popitem(last=False)
            elif not self.cache.write(name, {"picture.png": data}):
                self.log("no space to store an elevation picture")
            return data

    def download(self, x, y):
        request = urllib.request.Request(self.url.format(z=PICTURE_ZOOM, x=x, y=y), headers={"User-Agent": self.agent})
        try:
            with urllib.request.urlopen(request, timeout=TIMEOUT) as answer:
                data = answer.read(MAX_BYTES + 1)
            if data.startswith(PNG) and len(data) <= MAX_BYTES:
                return data
            problem = "not a picture"
        except urllib.error.HTTPError as error:
            # The storage of Amazon answers with 403 for files that don't exist
            if error.code in (403, 404):
                return None
            problem = "status %d" % error.code
        except OSError as error:
            problem = type(error).__name__
        self.retry_at = time.monotonic() + PAUSE
        self.log("an elevation picture can't be downloaded, %s" % problem)
        raise Refused(503, PAUSE, "the elevation pictures are unavailable")
