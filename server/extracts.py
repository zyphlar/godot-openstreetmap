"""Keeps Geofabrik extracts in a folder that several servers on the same computer can share.

The map server of godot-openstreetmap and the Overpass server of overpass-turbo both contain this file. Copy changes to the other project, because servers that share a folder have to agree on its files.

Every extract has up to four files in the folder. The download is complete in <name>.osm.pbf, whose modification time tells how old it is. <name>.used is locked by everybody who reads the extract, and its modification time tells when that was. <name>.download is locked by the one who downloads it, and has the expected size. <name>.part grows during a download.
"""

import contextlib
import fcntl
import hashlib
import os
import shutil
import time
import urllib.request
from pathlib import Path

INDEX_URL = "https://download.geofabrik.de/index-v1.json"
DOWNLOAD_TIMEOUT = 60
POLL_TIME = 0.5


class Unavailable(Exception):
    """Tells people why an extract can't be used now, with the seconds until another try makes sense."""

    def __init__(self, wait, reason):
        super().__init__(reason)
        self.wait = wait


class ExtractStore:
    """Pass sizes in bytes and times in seconds. All servers that share a folder should use the same limits."""

    def __init__(self, folder, max_bytes, min_free, max_size, max_age, user_agent, index_url=INDEX_URL, log=print):
        self.folder = Path(folder)
        self.max_bytes = max_bytes
        self.min_free = min_free
        self.max_size = max_size
        self.max_age = max_age
        self.user_agent = user_agent
        self.index_url = index_url
        self.log = log
        self.folder.mkdir(parents=True, exist_ok=True)

    @contextlib.contextmanager
    def use(self, id, title, url, report=lambda done, size: None):
        """Gives the path and the time of an extract that nobody replaces or removes in the meantime, and downloads it first when it's missing or old."""
        name = id.replace("/", "-")
        path = self.folder / (name + ".osm.pbf")
        for _ in range(3):
            if self.is_outdated(id):
                try:
                    self.renew(name, title, url, report)
                except (OSError, Unavailable) as error:
                    if self.created(id) is None:
                        raise
                    self.log("keeping an old extract, %s" % error)
            with self.lock(name + ".used", fcntl.LOCK_SH) as file:
                # Another server may have removed it before the lock
                if path.exists():
                    os.utime(file.fileno())
                    yield path, path.stat().st_mtime
                    return
        raise Unavailable(60, "The server has no space left for the map of %s" % title)

    def created(self, id):
        """Returns the time of the download, or None."""
        try:
            return (self.folder / (id.replace("/", "-") + ".osm.pbf")).stat().st_mtime
        except OSError:
            return None

    def size(self, id):
        """Returns the bytes of a stored extract, or 0."""
        return file_size(self.folder / (id.replace("/", "-") + ".osm.pbf"))

    def is_outdated(self, id):
        created = self.created(id)
        return created is None or time.time() - created > self.max_age

    def load_index(self):
        """Returns the list of all extracts, which changes a few times each year."""
        path = self.folder / "index.json"
        with self.lock("index.download", fcntl.LOCK_EX):
            if not path.is_file() or time.time() - path.stat().st_mtime > self.max_age:
                try:
                    with self.open(self.index_url) as answer:
                        data = answer.read()
                    if b'"features"' not in data:
                        raise OSError("the list of extracts is damaged")
                    (self.folder / "index.part").write_bytes(data)
                    os.replace(self.folder / "index.part", path)
                except OSError as error:
                    if not path.is_file():
                        raise
                    self.log("can't renew the list of extracts, %s" % error)
            return path.read_bytes()

    def total(self):
        return sum(file_size(path) for path in self.folder.glob("*.osm.pbf"))

    # -- locks

    @contextlib.contextmanager
    def lock(self, name, mode):
        """Raises BlockingIOError with LOCK_NB when somebody else has it. The system releases the locks of servers that crash."""
        with open(self.folder / name, "a+") as file:
            fcntl.flock(file, mode)
            yield file

    def is_locked(self, name):
        try:
            with self.lock(name, fcntl.LOCK_EX | fcntl.LOCK_NB):
                return False
        except BlockingIOError:
            return True

    # -- downloads

    def renew(self, name, title, url, report):
        while True:
            try:
                with self.lock(name + ".download", fcntl.LOCK_EX | fcntl.LOCK_NB) as file:
                    # Another server may have been faster
                    if self.is_outdated(name):
                        self.download(name, title, url, report, file)
                    return
            except BlockingIOError:
                report(file_size(self.folder / (name + ".part")), self.expected_size(name))
                time.sleep(POLL_TIME)

    def expected_size(self, name):
        try:
            return int((self.folder / (name + ".download")).read_text() or 0)
        except (OSError, ValueError):
            return 0

    def download(self, name, title, url, report, file):
        part = self.folder / (name + ".part")
        start = time.monotonic()
        try:
            with self.open(url) as answer:
                size = int(answer.headers.get("Content-Length") or 0)
                if size > self.max_size:
                    raise Unavailable(3600, "The map of %s is too large for this server, with %d MB" % (title, size // 1000000))
                self.reserve(name, title, size, file)
                digest, count = hashlib.md5(), 0
                with open(part, "wb") as output:
                    while data := answer.read(1 << 20):
                        output.write(data)
                        digest.update(data)
                        count += len(data)
                        report(count, size)
                final_url = answer.geturl()
            if size and count != size:
                raise OSError("a download ended early")
            # The latest file redirects to one with a date, whose checksum stays valid during an update
            with self.open(final_url + ".md5") as answer:
                if answer.read(1000).split()[:1] != [digest.hexdigest().encode()]:
                    raise OSError("a download is damaged")
            # Waits for everybody who still reads the old one
            with self.lock(name + ".used", fcntl.LOCK_EX) as used:
                os.replace(part, self.folder / (name + ".osm.pbf"))
                os.utime(used.fileno())
            self.log("downloaded an extract with %d MB in %.0f s" % (count // 1000000, time.monotonic() - start))
        finally:
            part.unlink(missing_ok=True)
            file.truncate(0)

    def open(self, url):
        return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": self.user_agent}), timeout=DOWNLOAD_TIMEOUT)

    def reserve(self, name, title, size, file):
        """Makes room by removing what nobody used for the longest time, and counts the downloads of other servers as well."""
        with self.lock("folder.lock", fcntl.LOCK_EX), contextlib.ExitStack() as locks:
            reserved = pending = size
            for path in self.folder.glob("*.part"):
                other = path.name[:-len(".part")]
                if other not in (name, "index"):
                    if self.is_locked(other + ".download"):
                        reserved += self.expected_size(other)
                        pending += max(0, self.expected_size(other) - file_size(path))
                    else:
                        # Left over from a server that crashed
                        path.unlink(missing_ok=True)
            others = [path.name[:-len(".osm.pbf")] for path in self.folder.glob("*.osm.pbf") if path.name != name + ".osm.pbf"]
            sizes = {other: self.size(other) for other in others}
            missing = max(sum(sizes.values()) + reserved - self.max_bytes, self.min_free + pending - shutil.disk_usage(self.folder).free)
            removed = []
            for other in sorted(others, key=self.last_use):
                if missing <= 0:
                    break
                try:
                    locks.enter_context(self.lock(other + ".used", fcntl.LOCK_EX | fcntl.LOCK_NB))
                except BlockingIOError:
                    continue
                removed.append(other)
                missing -= sizes[other]
            if missing > 0:
                raise Unavailable(600, "The server has no space left for the map of %s" % title)
            for other in removed:
                (self.folder / (other + ".osm.pbf")).unlink(missing_ok=True)
            file.truncate(0)
            file.write(str(size))
            file.flush()
            # Tells other servers about the reserved space
            (self.folder / (name + ".part")).touch()

    def last_use(self, name):
        try:
            return (self.folder / (name + ".used")).stat().st_mtime
        except OSError:
            return 0


def file_size(path):
    try:
        return path.stat().st_size
    except OSError:
        return 0
