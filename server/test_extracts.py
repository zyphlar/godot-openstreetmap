#!/usr/bin/env python3
"""Tests the folder of extracts with several processes. Run it with python3 test_extracts.py. The projects that share extracts.py share this file too."""

import hashlib
import multiprocessing
import os
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from extracts import ExtractStore, Unavailable

EXTRACT = b"map" * 100000


class Geofabrik(BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.paths.append(self.path)
        data = EXTRACT
        if self.path.endswith(".md5"):
            data = (self.server.digest or hashlib.md5(EXTRACT).hexdigest()).encode() + b"  x\n"
        self.send_response(self.server.status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data[:1000])
        time.sleep(self.server.delay)
        self.wfile.write(data[1000:])

    def log_message(self, *_):
        pass


def make(folder, count=10, **changes):
    return ExtractStore(folder, **{"max_bytes": count * len(EXTRACT), "min_free": 0, "max_size": 10**9, "max_age": 3600, "user_agent": "test", "log": lambda text: None, **changes})


def use(folder, id, url, results, seconds=0, count=10):
    """Runs in a process of its own, like another server."""
    reports = []
    try:
        with make(folder, count).use(id, id, url, lambda *report: reports.append(report)) as (path, _):
            results.put(("start", path.stat().st_size, reports))
            time.sleep(seconds)
            results.put(("end", path.exists(), None))
    except Unavailable as error:
        results.put(("unavailable", str(error), None))


class ExtractsTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.geofabrik = ThreadingHTTPServer(("127.0.0.1", 0), Geofabrik)
        self.geofabrik.paths, self.geofabrik.delay, self.geofabrik.status, self.geofabrik.digest = [], 0, 200, None
        threading.Thread(target=self.geofabrik.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
        self.addCleanup(self.geofabrik.server_close)
        self.addCleanup(self.geofabrik.shutdown)
        self.context = multiprocessing.get_context("spawn")
        self.results = self.context.Queue()

    def url(self, id):
        return "http://127.0.0.1:%d/%s" % (self.geofabrik.server_address[1], id)

    def start(self, id, seconds=0, count=10):
        process = self.context.Process(daemon=True, target=use, args=(self.folder, id, self.url(id), self.results, seconds, count))
        process.start()
        self.addCleanup(process.join, 10)
        return process

    def get(self, id, count=10, **changes):
        with make(self.folder, count, **changes).use(id, id, self.url(id)) as (path, created):
            return path.read_bytes() == EXTRACT, created

    def wait_for_part(self):
        for _ in range(1000):
            if (self.folder / "a.part").exists():
                return
            time.sleep(0.01)
        self.fail("no download started")

    def stored(self):
        return sorted(path.name.split(".")[0] for path in self.folder.glob("*.osm.pbf"))

    def set_times(self, **ages):
        for name, age in ages.items():
            os.utime(self.folder / (name + ".used"), (0, time.time() - age))

    def test_servers_share_a_download(self):
        self.geofabrik.delay = 1.5
        [self.start("a") for _ in range(3)]
        answers = [self.results.get(timeout=10) for _ in range(6)]
        self.assertEqual(sorted(answer[:2] for answer in answers), [("end", True)] * 3 + [("start", len(EXTRACT))] * 3)
        # The ones that wait see how far the download is
        for reports in [answer[2] for answer in answers if answer[0] == "start"]:
            self.assertIn(len(EXTRACT), [size for _, size in reports])
        self.assertEqual(self.geofabrik.paths, ["/a", "/a.md5"])

    def test_removes_what_nobody_used_for_the_longest_time(self):
        [self.get(id, 3) for id in "abc"]
        self.set_times(a=10, b=30, c=20)
        self.get("d", 3)
        self.assertEqual(self.stored(), ["a", "c", "d"])

    def test_reading_an_extract_counts_as_use(self):
        [self.get(id, 2) for id in "ab"]
        self.set_times(a=30, b=20)
        # Age and use are different things
        os.utime(self.folder / "a.osm.pbf", (0, time.time() - 1000))
        self.assertLess(self.get("a", 2)[1], time.time() - 900)
        self.get("c", 2)
        self.assertEqual(self.stored(), ["a", "c"])

    def test_other_servers_keep_what_they_read(self):
        self.start("a", 1.5, 2)
        self.assertEqual(self.results.get(timeout=10)[0], "start")
        self.get("b", 2)
        self.set_times(a=100)
        self.get("c", 2)
        self.assertEqual(self.stored(), ["a", "c"])
        with self.assertRaises(Unavailable):
            self.get("d", 1)
        self.assertEqual(self.results.get(timeout=10)[:2], ("end", True))
        self.assertEqual(self.stored(), ["a", "c"])

    def test_counts_the_downloads_of_others(self):
        self.geofabrik.delay = 1.5
        self.start("a", 0, 1)
        self.wait_for_part()
        with self.assertRaises(Unavailable):
            self.get("b", 1)
        self.assertEqual(self.results.get(timeout=10)[0], "start")

    def test_continues_after_a_crash(self):
        self.geofabrik.delay = 5
        process = self.start("a")
        self.wait_for_part()
        process.kill()
        process.join()
        self.geofabrik.delay = 0
        self.assertTrue(self.get("b", 1)[0])
        self.assertEqual(list(self.folder.glob("*.part")), [])
        self.assertTrue(self.get("a", 1)[0])
        self.assertEqual(self.stored(), ["a"])

    def test_keeps_an_old_extract_until_a_new_one_is_complete(self):
        self.get("a")
        for status, digest in (504, None), (200, "0" * 32), (200, None):
            os.utime(self.folder / "a.osm.pbf", (0, 1000))
            self.geofabrik.status, self.geofabrik.digest = status, digest
            is_complete, created = self.get("a", 1)
            self.assertEqual((is_complete, created == 1000), (True, status != 200 or digest is not None))
        self.geofabrik.digest = "0" * 32
        with self.assertRaises(OSError):
            self.get("b")
        self.assertEqual(self.stored(), ["a"])

    def test_refuses_what_does_not_fit(self):
        for changes in {"max_size": 1000}, {"min_free": 1 << 62}, {"max_bytes": 1000}:
            with self.assertRaises(Unavailable):
                self.get("a", **changes)
        self.assertEqual((self.stored(), list(self.folder.glob("*.part"))), ([], []))


if __name__ == "__main__":
    unittest.main()
