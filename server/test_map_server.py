#!/usr/bin/env python3
"""Tests the map server against a made up Overpass server. Run it with python3 test_map_server.py."""

import gzip
import json
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
import xml.etree.ElementTree as ElementTree
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import map_server

X, Y = 11649, 23653


def make_map():
    """One road through two tiles, a lamp, and a lake that belongs to a relation."""
    lon, lat = map_server.tile_corner(X + 0.5, Y + 0.5, 16)
    east = map_server.tile_corner(X + 1.5, Y + 0.5, 16)[0]
    return (
        '<osm version="0.6"><note>x</note><meta osm_base="now"/>'
        f'<node id="1" lat="{lat}" lon="{lon}"/><node id="2" lat="{lat}" lon="{east}"/>'
        f'<node id="3" lat="{lat}" lon="{lon}"><tag k="highway" v="street_lamp"/></node>'
        '<way id="10"><nd ref="1"/><nd ref="2"/><tag k="name" v="A &amp; B"/></way>'
        '<relation id="20"><member type="way" ref="10" role="outer"/><tag k="type" v="multipolygon"/></relation></osm>'
    ).encode()


# Answers like Godot does, asks for one area and writes how many maps it got
CONVERTER = """#!%s
import json, os, sys, time
maps = os.environ["XDG_DATA_HOME"] + "/maps"
os.makedirs(maps)
print("noise")
print("@" + json.dumps({"format": "7-1", "maps": maps}), flush=True)
for line in sys.stdin:
    job = json.loads(line)
    if %r == "crash":
        sys.exit(1)
    is_done = os.path.exists(maps + "/area_20.osm")
    if is_done:
        open(job["output"], "w").write("%%d %%d %%d" %% (job["x"], job["y"], len(os.listdir(maps))))
    print("@" + json.dumps({"areas": ["20"], "is_done": is_done}), flush=True)
"""


class Overpass(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.server.count += 1
        time.sleep(self.server.delay)
        self.send_response(self.server.status)
        for key, value in self.server.headers.items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(self.server.body)

    def log_message(self, *_):
        pass


class MapServerTest(unittest.TestCase):
    def start(self, **settings):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.overpass = ThreadingHTTPServer(("127.0.0.1", 0), Overpass)
        self.overpass.count, self.overpass.delay, self.overpass.status, self.overpass.headers, self.overpass.body = 0, 0, 200, {}, make_map()
        self.run_server(self.overpass)
        self.settings = map_server.read_settings({"MAP_PORT": "0", "MAP_CACHE": self.folder.name + "/cache", "MAP_MIN_FREE_MB": "0", **{key: str(value) for key, value in settings.items()}})
        self.settings["MAP_OVERPASS_URL"] = "http://127.0.0.1:%d/" % self.overpass.server_address[1]
        self.server = map_server.Server(self.settings)
        self.run_server(self.server)

    def run_server(self, server):
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

    def get(self, path, **headers):
        request = urllib.request.Request("http://127.0.0.1:%d%s" % (self.server.server_address[1], path), headers={key.replace("_", "-"): value for key, value in headers.items()})
        try:
            with urllib.request.urlopen(request, timeout=10) as answer:
                return answer.status, answer.read(), answer.headers
        except urllib.error.HTTPError as error:
            return error.code, error.read(), error.headers

    def tile(self, x=X, y=Y, **headers):
        return self.get("/16/%d/%d.osm.gz" % (x, y), **headers)

    def test_splits_a_block_into_tiles(self):
        self.start()
        contents = {}
        for x in range(X, X + 3):
            status, data, _ = self.tile(x)
            self.assertEqual(status, 200)
            root = ElementTree.fromstring(gzip.decompress(data))
            contents[x] = sorted(element.tag + element.get("id") for element in root if element.get("id"))
        self.assertEqual(contents[X], ["node1", "node2", "node3", "relation20", "way10"])
        self.assertEqual(contents[X + 1], ["node1", "node2", "relation20", "way10"])
        self.assertEqual(contents[X + 2], [])
        self.assertEqual(self.overpass.count, 1)

    def test_people_who_ask_together_share_a_download(self):
        self.start()
        self.overpass.delay = 0.3
        results = []
        threads = [threading.Thread(target=lambda: results.append(self.tile()[0])) for _ in range(8)]
        [thread.start() for thread in threads]
        [thread.join() for thread in threads]
        self.assertEqual(results, [200] * 8)
        self.assertEqual(self.overpass.count, 1)

    def test_strange_paths_never_reach_overpass(self):
        self.start()
        for path in ["/", "/wp-login.php", "/16/1/99999.osm.gz", "/16/70000/1.osm.gz", "/15/1/1.osm.gz", "/16/1/../../x", "/16/-1/1.osm.gz", "/area/x.osm.gz", "/16/1/1.osm.gz/x"]:
            self.assertEqual(self.get(path)[0], 404, path)
        self.assertEqual(self.overpass.count, 0)

    def test_limits_new_areas_but_not_stored_ones(self):
        self.start(MAP_NEW_AREAS_PER_HOUR=2)
        statuses = [self.tile(X + 4 * i)[0] for i in range(4)]
        self.assertEqual(statuses, [200, 200, 429, 429])
        self.assertGreater(int(self.tile(X + 8)[2]["Retry-After"]), 60)
        self.assertEqual(self.tile(X)[0], 200)
        self.assertEqual(self.overpass.count, 2)

    def test_limits_requests_for_each_visitor_behind_a_proxy(self):
        self.start(MAP_REQUESTS_PER_MINUTE=3, MAP_TRUST_PROXY=1)
        # Visitors can write the first addresses themselves
        self.assertEqual([self.tile(X_Forwarded_For="9.9.9.%d, 1.1.1.1" % i)[0] for i in range(4)], [200, 200, 200, 429])
        self.assertEqual(self.tile(X_Forwarded_For="2.2.2.2")[0], 200)
        self.assertEqual([self.tile(X_Forwarded_For="2001:db8::%d" % i)[0] for i in range(4)], [200, 200, 200, 429])

    def test_limits_downloads_for_everyone(self):
        self.start(MAP_DOWNLOADS_PER_DAY=1, MAP_TRUST_PROXY=1)
        self.assertEqual(self.tile(X, X_Forwarded_For="1.1.1.1")[0], 200)
        self.assertEqual(self.tile(X + 4, X_Forwarded_For="2.2.2.2")[0], 503)
        self.assertEqual(self.overpass.count, 1)

    def test_removes_the_least_recently_used_maps(self):
        self.start()
        self.tile(X)
        size = self.server.maps.cache.total
        self.server.maps.cache.max_bytes = int(2.5 * size)
        self.tile(X + 4)
        self.tile(X)
        self.tile(X + 8)
        self.assertLessEqual(self.server.maps.cache.total, 2.5 * size)
        self.assertEqual(sorted(path.name for path in self.server.maps.cache.folder.iterdir()), ["tile_2912_5913", "tile_2914_5913"])

    def test_serves_without_storing_when_the_disk_is_full(self):
        self.start()
        self.server.maps.cache.min_free = 1 << 62
        self.assertEqual(self.tile()[0], 200)
        self.assertEqual(list(self.server.maps.cache.folder.iterdir()), [])

    def test_waits_when_overpass_is_busy(self):
        self.start()
        self.overpass.status, self.overpass.headers = 429, {"Retry-After": "7"}
        status, _, headers = self.tile()
        self.assertEqual((status, headers["Retry-After"]), (503, "7"))
        self.assertEqual(self.tile(X + 4)[0], 503)
        self.assertEqual(self.overpass.count, 1)

    def test_refuses_incomplete_answers(self):
        self.start()
        self.overpass.body = b'<osm version="0.6"><remark>runtime error: Query timed out</remark></osm>'
        self.assertEqual(self.tile()[0], 503)
        self.assertEqual(self.server.maps.cache.total, 0)

    def test_old_maps_get_renewed_or_stay_when_overpass_is_down(self):
        self.start(MAP_MAX_AGE_HOURS=1)
        self.assertEqual(self.tile()[0], 200)
        file = self.server.maps.cache.folder / "tile_2912_5913" / ("%d_%d.osm.gz" % (X, Y))
        map_server.os.utime(file, (0, 0))
        self.assertEqual(self.tile()[0], 200)
        self.assertEqual(self.overpass.count, 2)
        map_server.os.utime(file, (0, 0))
        self.overpass.status = 504
        self.assertEqual(self.tile()[0], 200)

    def test_finds_stored_maps_after_a_restart(self):
        self.start()
        self.tile()
        again = map_server.Cache(self.settings["MAP_CACHE"], 10**9, 0)
        self.assertEqual((again.total, list(again.sizes)), (self.server.maps.cache.total, ["tile_2912_5913"]))

    def test_downloads_the_areas_of_a_block_together(self):
        self.start()
        relation = '<relation id="%d"><member type="way" ref="10" role="outer"/><member type="way" ref="99" role="outer"/><tag k="natural" v="water"/><tag k="type" v="multipolygon"/></relation>'
        self.overpass.body = make_map().replace(b"</osm>", (relation % 21 + relation % 22).encode() + b"</osm>")
        self.tile()
        for id in ["21", "22", "21"]:
            status, data, _ = self.get("/area/%s.osm.gz" % id)
            root = ElementTree.fromstring(gzip.decompress(data))
            self.assertEqual((status, [relation.get("id") for relation in root.iter("relation")]), (200, [id]))
        self.assertEqual(self.overpass.count, 2)

    def test_reads_settings_from_a_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = map_server.Path(folder) / ".env"
            self.assertEqual(map_server.read_env_file(path), {})
            path.write_text("# MAP_PORT=1\n\nMAP_PORT = 9000\nMAP_USER_AGENT=\"maps (https://example.org/?a=b)\"\n")
            settings = map_server.read_settings({**map_server.read_env_file(path), "MAP_CACHE_MB": "5"})
        self.assertEqual((settings["MAP_PORT"], settings["MAP_CACHE_MB"], settings["MAP_USER_AGENT"]), (9000, 5, "maps (https://example.org/?a=b)"))

    def start_converter(self, mode="", **settings):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        godot = map_server.Path(folder.name) / "godot"
        godot.write_text(CONVERTER % (sys.executable, mode))
        godot.chmod(0o755)
        self.start(MAP_GODOT=godot, **settings)

    def finished(self, rings=0, x=X + 1, y=Y + 1, format="7-1"):
        status, data, _ = self.get("/tiles/%s/16/%d/%d/%d.json" % (format, x, y, rings))
        return json.loads(data)["tiles"] if status == 200 else status

    def wait_for_tiles(self):
        tiles = self.server.finished
        for _ in range(500):
            if not tiles.orders and not tiles.running:
                return
            time.sleep(0.01)
        self.fail("the converter takes too long")

    def test_converts_the_tiles_around_a_place(self):
        self.start_converter()
        self.assertEqual(self.finished(1), "0" * 9)
        self.wait_for_tiles()
        self.assertEqual(self.finished(1), "1" * 9)
        status, data, _ = self.get("/tile/7-1/16/%d/%d.twm.gz" % (X + 1, Y + 1))
        self.assertEqual((status, gzip.decompress(data).split()[:2]), (200, [b"%d" % (X + 1), b"%d" % (Y + 1)]))
        self.assertEqual(self.get("/tile/7-1/16/%d/%d.twm.gz" % (X + 9, Y))[0], 404)
        self.assertEqual(self.get("/tile/8-1/16/%d/%d.twm.gz" % (X + 1, Y + 1))[0], 404)

    def test_only_offers_tiles_with_a_converter(self):
        self.start()
        self.assertEqual(self.finished(), 404)
        self.start(MAP_GODOT="/bin/false")
        self.assertEqual((self.finished(), self.tile()[0]), (404, 200))
        self.start_converter()
        self.assertEqual(self.finished(format="8-1"), 404)

    def test_limits_the_tiles_of_a_visitor(self):
        self.start_converter(MAP_TILES_PER_HOUR=4)
        self.finished(1)
        self.wait_for_tiles()
        self.assertEqual(self.finished(1).count("1"), 4)

    def test_gives_up_on_tiles_that_crash_the_converter(self):
        self.start_converter("crash")
        self.finished()
        self.wait_for_tiles()
        self.assertEqual(self.finished(), "0")
        self.assertEqual((len(self.server.finished.orders), self.tile()[0]), (0, 200))

    def test_old_tiles_stay_when_their_maps_did_not_change(self):
        self.start_converter()
        self.finished()
        self.wait_for_tiles()
        cache = self.server.maps.cache
        file = cache.folder / self.server.finished.name(X + 1, Y + 1) / map_server.FINISHED_FILE
        for change, is_new in [(b"", False), (b'<node id="4" lat="1" lon="1"><tag k="a" v="b"/></node>', False), (b'<way id="11"><nd ref="1"/><nd ref="2"/></way>', True)]:
            for path in cache.folder.glob("*/*"):
                map_server.os.utime(path, (0, 0))
            file.write_bytes(b"old")
            map_server.os.utime(file, (0, 0))
            self.overpass.body = make_map().replace(b"</osm>", change + b"</osm>")
            self.assertEqual(self.finished(), "1")
            self.wait_for_tiles()
            self.assertEqual(file.read_bytes() != b"old", is_new)
            self.assertGreater(file.stat().st_mtime, 0)

    def test_removes_tiles_of_other_versions(self):
        self.start_converter()
        cache = self.server.maps.cache
        for name in ["done_6-1_1_1", "done_7-1_1_1", "tile_1_1"]:
            cache.write(name, {"x": b"x"})
        cache.keep_only("done_", "done_7-1_")
        self.assertEqual(sorted(cache.sizes), ["done_7-1_1_1", "tile_1_1"])

    def test_serves_whole_areas(self):
        self.start()
        status, data, headers = self.get("/area/20.osm.gz")
        self.assertEqual((status, headers["Access-Control-Allow-Origin"]), (200, "*"))
        self.assertIsNotNone(ElementTree.fromstring(gzip.decompress(data)).find("relation"))


if __name__ == "__main__":
    unittest.main()
