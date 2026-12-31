#!/usr/bin/env python3
"""Tests the map server against a made up Geofabrik server. Build cut-map as README.md explains, and run this with MAP_CUTTER=./cut-map python3 test_map_server.py."""

import collections
import gzip
import hashlib
import json
import math
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
import zlib
import xml.etree.ElementTree as ElementTree
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import elevation
import extracts
import geofabrik
import map_server

CUTTER = os.environ.get("MAP_CUTTER", "cut-map")
DRAWER = os.environ.get("MAP_DRAWER", "draw-map")
X, Y = 11649, 23653
REGION = X // map_server.REGION_TILES, Y // map_server.REGION_TILES
# Tiles from here to the east are in another region
NEXT_X = (REGION[0] + 1) * map_server.REGION_TILES


# -- a small writer for the format of the extracts


def number(value):
    result = b""
    while value > 127:
        result += bytes([value & 127 | 128])
        value >>= 7
    return result + bytes([value])


def signed(value):
    return number(value * 2 if value >= 0 else -value * 2 - 1)


def field(key, value):
    return number(key << 3 | 2) + number(len(value)) + value if isinstance(value, bytes) else number(key << 3) + number(value)


def differences(values):
    return b"".join(signed(value - last) for value, last in zip(values, [0, *values]))


def make_extract(xml):
    strings, groups = [b""], b""

    def index(text):
        if text.encode() not in strings:
            strings.append(text.encode())
        return number(strings.index(text.encode()))

    for element in ElementTree.fromstring(xml):
        if element.tag not in ("node", "way", "relation"):
            continue
        id, tags = int(element.get("id")), element.findall("tag")
        content = field(1, id * 2 if element.tag == "node" else id) + field(2, b"".join(index(tag.get("k")) for tag in tags)) + field(3, b"".join(index(tag.get("v")) for tag in tags))
        if element.tag == "node":
            content += b"".join(number(key << 3) + signed(round(float(element.get(name)) * 1e7)) for key, name in ((8, "lat"), (9, "lon")))
        elif element.tag == "way":
            content += field(8, differences([int(nd.get("ref")) for nd in element.findall("nd")]))
        else:
            members = element.findall("member")
            content += field(8, b"".join(index(member.get("role")) for member in members)) + field(9, differences([int(member.get("ref")) for member in members]))
            content += field(10, b"".join(number(["node", "way", "relation"].index(member.get("type"))) for member in members))
        groups += field(2, field({"node": 1, "way": 3, "relation": 4}[element.tag], content))
    result = b""
    for type, block in (b"OSMHeader", field(4, b"OsmSchema-V0.6")), (b"OSMData", field(1, b"".join(field(1, text) for text in strings)) + groups):
        blob = field(1, block) + field(2, len(block))
        header = field(1, type) + field(3, len(blob))
        result += len(header).to_bytes(4, "big") + header + blob
    return result


def place(x, y):
    lon, lat = tile_corner(x, y)
    return f'lat="{lat:.7f}" lon="{lon:.7f}"'


def tile_corner(x, y):
    n = 1 << map_server.TILE_ZOOM
    return x / n * 360 - 180, math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / n))))


def make_map(nodes="", ways="", relations=""):
    """One road through two tiles, a lamp, and a lake whose outline continues far away in another region."""
    return (
        '<osm version="0.6">'
        f'<node id="1" {place(X + 0.5, Y + 0.5)}/><node id="2" {place(X + 1.5, Y + 0.5)}/>'
        f'<node id="3" {place(X + 0.5, Y + 0.5)}><tag k="highway" v="street_lamp"/></node>'
        f'<node id="4" {place(NEXT_X + 20.5, Y + 0.5)}/><node id="5" {place(NEXT_X + 21.5, Y + 0.5)}/>{nodes}'
        '<way id="10"><nd ref="1"/><nd ref="2"/><tag k="name" v="A &amp; B"/></way>'
        f'<way id="12"><nd ref="4"/><nd ref="5"/></way>{ways}'
        '<relation id="20"><member type="way" ref="10" role="outer"/><member type="way" ref="12" role="outer"/><tag k="natural" v="water"/><tag k="type" v="multipolygon"/></relation>'
        f"{relations}</osm>"
    )


# Answers like Godot does, asks for one area and writes how many maps it got
CONVERTER = """#!%s
import json, os, sys, time
maps = os.environ["XDG_DATA_HOME"] + "/maps"
os.makedirs(maps)
print("noise")
pictures = os.environ["XDG_DATA_HOME"] + "/pictures"
os.makedirs(pictures)
print("@" + json.dumps({"format": "7-1", "maps": maps, "pictures": pictures}), flush=True)
for line in sys.stdin:
    job = json.loads(line)
    if %r == "crash":
        sys.exit(1)
    is_done = os.path.exists(maps + "/area_20.osm")
    if is_done:
        open(job["output"], "w").write("%%d %%d %%d %%d %%s" %% (job["x"], job["y"], len(os.listdir(maps)), len(os.listdir(pictures)), os.path.exists("override.cfg")))
    # Long bridges ask for a picture far away
    far = [] if os.path.exists(pictures + "/14_5_6.png") or not os.path.exists("override.cfg") else [[5, 6]]
    print("@" + json.dumps({"areas": ["20"], "is_done": is_done, "pictures": far}), flush=True)
"""


class Geofabrik(BaseHTTPRequestHandler):
    def do_GET(self):
        server = self.server
        status, body = 200, b""
        if self.path == "/index.json":
            body = json.dumps({"features": [make_feature("http://127.0.0.1:%d" % server.server_address[1], *extract) for extract in server.extracts]}).encode()
        elif self.path.endswith(".pbf"):
            server.downloads.append(self.path)
            time.sleep(server.delay)
            status, body = server.status, server.body
        elif self.path.startswith("/elevation/"):
            server.downloads.append(self.path)
            status, body = server.picture
        elif self.path.endswith(".md5"):
            body = (server.digest or hashlib.md5(server.body).hexdigest()).encode() + b"  file"
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


def make_feature(url, id, west, south, east, north):
    ring = [[west, south], [east, south], [east, north], [west, north], [west, south]]
    return {"properties": {"id": id, "name": id.title(), "urls": {"pbf": "%s/%s.pbf" % (url, id)}}, "geometry": {"type": "Polygon", "coordinates": [ring]}}


@unittest.skipUnless(shutil.which(CUTTER), "set MAP_CUTTER to the program made from cut_map.cpp")
class MapServerTest(unittest.TestCase):
    def start(self, **settings):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.geofabrik = ThreadingHTTPServer(("127.0.0.1", 0), Geofabrik)
        self.geofabrik.downloads, self.geofabrik.delay, self.geofabrik.status, self.geofabrik.digest, self.geofabrik.body = [], 0, 200, None, make_extract(make_map())
        self.geofabrik.extracts = [("west", -130, 40, -110, 50)]
        self.geofabrik.picture = 200, elevation.PNG + b"heights"
        self.run_server(self.geofabrik)
        self.settings = map_server.read_settings({"MAP_PORT": "0", "MAP_CUTTER": CUTTER, "MAP_DRAWER": DRAWER, "MAP_CACHE": self.folder.name + "/cache", "MAP_MIN_FREE_MB": "0", **{key: str(value) for key, value in settings.items()}})
        self.settings["MAP_INDEX_URL"] = "http://127.0.0.1:%d/index.json" % self.geofabrik.server_address[1]
        self.settings["MAP_ELEVATION_URL"] = "http://127.0.0.1:%d/elevation/{z}/{x}/{y}.png" % self.geofabrik.server_address[1]
        self.server = map_server.Server(self.settings)
        self.run_server(self.server)

    def run_server(self, server):
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

    def ask(self, path, **headers):
        request = urllib.request.Request("http://127.0.0.1:%d%s" % (self.server.server_address[1], path), headers={key.replace("_", "-"): value for key, value in headers.items()})
        try:
            with urllib.request.urlopen(request, timeout=10) as answer:
                return answer.status, answer.read(), answer.headers
        except urllib.error.HTTPError as error:
            return error.code, error.read(), error.headers

    def get(self, path, **headers):
        """Asks again while a region gets prepared, like the game does."""
        for _ in range(500):
            answer = self.ask(path, **headers)
            if answer[0] != 503 or b"seconds" not in answer[1]:
                break
            time.sleep(0.01)
        return answer

    def path(self, x=X, y=Y):
        return "/16/%d/%d.osm.gz" % (x, y)

    def tile(self, x=X, y=Y, **headers):
        return self.get(self.path(x, y), **headers)

    def ids(self, data):
        return sorted(element.tag + element.get("id") for element in ElementTree.fromstring(gzip.decompress(data)) if element.get("id"))

    def wait_for_regions(self):
        regions = self.server.maps.regions
        for _ in range(500):
            if not regions.waiting and not regions.running:
                return
            time.sleep(0.01)
        self.fail("the regions take too long")

    def make_old(self):
        for path in self.server.maps.cache.folder.glob("*/*.*"):
            os.utime(path, (0, 0))
        self.server.maps.regions.renewals.clear()

    def test_cuts_tiles_out_of_an_extract(self):
        self.start()
        contents = {x: self.ids(self.tile(x)[1]) for x in range(X, X + 3)}
        self.assertEqual(contents[X], ["node1", "node2", "node3", "relation20", "way10"])
        self.assertEqual(contents[X + 1], ["node1", "node2", "relation20", "way10"])
        self.assertEqual(contents[X + 2], [])
        root = ElementTree.fromstring(gzip.decompress(self.tile()[1]))
        self.assertEqual([(tag.get("k"), tag.get("v")) for tag in root.find("way").iter("tag")], [("name", "A & B")])
        self.assertEqual("%s %s" % (root.find("node").get("lat"), root.find("node").get("lon")), place(X + 0.5, Y + 0.5).replace("lat=", "").replace("lon=", "").replace('"', ""))
        self.assertEqual(self.geofabrik.downloads, ["/west.pbf"])

    def test_tiles_know_all_of_a_tunnel_that_passes_through(self):
        nodes = "".join(f'<node id="{id}" {place(X + x, Y + 0.5)}/>' for id, x in [(6, 0.8), (7, 1.2), (8, 2.5), (9, 0.1), (13, 5.5)])
        ways = "".join('<way id="%d"><nd ref="%d"/><nd ref="%d"/><tag k="highway" v="primary"/>%s</way>' % (id, start, end, '<tag k="tunnel" v="yes"/>' if is_tunnel else "") for id, start, end, is_tunnel in [(30, 6, 7, True), (31, 7, 8, True), (32, 9, 6, False), (33, 8, 13, False)])
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        for x, expected in [(X, ["way10", "way30", "way31", "way32"]), (X + 2, ["way30", "way31", "way33"]), (X + 4, ["way33"])]:
            root = ElementTree.fromstring(gzip.decompress(self.tile(x)[1]))
            self.assertEqual(sorted("way" + way.get("id") for way in root.iter("way")), expected)
            self.assertEqual([way.get("id") for way in root.iter("way") if way.find("tag[@k='tunnel:complete']") is not None], [id[3:] for id in expected if id in ("way30", "way31")])

    def test_tracks_know_the_next_station_far_away(self):
        nodes = "".join(f'<node id="{id}" {place(X + x, Y + 0.5)}/>' for id, x in [(6, 0.2), (7, 0.8), (8, 40), (9, 80)])
        nodes += f'<node id="13" {place(X + 60, Y + 0.6)}><tag k="railway" v="station"/><tag k="name" v="Far &amp; Away"/></node><node id="14" {place(X + 30, Y + 0.5)}><tag k="railway" v="station"/><tag k="station" v="subway"/><tag k="name" v="Underground"/></node>'
        ways = "".join('<way id="%d"><nd ref="%d"/><nd ref="%d"/><tag k="railway" v="rail"/></way>' % way for way in [(30, 6, 7), (31, 8, 7), (32, 8, 9)])
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        track = next(way for way in ElementTree.fromstring(gzip.decompress(self.tile()[1])).iter("way") if way.get("id") == "30")
        tags = {tag.get("k"): tag.get("v") for tag in track.iter("tag")}
        self.assertEqual(sorted(tags), ["next_station:forward", "railway"])
        lat, lon, name = tags["next_station:forward"].split(" ", 2)
        self.assertEqual(name, "Far & Away")
        self.assertEqual(place(X + 60, Y + 0.6)[:10], ('lat="%s' % lat)[:10])

    def test_tiles_with_a_highway_know_the_exits_nearby(self):
        nodes = f'<node id="6" {place(X + 0.2, Y + 0.2)}/><node id="7" {place(X + 3.5, Y + 0.2)}><tag k="highway" v="motorway_junction"/><tag k="ref" v="26&quot;A"/></node><node id="8" {place(X + 5.5, Y + 0.3)}/><node id="9" {place(X + 3.8, Y + 0.4)}/><node id="13" {place(X + 30, Y + 0.3)}/><node id="14" {place(X + 31, Y + 0.3)}/>'
        ways = "".join('<way id="%d"><nd ref="%d"/><nd ref="%d"/><tag k="highway" v="%s"/><tag k="name" v="Not needed"/>%s</way>' % way for way in [(30, 6, 7, "motorway", ""), (31, 7, 8, "motorway", ""), (32, 7, 9, "motorway_link", '<tag k="destination" v="A &amp; B"/>'), (33, 13, 14, "trunk", "")])
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        root = ElementTree.fromstring(gzip.decompress(self.tile()[1]))
        highways = json.loads(root.find("highways").get("data"))
        self.assertEqual([way[0] for way in highways["ways"]], ["30", "31", "32"])
        self.assertEqual(highways["ways"][2], ["32", ["7", "9"], {"highway": "motorway_link", "destination": "A & B"}])
        self.assertEqual({node[0]: node[3:] for node in highways["nodes"]}, {"6": [], "7": ['26"A'], "8": [], "9": []})
        self.assertIsNone(ElementTree.fromstring(gzip.decompress(self.tile(X, Y + 1)[1])).find("highways"))

    def test_tiles_know_which_side_of_the_coast_they_are_on(self):
        # The coast runs south, and the sea lies on its right side in the west
        nodes = f'<node id="6" {place(X + 1.5, Y - 3)}/><node id="7" {place(X + 1.5, Y + 3)}/>'
        ways = '<way id="30"><nd ref="6"/><nd ref="7"/><tag k="natural" v="coastline"/></way>'
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        self.assertEqual([ElementTree.fromstring(gzip.decompress(self.tile(x)[1])).find("sea") is not None for x in range(X - 2, X + 4)], [True, True, True, True, False, False])

    def test_tiles_know_the_areas_around_them(self):
        # A lake with an island as a relation, a wood as a single way, and a lake with a gap in its outline
        corners = [(-2, -2), (5, -2), (5, 5), (-2, 5), (1.2, 1.2), (3.8, 1.2), (3.8, 3.8), (1.2, 3.8)]
        nodes = "".join(f'<node id="{40 + i}" {place(X + x, Y + y)}/>' for i, (x, y) in enumerate(corners))
        ways = "".join(f'<way id="{id}">{"".join(f'<nd ref="{ref}"/>' for ref in refs)}{tags}</way>' for id, refs, tags in [(30, [40, 41, 42], ""), (31, [42, 43, 40], ""), (32, [44, 45, 46, 47, 44], ""), (33, [40, 41, 42, 43, 40], '<tag k="landuse" v="forest"/><tag k="name" v="Not needed"/>')])
        member = '<member type="way" ref="%d" role="%s"/>'
        relations = f'<relation id="21">{member % (30, "outer")}{member % (31, "outer")}{member % (32, "inner")}<tag k="natural" v="water"/><tag k="type" v="multipolygon"/></relation>'
        relations += f'<relation id="22">{member % (30, "outer")}<tag k="landuse" v="meadow"/><tag k="type" v="multipolygon"/></relation>'
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways, relations))
        areas = lambda x, y: [{tag.get("k"): tag.get("v") for tag in area} for area in ElementTree.fromstring(gzip.decompress(self.tile(X + x, Y + y)[1])).findall("around")]
        # Inside the lake, on its island, on the shore of the island, and outside
        self.assertCountEqual(areas(0, 0), [{"natural": "water"}, {"landuse": "forest"}])
        self.assertEqual([areas(2, 2), areas(1, 1), areas(6, 0)], [[{"landuse": "forest"}], [{"landuse": "forest"}], []])

    def test_tiles_know_the_bridge_towers_nearby(self):
        nodes = "".join(f'<node id="{id}" {place(X + x, Y + y)}/>' for id, x, y in [(6, 3.4, 0.4), (7, 3.6, 0.4), (8, 3.5, 0.7), (9, 9.5, 0.5), (13, 9.6, 0.5)])
        nodes += f'<node id="14" {place(X + 0.5, Y + 0.6)}><tag k="bridge:support" v="pylon"/></node><node id="15" {place(X + 0.5, Y + 0.7)}><tag k="bridge:support" v="pier"/></node>'
        ways = '<way id="30"><nd ref="6"/><nd ref="7"/><nd ref="8"/><nd ref="6"/><tag k="man_made" v="tower"/><tag k="tower:type" v="bridge"/><tag k="height" v="225"/><tag k="name" v="Not needed"/></way><way id="31"><nd ref="9"/><nd ref="13"/><tag k="bridge:support" v="pylon"/></way>'
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        towers = json.loads(ElementTree.fromstring(gzip.decompress(self.tile()[1])).find("towers").get("data"))
        self.assertEqual(sorted((tower[2] for tower in towers), key=len), [{}, {"height": "225"}])
        lat, lon = [float(text.split('"')[1]) for text in place(X + 3.5, Y + 0.5).split()]
        self.assertTrue(any(abs(tower[0] - lat) < 1e-4 and abs(tower[1] - lon) < 1e-4 for tower in towers))

    def ground(self, x, y):
        """Returns the color of the ground in the middle of a tile."""
        status, data = self.get("/ground/14/%d/%d.png" % (x // 4, y // 4))[:2]
        self.assertEqual((status, data[:8]), (200, elevation.PNG))
        chunks, start = {}, 8
        while start < len(data):
            size = int.from_bytes(data[start : start + 4], "big")
            chunks[data[start + 4 : start + 8]] = data[start + 8 : start + 8 + size]
            start += size + 12
        size = int.from_bytes(chunks[b"IHDR"][:4], "big")
        pixel = zlib.decompress(chunks[b"IDAT"])[(size + 1) * ((y % 4 * 2 + 1) * size // 8) + 1 + (x % 4 * 2 + 1) * size // 8]
        return tuple(chunks[b"PLTE"][3 * pixel : 3 * pixel + 3])

    def test_draws_the_ground_from_above(self):
        water, road, land = (60, 122, 158), (88, 88, 90), (102, 122, 71)
        corners = [(X + 2.1, Y + 0.1), (X + 2.9, Y + 0.1), (X + 2.9, Y + 0.9), (X + 2.1, Y + 0.9)]
        nodes = "".join(f'<node id="{30 + i}" {place(*corner)}/>' for i, corner in enumerate(corners))
        nodes += f'<node id="40" {place(X + 0.5, Y + 1.5)}/><node id="41" {place(X + 1.5, Y + 1.5)}/>'
        ways = '<way id="31">' + "".join(f'<nd ref="{id}"/>' for id in (30, 31, 32, 33, 30)) + '<tag k="natural" v="water"/></way><way id="32"><nd ref="40"/><nd ref="41"/><tag k="highway" v="primary"/></way>'
        self.start()
        self.geofabrik.body = make_extract(make_map(nodes, ways))
        self.assertEqual(self.ask("/ground/14/%d/%d.png" % (X // 4, Y // 4))[0], 404)
        self.assertEqual(self.server.maps.regions.waiting, collections.deque())
        self.ask(self.path())
        self.wait_for_regions()
        self.assertEqual([self.ground(X + 2, Y), self.ground(X + 1, Y + 1), self.ground(X, Y + 2)], [water, road, land])

    # -- wide maps

    def start_wide_map(self, **settings):
        """Has a lake with 20 by 20 tiles, a town and an airport."""
        self.start(**settings)
        corners = [(X, Y), (X + 20, Y), (X + 20, Y + 20), (X, Y + 20)]
        nodes = "".join(f'<node id="{30 + i}" {place(*corner)}/>' for i, corner in enumerate(corners))
        nodes += f'<node id="40" {place(X + 0.5, Y + 0.5)}><tag k="place" v="town"/><tag k="name" v="A &quot;B&quot;"/><tag k="population" v="1200"/></node>'
        lines = "".join(f'<nd ref="{id}"/>' for id in (30, 31, 32, 33, 30))
        ways = f'<way id="31">{lines}<tag k="natural" v="water"/></way><way id="32">{lines}<tag k="aeroway" v="aerodrome"/><tag k="iata" v="ABC"/></way>'
        self.geofabrik.body = make_extract(make_map(nodes, ways))

    def wide(self, x, y, zoom=12):
        """Returns the color at the middle of a tile, once the picture is ready."""
        shift = map_server.TILE_ZOOM - zoom
        for _ in range(500):
            status, data, headers = self.ask("/map/%d/%d/%d.png" % (zoom, x >> shift, y >> shift))
            if status != 503:
                break
            time.sleep(0.02)
        if status != 200:
            return status
        self.assertEqual(headers["Content-Type"], "image/png")
        size = int.from_bytes(data[41 - 8:41 - 4], "big")
        rows = zlib.decompress(data[41:41 + size])
        column, row = (int((value % (1 << shift) + 0.5) / (1 << shift) * 512) for value in (x, y))
        return tuple(rows[row * (512 * 3 + 1) + 1 + column * 3:][:3])

    @unittest.skipUnless(shutil.which(DRAWER), "set MAP_DRAWER to the program made from draw_map.cpp")
    def test_draws_wide_maps_around_stored_regions(self):
        self.start_wide_map()
        water, land = (140, 189, 230), (212, 207, 194)
        self.assertEqual(self.wide(X + 5, Y + 5), 404)
        self.assertEqual(self.geofabrik.downloads, [])
        self.assertEqual(self.tile()[0], 200)
        self.wait_for_regions()
        self.assertEqual([self.wide(X + 10, Y + 10), self.wide(X + 10, Y + 10, 8), self.wide(X + 40, Y + 10)], [water, water, land])
        # The extract also covers the neighbors
        self.assertEqual(self.wide(X + 256, Y), land)
        places = json.loads(self.ask("/map/8/%d/%d.json" % (X >> 8, Y >> 8))[1])
        self.assertEqual([place[:3] for place in places], [['A "B"', "town", 1200], ["ABC", "airport", 0]])
        self.assertAlmostEqual(places[0][3], tile_corner(X, Y + 0.5)[1], 4)
        self.assertEqual(self.geofabrik.downloads, ["/west.pbf"])
        self.assertEqual([self.ask(path)[0] for path in ("/map/9/90/184.png", "/map/10/182/369.json", "/map/8/256/1.png")], [404] * 3)

    @unittest.skipUnless(shutil.which(DRAWER), "set MAP_DRAWER to the program made from draw_map.cpp")
    def test_wide_maps_grow_with_new_extracts(self):
        self.start_wide_map()
        middle = tile_corner(NEXT_X + 5, Y)[0]
        self.geofabrik.extracts = [("west", -130, 40, middle, 50), ("east", middle, 40, -110, 50)]
        self.assertEqual(self.tile()[0], 200)
        self.wait_for_regions()
        self.assertNotIsInstance(self.wide(X, Y), int)
        cache, name = self.server.maps.cache, self.server.maps.wide_maps.name((X >> 8, Y >> 8))
        self.assertEqual(json.loads(cache.read(name, "extracts.json")[0]), ["west"])
        self.assertEqual(self.tile(NEXT_X)[0], 200)
        self.wait_for_regions()
        for _ in range(500):
            # The old picture stays until the new one is ready
            self.assertNotIsInstance(self.wide(X, Y), int)
            if json.loads(cache.read(name, "extracts.json")[0]) == ["east", "west"]:
                return
            time.sleep(0.02)
        self.fail("nobody drew the area again")

    @unittest.skipUnless(shutil.which(DRAWER), "set MAP_DRAWER to the program made from draw_map.cpp")
    def test_limits_new_wide_maps(self):
        self.start_wide_map(MAP_NEW_WIDE_MAPS_PER_HOUR=1)
        self.assertEqual(self.tile()[0], 200)
        self.wait_for_regions()
        # The area of the region doesn't count
        self.assertEqual([self.wide(x, Y) == 429 for x in (X, X + 256, X - 256, X)], [False, False, True, False])

    @unittest.skipUnless(shutil.which(DRAWER), "set MAP_DRAWER to the program made from draw_map.cpp")
    def test_new_regions_interrupt_wide_maps(self):
        slow = tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False)
        self.addCleanup(os.unlink, slow.name)
        with slow:
            slow.write("#!/bin/sh\n[ -e %s.done ] && exec %s \"$@\"\nexec sleep 60\n" % (slow.name, shutil.which(DRAWER)))
        os.chmod(slow.name, 0o755)
        self.start_wide_map(MAP_DRAWER=slow.name)
        self.assertEqual(self.tile()[0], 200)
        self.assertEqual(self.ask("/map/8/%d/%d.png" % (X >> 8, Y >> 8))[0], 503)
        self.assertEqual(self.tile(NEXT_X)[0], 200)
        open(slow.name + ".done", "w").close()
        self.addCleanup(os.unlink, slow.name + ".done")
        self.assertEqual(self.tile(NEXT_X + 64)[0], 200)
        self.assertNotIsInstance(self.wide(X, Y), int)

    def test_tells_how_long_a_region_takes(self):
        self.start()
        self.geofabrik.delay = 0.3
        status, data, headers = self.ask(self.path())
        self.assertEqual((status, headers["Content-Type"], headers["Cache-Control"]), (503, "application/json", "no-store"))
        self.assertGreater(json.loads(data)["seconds"], 0)
        time.sleep(0.15)
        self.assertEqual(json.loads(self.ask(self.path())[1])["region"], "West")
        self.assertLessEqual(int(headers["Retry-After"]), 5)
        self.assertEqual(self.tile()[0], 200)

    def test_people_who_ask_together_share_a_region(self):
        self.start()
        self.geofabrik.delay = 0.2
        results = []
        threads = [threading.Thread(target=lambda: results.append(self.tile()[0])) for _ in range(8)]
        [thread.start() for thread in threads]
        [thread.join() for thread in threads]
        self.assertEqual(results, [200] * 8)
        self.assertEqual(len(self.geofabrik.downloads), 1)

    def test_neighboring_regions_share_an_extract(self):
        self.start()
        self.assertEqual([self.tile()[0], self.tile(NEXT_X)[0]], [200, 200])
        self.assertEqual(len(self.geofabrik.downloads), 1)
        self.assertEqual(json.loads(self.ask("/status")[1])["regions"], 2)

    def test_joins_extracts_at_a_border(self):
        self.start()
        middle = tile_corner(X + 1, Y)[0]
        self.geofabrik.extracts = [("west", -130, 40, middle, 50), ("east", middle, 40, -110, 50)]
        self.assertEqual(self.ids(self.tile()[1]), ["node1", "node2", "node3", "relation20", "way10"])
        self.assertEqual(sorted(self.geofabrik.downloads), ["/east.pbf", "/west.pbf"])

    def test_the_open_sea_is_empty(self):
        self.start()
        self.assertEqual([self.ids(self.tile(X + i, 32768)[1]) for i in range(3)], [[], [], []])
        self.assertEqual(self.geofabrik.downloads, [])

    def test_strange_paths_never_reach_geofabrik(self):
        self.start()
        for path in ["/", "/wp-login.php", "/16/1/99999.osm.gz", "/16/70000/1.osm.gz", "/15/1/1.osm.gz", "/16/1/../../x", "/16/-1/1.osm.gz", "/area/x.osm.gz", "/area/20.osm.gz", "/16/1/1.osm.gz/x"]:
            self.assertEqual(self.get(path)[0], 404, path)
        self.assertEqual(self.geofabrik.downloads, [])

    def test_limits_new_regions_but_not_stored_ones(self):
        self.start(MAP_NEW_REGIONS_PER_HOUR=2)
        statuses = [self.tile(X + 64 * i)[0] for i in range(4)]
        self.assertEqual(statuses, [200, 200, 429, 429])
        self.assertGreater(int(self.tile(X + 128)[2]["Retry-After"]), 60)
        self.assertEqual(self.tile(X)[0], 200)

    def test_limits_the_regions_of_a_visitor_on_a_day(self):
        self.start(MAP_VISITOR_REGIONS_PER_DAY=1)
        self.assertEqual([self.tile()[0], self.tile(NEXT_X)[0]], [200, 429])

    def test_shares_extracts_with_other_servers(self):
        with tempfile.TemporaryDirectory() as shared:
            self.start(MAP_EXTRACTS=shared)
            self.assertEqual(self.tile()[0], 200)
            self.assertTrue((map_server.Path(shared) / "west.osm.pbf").exists())
            self.assertFalse((self.server.maps.cache.folder / "extracts").exists())
            url = self.geofabrik.server_address[1]
            other = extracts.ExtractStore(shared, 10**9, 0, 10**9, 3600, "other")
            with other.use("west", "West", "http://127.0.0.1:%d/west.pbf" % url) as (path, _):
                self.assertEqual(path.read_bytes(), self.geofabrik.body)
            self.assertEqual(len(self.geofabrik.downloads), 1)

    def test_cuts_all_blocks_around_a_tile_together(self):
        self.start(MAP_NEW_BLOCKS_PER_HOUR=1)
        # The corner of a block that has neighbors on all sides
        corner = (X // 8 * 8 + 8, Y // 8 * 8 + 8)
        for x, y in [corner, (corner[0] - 1, corner[1] - 1), (corner[0] + 4, corner[1] - 1)]:
            self.assertEqual(self.tile(x, y)[0], 200)
        self.assertEqual(len(self.server.maps.cache.names("block")), 4)

    def test_areas_wait_for_the_region_that_gets_prepared(self):
        self.start()
        self.geofabrik.delay = 0.3
        self.assertEqual(self.ask("/16/%d/%d.osm.gz" % (X, Y))[0], 503)
        status, data, headers = self.ask("/area/20.osm.gz")
        self.assertEqual((status, "seconds" in json.loads(data)), (503, True))
        self.wait_for_regions()
        self.assertEqual((self.ask("/area/20.osm.gz")[0], self.ask("/area/999.osm.gz")[0]), (200, 404))

    def test_limits_new_blocks(self):
        self.start(MAP_NEW_BLOCKS_PER_HOUR=1)
        self.assertEqual([self.tile(X)[0], self.tile(X + 1)[0], self.tile(X + 16)[0]], [200, 200, 429])

    def test_limits_requests_for_each_visitor_behind_a_proxy(self):
        self.start(MAP_REQUESTS_PER_MINUTE=3, MAP_TRUST_PROXY=1)
        # Visitors can write the first addresses themselves
        self.assertEqual([self.ask("/x", X_Forwarded_For="9.9.9.%d, 1.1.1.1" % i)[0] for i in range(4)], [404, 404, 404, 429])
        self.assertEqual(self.ask("/x", X_Forwarded_For="2.2.2.2")[0], 404)
        self.assertEqual([self.ask("/x", X_Forwarded_For="2001:db8::%d" % i)[0] for i in range(4)], [404, 404, 404, 429])

    def test_limits_regions_for_everyone(self):
        self.start(MAP_NEW_REGIONS_PER_DAY=1, MAP_TRUST_PROXY=1)
        self.assertEqual(self.tile(X, X_Forwarded_For="1.1.1.1")[0], 200)
        self.assertEqual(self.tile(NEXT_X, X_Forwarded_For="2.2.2.2")[0], 503)

    def test_removes_the_least_recently_used_maps(self):
        self.start()
        cache = self.server.maps.cache
        cache.max_bytes = 100
        for name in ["block_1", "block_2", "block_3"]:
            cache.write(name, {"x": b"x" * 40})
            cache.read("block_1", "x")
        self.assertEqual(sorted(path.name for path in cache.folder.glob("block_*")), ["block_1", "block_3"])
        with cache.hold(["block_1", "block_3"]):
            self.assertFalse(cache.write("block_4", {"x": b"x" * 40}))
        self.assertFalse(cache.write("block_4", {"x": b"x" * 101}))
        self.assertEqual((sorted(cache.sizes), cache.total), (["block_1", "block_3"], 80))

    def test_places_in_use_stay_longer_than_forgotten_ones(self):
        self.start()
        self.tile()
        cache = self.server.maps.cache
        cache.write("done_forgotten", {"x": b"x"})
        # The next block of a region uses the region
        self.tile(X + 8)
        restarted = map_server.Cache(cache.folder, 10**9, 0)
        for sizes in cache.sizes, restarted.sizes:
            order = list(sizes)
            self.assertLess(order.index("done_forgotten"), order.index("region_%d_%d" % REGION))

    def test_keeps_its_maps_when_others_fill_the_disk(self):
        self.start()
        self.assertEqual(self.tile()[0], 200)
        names = sorted(self.server.maps.cache.sizes)
        self.server.maps.cache.min_free = 1 << 62
        self.assertEqual(self.tile(X + 16)[0], 200)
        self.tile(NEXT_X)
        self.wait_for_regions()
        self.assertIn("no space", json.loads(self.ask(self.path(NEXT_X))[1])["problem"])
        self.assertEqual(sorted(self.server.maps.cache.sizes), names)

    def test_cuts_dense_regions_in_parts(self):
        # This road crosses the middle of the region
        nodes = f'<node id="6" {place(X + 29.5, Y + 0.5)}/><node id="7" {place(X + 32.5, Y + 0.5)}/>'
        body = make_extract(make_map(nodes, '<way id="13"><nd ref="6"/><nd ref="7"/><tag k="highway" v="service"/></way>'))
        tiles = []
        for settings in {}, {"MAP_MAX_NODES": 3}:
            self.start(**settings)
            self.geofabrik.body = body
            tiles.append([self.tile(x)[1] for x in (X, X + 29, X + 32)])
        self.assertEqual(tiles[0], tiles[1])
        folder = self.server.maps.cache.folder / ("region_%d_%d" % REGION)
        self.assertGreater(len(json.loads((folder / "parts.json").read_text())), 1)

    def test_tells_when_a_region_is_too_large(self):
        self.start(MAP_MAX_NODES=1)
        self.tile()
        status, data, headers = self.ask(self.path())
        self.assertEqual((status, "too large" in json.loads(data)["problem"], int(headers["Retry-After"]) > 60), (503, True, True))
        self.start(MAP_MAX_EXTRACT_MB=0)
        self.tile()
        self.assertIn("map of West is too large", json.loads(self.ask(self.path())[1])["problem"])

    def test_refuses_damaged_downloads(self):
        self.start()
        self.geofabrik.digest = "0" * 32
        self.assertEqual(self.tile()[0], 503)
        self.assertEqual(self.server.maps.cache.total, 0)

    def test_old_maps_get_renewed_or_stay_when_geofabrik_is_down(self):
        self.start()
        self.tile()
        self.make_old()
        self.geofabrik.status = 504
        self.assertEqual(self.ids(self.tile(X + 2)[1]), [])
        self.wait_for_regions()
        self.assertEqual(self.tile(X + 2)[0], 200)
        self.make_old()
        self.geofabrik.status, self.geofabrik.body = 200, make_extract(make_map(nodes=f'<node id="6" {place(X + 2.5, Y + 0.5)}><tag k="a" v="b"/></node>'))
        # The old map stays until the new one is ready
        self.assertEqual(self.ids(self.ask(self.path(X + 2))[1]), [])
        self.wait_for_regions()
        self.assertEqual(self.ids(self.tile(X + 2)[1]), ["node6"])
        self.assertEqual(len(self.geofabrik.downloads), 3)

    def test_finds_stored_maps_after_a_restart(self):
        self.start()
        self.tile()
        again = map_server.Cache(self.settings["MAP_CACHE"], 10**9, 0)
        self.assertEqual((again.total, sorted(again.sizes)), (self.server.maps.cache.total, sorted(self.server.maps.cache.sizes)))

    def test_serves_whole_areas(self):
        self.start()
        self.tile()
        for name in ["", "area_20"]:
            # Areas that made room for others get cut again
            self.server.maps.cache.remove([name])
            status, data, headers = self.get("/area/20.osm.gz")
            self.assertEqual((status, headers["Access-Control-Allow-Origin"]), (200, "*"))
            self.assertEqual(self.ids(data), ["node1", "node2", "node4", "node5", "relation20", "way10", "way12"])

    def test_picks_the_fewest_extracts(self):
        features = [make_feature("", *extract) for extract in [("world", -180, -60, 180, 60), ("left", -180, -60, 0, 60), ("right", 0, -60, 180, 60), ("town", 10, 10, 20, 20)]]
        found = geofabrik.Extracts(json.dumps({"features": features}))
        names = lambda *box: sorted(extract.id for extract in found.find(box))
        self.assertEqual([names(12, 12, 13, 13), names(12, -5, 13, 5), names(9, 9, 12, 12)], [["town"], ["left", "right"], ["right"]])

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
        answer = json.loads(self.ask("/tiles/7-1/16/%d/%d/1.json" % (X + 1, Y + 1))[1])
        self.assertEqual((answer["tiles"], answer["preparing"]["seconds"] > 0), ("2" * 9, True))
        self.wait_for_regions()
        # Nobody has to ask again before the server starts
        for _ in range(500):
            if self.server.finished.cache.size(self.server.finished.name(X + 1, Y + 1)):
                break
            time.sleep(0.01)
        self.wait_for_tiles()
        self.assertEqual(self.finished(1), "1" * 9)
        status, data, _ = self.get("/tile/7-1/16/%d/%d.twm.gz" % (X + 1, Y + 1))
        self.assertEqual((status, gzip.decompress(data).split()[:2]), (200, [b"%d" % (X + 1), b"%d" % (Y + 1)]))
        self.assertEqual(self.get("/tile/7-1/16/%d/%d.twm.gz" % (X + 9, Y))[0], 404)
        self.assertEqual(self.get("/tile/8-1/16/%d/%d.twm.gz" % (X + 1, Y + 1))[0], 404)

    def test_tells_which_tiles_get_finished_soon(self):
        self.start_converter(MAP_TILES_PER_HOUR=4)
        self.tile()
        answer = self.finished(1)
        self.assertEqual((len(answer) - answer.count("0"), answer[4] != "0"), (4, True))

    def test_only_offers_tiles_with_a_converter(self):
        self.start()
        self.assertEqual(self.finished(), 404)
        self.start(MAP_GODOT="/bin/false")
        self.assertEqual((self.finished(), self.tile()[0]), (404, 200))
        self.start_converter()
        self.assertEqual(self.finished(format="8-1"), 404)

    def test_limits_the_tiles_of_a_visitor(self):
        self.start_converter(MAP_TILES_PER_HOUR=4)
        self.tile()
        self.finished(1)
        self.wait_for_tiles()
        self.assertEqual(self.finished(1).count("1"), 4)

    def test_gives_up_on_tiles_that_crash_the_converter(self):
        self.start_converter("crash")
        self.tile()
        self.finished()
        self.wait_for_tiles()
        self.assertEqual(self.finished(), "0")
        self.assertEqual((len(self.server.finished.orders), self.tile()[0]), (0, 200))

    def test_old_tiles_stay_when_their_maps_did_not_change(self):
        self.start_converter()
        self.tile()
        self.finished()
        self.wait_for_tiles()
        file = self.server.maps.cache.folder / self.server.finished.name(X + 1, Y + 1) / map_server.FINISHED_FILE
        for change, is_new in [({}, False), ({"nodes": f'<node id="6" {place(X + 30, Y)}><tag k="a" v="b"/></node>'}, False), ({"ways": '<way id="11"><nd ref="1"/><nd ref="2"/></way>'}, True)]:
            self.make_old()
            self.geofabrik.body = make_extract(make_map(**change))
            self.finished()
            self.wait_for_regions()
            file.write_bytes(b"old")
            os.utime(file, (0, 0))
            self.assertEqual(self.finished(), "1")
            self.wait_for_tiles()
            self.assertEqual(file.read_bytes() != b"old", is_new)
            self.assertGreater(file.stat().st_mtime, 0)

    def pictures(self):
        return [path for path in self.geofabrik.downloads if path.startswith("/elevation/")]

    def test_gives_the_converter_elevation_pictures(self):
        self.start_converter(MAP_HILLS=1)
        self.tile()
        self.finished()
        self.wait_for_tiles()
        self.assertEqual(gzip.decompress(self.get("/tile/7-1/16/%d/%d.twm.gz" % (X + 1, Y + 1))[1]).split()[3:], [b"10", b"True"])
        self.assertEqual((len(self.pictures()), len(set(self.pictures()))), (10, 10))
        self.finished(1)
        self.wait_for_tiles()
        self.assertEqual(self.finished(1), "1" * 9)
        self.assertEqual(len(self.pictures()), len(set(self.pictures())))

    def test_flat_tiles_need_no_pictures(self):
        self.start_converter()
        self.tile()
        self.finished()
        self.wait_for_tiles()
        self.assertEqual((self.finished(), self.pictures(), self.get("/elevation/14/5/6.png")[0]), ("1", [], 404))

    def test_downloads_elevation_pictures_once(self):
        self.start_converter(MAP_HILLS=1, MAP_NEW_PICTURES_PER_HOUR=3)
        for _ in range(2):
            status, data, headers = self.get("/elevation/14/5/7.png")
            self.assertEqual((status, data, headers["Content-Type"]), (200, elevation.PNG + b"heights", "image/png"))
        self.assertEqual(self.pictures(), ["/elevation/14/5/7.png"])
        self.assertEqual(self.get("/elevation/14/99999/7.png")[0], 404)
        self.geofabrik.picture = 403, b""
        self.assertEqual([self.get("/elevation/14/5/8.png")[0] for _ in range(2)], [404, 404])
        self.assertEqual(len(self.pictures()), 2)
        self.geofabrik.picture = 200, elevation.PNG
        self.assertEqual([self.get("/elevation/14/%d/9.png" % x)[0] for x in range(2)], [200, 429])

    def test_tiles_wait_while_elevation_pictures_are_unavailable(self):
        self.start_converter(MAP_HILLS=1)
        self.tile()
        self.geofabrik.picture = 200, b"<html>"
        self.finished()
        self.wait_for_tiles()
        self.assertEqual((self.server.maps.cache.size(self.server.finished.name(X + 1, Y + 1)), len(self.pictures())), (0, 1))
        self.geofabrik.picture = 200, elevation.PNG
        self.server.maps.pictures.retry_at = 0
        self.finished()
        self.wait_for_tiles()
        self.assertEqual(self.finished(), "1")

    def test_removes_tiles_of_other_versions(self):
        self.start_converter()
        cache = self.server.maps.cache
        for name in ["done_6-1_1_1", "done_7-1_1_1", "block_1_1"]:
            cache.write(name, {"x": b"x"})
        cache.keep_only("done_", "done_7-1_")
        self.assertEqual(sorted(cache.sizes), ["block_1_1", "done_7-1_1_1"])


if __name__ == "__main__":
    unittest.main()
