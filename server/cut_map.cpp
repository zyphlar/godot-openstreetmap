// Cuts regions out of Geofabrik extracts, and tiles for the game out of regions
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

#include <osmium/handler.hpp>
#include <osmium/io/pbf_input.hpp>
#include <osmium/io/pbf_output.hpp>
#include <osmium/osm.hpp>
#include <osmium/visitor.hpp>
#include <zlib.h>

using osmium::item_type;

constexpr int TILE_ZOOM = 16;
// Tells the server that the region has more nodes than allowed
constexpr int TOO_MUCH = 3;
// Relations with these tags may be ground or water, and the game asks for their complete outline
constexpr const char* AREA_KEYS[] = {"natural", "water", "waterway", "landuse", "leisure", "amenity", "golf"};
// What the game reads of an area that a tile lies in the middle of
constexpr const char* AROUND_TAGS[] = {"natural", "water", "waterway", "landuse", "leisure", "amenity", "golf", "surface", "sport", "tunnel", "covered", "indoor", "location", "building", "building:part"};

// Advance signs belong to exits up to this many tiles away, which is a mile and some room to spare at a latitude of 60 degrees
constexpr int HIGHWAY_REACH = 6;
constexpr double HIGHWAY_METERS = 2200;
constexpr const char* HIGHWAYS[] = {"motorway", "motorway_link", "trunk", "trunk_link"};
// Tunnels up to this many tiles across belong completely to every tile they pass through, and the game leaves out longer ones
constexpr double TUNNEL_TILES = 3;
constexpr const char* TUNNEL_ROADS[] = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street", "road", "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"};
// The tags that signs need
constexpr const char* HIGHWAY_TAGS[] = {"highway", "oneway", "junction:ref", "maxspeed", "turn:lanes", "destination", "destination:ref", "destination:ref:to", "destination:street", "destination:lanes", "destination:ref:lanes", "destination:ref:to:lanes", "destination:street:lanes", "destination:symbol", "destination:symbol:lanes"};

// Bridges need to know their towers from this many tiles away, and what the game reads of them
constexpr int TOWER_REACH = HIGHWAY_REACH;
constexpr const char* TOWER_TAGS[] = {"height", "building", "building:part", "building:colour", "colour"};

// Pictures of the ground cover as much as the elevation pictures, and the game shows them far away
constexpr int PICTURE_ZOOM = 14;
constexpr int PICTURE_TILES = 1 << (TILE_ZOOM - PICTURE_ZOOM);
constexpr int PICTURE_PIXELS = 512;
// Later ones cover the earlier ones
// Looks like water, and horizon.gd finds the sea by this color
enum Ground : uint8_t { LAND, FIELD, SAND, GRASS, WOOD, PAVED, WATER, SMALL_ROAD, ROAD, ROOF, DARK_ROOF, RED_ROOF, SEA, GROUND_COUNT };
constexpr uint8_t GROUND_COLORS[GROUND_COUNT][3] = {{102, 122, 71}, {139, 134, 84}, {190, 176, 132}, {92, 128, 60}, {52, 78, 40}, {120, 120, 116}, {60, 122, 158}, {128, 126, 122}, {88, 88, 90}, {158, 154, 148}, {112, 108, 106}, {138, 104, 90}, {60, 122, 159}};

struct TooMuch {};

// A sorted list of ids, which takes additions first and lookups after sort()
class Ids {
    std::vector<int64_t> ids;

public:
    void add(int64_t id) {
        ids.push_back(id);
    }

    void sort() {
        std::sort(ids.begin(), ids.end());
        ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
    }

    bool has(int64_t id) const {
        return std::binary_search(ids.begin(), ids.end(), id);
    }

    size_t size() const {
        return ids.size();
    }

    const std::vector<int64_t>& list() const {
        return ids;
    }
};

bool has_area_key(const osmium::OSMObject& object) {
    return std::any_of(std::begin(AREA_KEYS), std::end(AREA_KEYS), [&](const char* key) { return object.tags().has_key(key); });
}

bool is_area(const osmium::Relation& relation) {
    return !std::strcmp(relation.tags().get_value_by_key("type", ""), "multipolygon") && has_area_key(relation);
}

bool is_highway(const osmium::OSMObject& way) {
    const char* value = way.tags().get_value_by_key("highway", "");
    return std::any_of(std::begin(HIGHWAYS), std::end(HIGHWAYS), [&](const char* highway) { return !std::strcmp(value, highway); });
}

bool is_road_tunnel(const osmium::OSMObject& way) {
    const char* value = way.tags().get_value_by_key("highway", "");
    return way.tags().has_tag("tunnel", "yes") && std::any_of(std::begin(TUNNEL_ROADS), std::end(TUNNEL_ROADS), [&](const char* highway) { return !std::strcmp(value, highway); });
}

// Finds the towers that carry the cables of a bridge
bool is_bridge_tower(const osmium::OSMObject& object) {
    const std::string support = object.tags().get_value_by_key("bridge:support", ""), type = object.tags().get_value_by_key("tower:type", "");
    return support == "pylon" || support == "tower" || (object.tags().has_tag("man_made", "tower") && (!support.empty() || type == "bridge" || type == "suspension"));
}

// -- regions ------------------------------------------------------------------

struct Selection {
    osmium::Box box;
    size_t max_nodes;
    Ids nodes, way_nodes, ways, member_ways, relations, areas;
};

// Extracts list nodes before ways and ways before relations, which this handler needs
struct Select : osmium::handler::Handler {
    Selection& s;
    item_type previous = item_type::node;

    explicit Select(Selection& selection) : s(selection) {}

    void finish_until(item_type type) {
        if (previous == item_type::node && type != previous) {
            s.nodes.sort();
        }
        if (previous != item_type::relation && type == item_type::relation) {
            s.ways.sort();
        }
        previous = type;
    }

    void node(const osmium::Node& node) {
        if (node.location().valid() && s.box.contains(node.location())) {
            s.nodes.add(node.id());
            if (s.nodes.size() > s.max_nodes) {
                throw TooMuch{};
            }
        }
    }

    void way(const osmium::Way& way) {
        finish_until(item_type::way);
        if (std::any_of(way.nodes().begin(), way.nodes().end(), [&](const auto& ref) { return s.nodes.has(ref.ref()); })) {
            s.ways.add(way.id());
            for (const auto& ref : way.nodes()) {
                s.way_nodes.add(ref.ref());
            }
        }
    }

    // The game only reads multipolygons
    void relation(const osmium::Relation& relation) {
        finish_until(item_type::relation);
        const auto& members = relation.members();
        if (std::strcmp(relation.tags().get_value_by_key("type", ""), "multipolygon") || std::none_of(members.begin(), members.end(), [&](const auto& member) { return member.type() == item_type::way && s.ways.has(member.ref()); })) {
            return;
        }
        s.relations.add(relation.id());
        if (is_area(relation)) {
            s.areas.add(relation.id());
            for (const auto& member : members) {
                if (member.type() == item_type::way && !s.ways.has(member.ref())) {
                    s.member_ways.add(member.ref());
                }
            }
        }
    }
};

void cut_region(const osmium::Box& box, size_t max_nodes, const std::string& output, const std::string& extract) {
    const osmium::io::File input{extract};
    Selection s;
    s.box = box;
    s.max_nodes = max_nodes;
    {
        Select select{s};
        osmium::io::Reader reader{input, osmium::io::read_meta::no};
        osmium::apply(reader, select);
        reader.close();
        select.finish_until(item_type::relation);
    }
    s.member_ways.sort();
    s.relations.sort();
    if (s.member_ways.size() > 0) {
        osmium::io::Reader reader{input, osmium::osm_entity_bits::way, osmium::io::read_meta::no};
        while (const auto buffer = reader.read()) {
            for (const auto& way : buffer.select<osmium::Way>()) {
                if (s.member_ways.has(way.id())) {
                    for (const auto& ref : way.nodes()) {
                        s.way_nodes.add(ref.ref());
                    }
                }
            }
        }
        reader.close();
    }
    s.way_nodes.sort();

    osmium::io::Reader reader{input, osmium::io::read_meta::no};
    osmium::io::Header header = reader.header();
    osmium::io::Writer writer{osmium::io::File{output, "pbf,add_metadata=false"}, header, osmium::io::overwrite::allow};
    while (const auto buffer = reader.read()) {
        for (const auto& object : buffer.select<osmium::OSMObject>()) {
            const auto id = object.id();
            const bool is_wanted = object.type() == item_type::node ? s.nodes.has(id) || s.way_nodes.has(id)
                : object.type() == item_type::way                    ? s.ways.has(id) || s.member_ways.has(id)
                                                                     : s.relations.has(id);
            if (is_wanted) {
                writer(object);
            }
        }
    }
    writer.close();
    reader.close();
    s.areas.sort();
    std::ofstream list{output + ".areas"};
    for (const auto id : s.areas.list()) {
        list << id << '\n';
    }
}

// -- tiles --------------------------------------------------------------------

using Tile = std::pair<int, int>;

struct Tiles {
    int x, y, width, height;
};

struct Point {
    double x, y;
};

Point position(const osmium::Location& location) {
    const double n = 1 << TILE_ZOOM;
    return {n * (location.lon() / 360 + 0.5), n * (1 - std::asinh(std::tan(location.lat() * M_PI / 180)) / M_PI) * 0.5};
}

const char* tag(const osmium::OSMObject& object, const char* key) {
    return object.tags().get_value_by_key(key, "");
}

bool is_any(const char* value, std::initializer_list<const char*> list) {
    return std::any_of(list.begin(), list.end(), [&](const char* other) { return !std::strcmp(value, other); });
}

// Returns LAND for areas that look like everything around them
Ground area_ground(const osmium::OSMObject& object) {
    if (is_any(tag(object, "location"), {"underground"}) || is_any(tag(object, "tunnel"), {"yes", "culvert"})) {
        return LAND;
    }
    const char* building = tag(object, "building");
    if (*building && std::strcmp(building, "no")) {
        return std::array{ROOF, DARK_ROOF, DARK_ROOF, RED_ROOF}[object.id() % 4];
    }
    const char *natural = tag(object, "natural"), *landuse = tag(object, "landuse"), *leisure = tag(object, "leisure"), *amenity = tag(object, "amenity");
    if (is_any(natural, {"water", "bay"}) || is_any(tag(object, "waterway"), {"riverbank", "dock"}) || is_any(landuse, {"reservoir", "basin"}) || is_any(leisure, {"swimming_pool"})) {
        return WATER;
    }
    if (is_any(natural, {"wood", "scrub"}) || is_any(landuse, {"forest"})) {
        return WOOD;
    }
    if (is_any(natural, {"beach", "sand", "bare_rock", "scree", "shingle"}) || is_any(landuse, {"quarry"})) {
        return SAND;
    }
    if (is_any(landuse, {"farmland", "orchard", "vineyard"})) {
        return FIELD;
    }
    if (is_any(natural, {"grassland", "wetland"}) || is_any(landuse, {"grass", "meadow", "recreation_ground", "cemetery", "village_green"}) || is_any(leisure, {"park", "garden", "golf_course", "pitch"})) {
        return GRASS;
    }
    return is_any(amenity, {"parking"}) || is_any(tag(object, "aeroway"), {"apron"}) ? PAVED : LAND;
}

// Returns the width of a road in meters, or 0 for ways that nobody sees from far away
double road_width(const osmium::Way& way) {
    static const std::map<std::string, double> widths{{"motorway", 14}, {"trunk", 13}, {"primary", 13}, {"secondary", 12}, {"tertiary", 10}, {"residential", 8}, {"unclassified", 7}, {"living_street", 7}, {"motorway_link", 7}, {"trunk_link", 7}, {"primary_link", 7}, {"service", 4}};
    if (is_any(tag(way, "tunnel"), {"yes", "building_passage"})) {
        return 0;
    }
    const char* aeroway = tag(way, "aeroway");
    if (is_any(aeroway, {"runway", "taxiway"}) && !way.is_closed()) {
        return std::strcmp(aeroway, "runway") ? 18 : 45;
    }
    if (is_any(tag(way, "railway"), {"rail", "light_rail"})) {
        return 4;
    }
    const auto found = widths.find(tag(way, "highway"));
    return found == widths.end() || is_any(tag(way, "area"), {"yes"}) ? 0 : found->second;
}

using Lines = std::vector<std::pair<Point, Point>>;

// A square of ground, with points in tiles
class Picture {
    int left, top;
    std::vector<uint8_t> pixels = std::vector<uint8_t>(PICTURE_PIXELS * PICTURE_PIXELS, LAND);
    static constexpr double SCALE = double(PICTURE_PIXELS) / PICTURE_TILES;

    void set(int x, int y, Ground ground) {
        auto& pixel = pixels[y * PICTURE_PIXELS + x];
        pixel = std::max(pixel, static_cast<uint8_t>(ground));
    }

    void fill_row(int y, double from, double to, Ground ground) {
        const int end = std::min<double>(PICTURE_PIXELS, std::ceil(to - 0.5));
        for (int x = std::max(0.0, std::ceil(from - 0.5)); x < end; x++) {
            set(x, y, ground);
        }
    }

    static void add_big_endian(std::string& out, uint32_t value) {
        for (int shift = 24; shift >= 0; shift -= 8) {
            out += static_cast<char>(value >> shift);
        }
    }

    static void add_chunk(std::string& out, const std::string& content) {
        add_big_endian(out, content.size() - 4);
        out += content;
        add_big_endian(out, crc32(0, reinterpret_cast<const Bytef*>(content.data()), content.size()));
    }

public:
    // Places are tiles of the zoom level of the pictures
    Picture(int x, int y) : left(x * PICTURE_TILES), top(y * PICTURE_TILES) {}

    void fill(const Lines& lines, Ground ground) {
        static std::vector<std::vector<double>> rows{PICTURE_PIXELS};
        int first = PICTURE_PIXELS, last = -1;
        for (const auto& [a, b] : lines) {
            const double ay = (a.y - top) * SCALE, by = (b.y - top) * SCALE;
            const int end = std::min<double>(PICTURE_PIXELS, std::ceil(std::max(ay, by) - 0.5));
            for (int y = std::max(0.0, std::ceil(std::min(ay, by) - 0.5)); y < end; y++) {
                first = std::min(first, y);
                last = std::max(last, y);
                rows[y].push_back(((a.x - left) + (y + 0.5 - ay) / (by - ay) * (b.x - a.x)) * SCALE);
            }
        }
        for (int y = first; y <= last; y++) {
            auto& crossings = rows[y];
            std::sort(crossings.begin(), crossings.end());
            for (size_t i = 0; i + 1 < crossings.size(); i += 2) {
                fill_row(y, crossings[i], crossings[i + 1], ground);
            }
            crossings.clear();
        }
    }

    // The width is in tiles
    void draw_line(const Lines& lines, double width, Ground ground) {
        const double reach = std::max(0.6, 0.5 * width * SCALE);
        for (const auto& [a, b] : lines) {
            const double ax = (a.x - left) * SCALE, ay = (a.y - top) * SCALE, dx = (b.x - a.x) * SCALE, dy = (b.y - a.y) * SCALE, length = dx * dx + dy * dy;
            const int bottom = std::min<double>(PICTURE_PIXELS - 1, std::max(ay, ay + dy) + reach), right = std::min<double>(PICTURE_PIXELS - 1, std::max(ax, ax + dx) + reach);
            for (int y = std::max(0.0, std::min(ay, ay + dy) - reach); y <= bottom; y++) {
                for (int x = std::max(0.0, std::min(ax, ax + dx) - reach); x <= right; x++) {
                    const double px = x + 0.5 - ax, py = y + 0.5 - ay, along = length > 0 ? std::clamp((px * dx + py * dy) / length, 0.0, 1.0) : 0;
                    if (std::hypot(px - along * dx, py - along * dy) <= reach) {
                        set(x, y, ground);
                    }
                }
            }
        }
    }

    // Asks once for each part of a row between two coastlines
    template <typename Function>
    void fill_sea(const Lines& coast, Function&& is_sea) {
        for (int y = 0; y < PICTURE_PIXELS; y++) {
            const double place = top + (y + 0.5) / SCALE;
            std::vector<double> borders{0, PICTURE_PIXELS};
            for (const auto& [a, b] : coast) {
                if ((a.y > place) != (b.y > place)) {
                    const double x = (a.x + (place - a.y) / (b.y - a.y) * (b.x - a.x) - left) * SCALE;
                    if (x > 0 && x < PICTURE_PIXELS) {
                        borders.push_back(x);
                    }
                }
            }
            std::sort(borders.begin(), borders.end());
            for (size_t i = 0; i + 1 < borders.size(); i++) {
                if (borders[i + 1] - borders[i] > 0.01 && is_sea({left + 0.5 * (borders[i] + borders[i + 1]) / SCALE, place})) {
                    fill_row(y, borders[i], borders[i + 1], SEA);
                }
            }
        }
    }

    void write(const std::string& path) const {
        std::string rows;
        for (int y = 0; y < PICTURE_PIXELS; y++) {
            rows += '\0';
            rows.append(pixels.begin() + y * PICTURE_PIXELS, pixels.begin() + (y + 1) * PICTURE_PIXELS);
        }
        uLongf size = compressBound(rows.size());
        std::string packed(size, '\0');
        if (compress2(reinterpret_cast<Bytef*>(packed.data()), &size, reinterpret_cast<const Bytef*>(rows.data()), rows.size(), 6) != Z_OK) {
            throw std::runtime_error{"can't pack " + path};
        }
        packed.resize(size);
        std::string out = "\x89PNG\r\n\x1a\n", header = "IHDR";
        add_big_endian(header, PICTURE_PIXELS);
        add_big_endian(header, PICTURE_PIXELS);
        // One byte for each pixel, which is a number in the palette
        header += std::string{"\x08\x03\x00\x00\x00", 5};
        add_chunk(out, header);
        add_chunk(out, "PLTE" + std::string{reinterpret_cast<const char*>(GROUND_COLORS), sizeof GROUND_COLORS});
        add_chunk(out, "IDAT" + packed);
        add_chunk(out, "IEND");
        std::ofstream file{path, std::ios::binary};
        if (!file.write(out.data(), out.size()) || !file.flush()) {
            throw std::runtime_error{"can't write " + path};
        }
    }
};

// Neighboring extracts repeat objects at their border, and the first copy of each counts
struct Store {
    osmium::memory::Buffer buffer{1 << 20, osmium::memory::Buffer::auto_grow::yes};
    std::unordered_map<int64_t, size_t> offsets;

    bool add(const osmium::OSMObject& object) {
        if (!offsets.emplace(object.id(), buffer.committed()).second) {
            return false;
        }
        buffer.add_item(object);
        buffer.commit();
        return true;
    }

    template <typename T>
    const T* find(int64_t id) const {
        const auto found = offsets.find(id);
        return found == offsets.end() ? nullptr : &buffer.get<T>(found->second);
    }
};

class Map {
    std::vector<std::string> parts;
    // Grows without copying, because dense cities fill hundreds of megabytes
    std::deque<std::pair<int64_t, osmium::Location>> locations;
    Store tagged_nodes, ways, relations, highway_ways, tunnel_ways;
    // Highways also come from outside of the wanted tiles, each with the box around it in tiles
    struct Highway {
        int64_t id;
        double left, top, right, bottom;
    };
    std::vector<Highway> highways;
    // Road tunnels with the tiles they pass through, and those that the game gets completely
    std::map<int64_t, std::set<Tile>> tunnels;
    std::set<int64_t> complete_tunnels;
    // Towers of bridges, each with its place in tiles and as JSON
    std::vector<std::pair<Point, std::string>> towers;
    // The sea lies on the right of these lines
    std::vector<std::pair<Point, Point>> coast;

    // The outline of a lake, wood or other area, which tiles in the middle of it don't know from their own ways
    struct Outline {
        std::string tags;
        Ground ground = LAND;
        Lines lines;
        // Nodes where a way starts or ends without another one, which only broken outlines keep
        std::set<int64_t> open_ends;
        size_t missing = 0;
        std::set<Tile> touched;
        double left = HUGE_VAL, top = HUGE_VAL, right = -HUGE_VAL, bottom = -HUGE_VAL;

        void add_end(int64_t node) {
            if (!open_ends.insert(node).second) {
                open_ends.erase(node);
            }
        }

        bool contains(const Point& point) const {
            bool result = false;
            for (const auto& [a, b] : lines) {
                if ((a.y > point.y) != (b.y > point.y) && point.x < a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x)) {
                    result = !result;
                }
            }
            return result;
        }
    };
    std::vector<Outline> outlines;
    std::unordered_map<int64_t, std::vector<size_t>> outlines_of_way;

    template <typename Function>
    void read(osmium::osm_entity_bits::type type, Function&& function) const {
        for (const auto& part : parts) {
            osmium::io::Reader reader{osmium::io::File{part}, type, osmium::io::read_meta::no};
            while (const auto buffer = reader.read()) {
                for (const auto& object : buffer.select<osmium::OSMObject>()) {
                    function(object);
                }
            }
            reader.close();
        }
    }

    const osmium::Location* find_location(int64_t id) const {
        const auto found = std::lower_bound(locations.begin(), locations.end(), id, [](const auto& entry, int64_t value) { return entry.first < value; });
        return found != locations.end() && found->first == id ? &found->second : nullptr;
    }

    // The tags of nodes outside of the wanted tiles get left out to save memory
    void read_nodes(const Tiles& wanted) {
        read(osmium::osm_entity_bits::node, [&](const osmium::OSMObject& object) {
            const auto& node = static_cast<const osmium::Node&>(object);
            locations.emplace_back(node.id(), node.location());
            if (!node.tags().empty()) {
                const Point point = position(node.location());
                if (is_bridge_tower(node)) {
                    add_tower(node, node.location(), wanted);
                }
                const int margin = std::strcmp(node.tags().get_value_by_key("highway", ""), "motorway_junction") ? 1 : HIGHWAY_REACH;
                if (point.x > wanted.x - margin && point.y > wanted.y - margin && point.x < wanted.x + wanted.width + margin && point.y < wanted.y + wanted.height + margin) {
                    tagged_nodes.add(node);
                }
            }
        });
        if (parts.size() > 1) {
            std::stable_sort(locations.begin(), locations.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
            locations.erase(std::unique(locations.begin(), locations.end(), [](const auto& a, const auto& b) { return a.first == b.first; }), locations.end());
        }
    }

    // Tiles next to a diagonal line don't matter
    static void add_segment(const Point& a, const Point& b, const Tiles& wanted, std::set<Tile>& result) {
        if (std::max(a.x, b.x) < wanted.x - 1 || std::max(a.y, b.y) < wanted.y - 1 || std::min(a.x, b.x) > wanted.x + wanted.width + 1 || std::min(a.y, b.y) > wanted.y + wanted.height + 1) {
            return;
        }
        const int steps = std::max(1, static_cast<int>(std::ceil(4 * std::max(std::abs(b.x - a.x), std::abs(b.y - a.y)))));
        for (int i = 0; i < steps; i++) {
            const Point p{a.x + (b.x - a.x) * i / steps, a.y + (b.y - a.y) * i / steps}, q{a.x + (b.x - a.x) * (i + 1) / steps, a.y + (b.y - a.y) * (i + 1) / steps};
            for (int x = std::floor(std::min(p.x, q.x)); x <= std::floor(std::max(p.x, q.x)); x++) {
                for (int y = std::floor(std::min(p.y, q.y)); y <= std::floor(std::max(p.y, q.y)); y++) {
                    if (x >= wanted.x && y >= wanted.y && x < wanted.x + wanted.width && y < wanted.y + wanted.height) {
                        result.emplace(x, y);
                    }
                }
            }
        }
    }

    std::set<Tile> find_tiles(const osmium::Way& way, const Tiles& wanted) const {
        std::vector<Point> points;
        for (const auto& ref : way.nodes()) {
            if (const auto* location = find_location(ref.ref())) {
                points.push_back(position(*location));
            }
        }
        std::set<Tile> result;
        for (size_t i = 0; i < points.size(); i++) {
            add_segment(points[i], points[std::min(i + 1, points.size() - 1)], wanted, result);
        }
        return result;
    }

    void add_highway(const osmium::Way& way, const Tiles& wanted) {
        Highway highway{way.id(), HUGE_VAL, HUGE_VAL, -HUGE_VAL, -HUGE_VAL};
        for (const auto& ref : way.nodes()) {
            if (const auto* location = find_location(ref.ref())) {
                const Point point = position(*location);
                highway.left = std::min(highway.left, point.x);
                highway.top = std::min(highway.top, point.y);
                highway.right = std::max(highway.right, point.x);
                highway.bottom = std::max(highway.bottom, point.y);
            }
        }
        if (highway.right > wanted.x - HIGHWAY_REACH && highway.bottom > wanted.y - HIGHWAY_REACH && highway.left < wanted.x + wanted.width + HIGHWAY_REACH && highway.top < wanted.y + wanted.height + HIGHWAY_REACH) {
            highway_ways.add(way);
            highways.push_back(highway);
        }
    }

    // Joins tunnels that touch each other, and returns the ways that every tile below one of them needs
    std::map<Tile, std::set<int64_t>> join_tunnels() {
        std::map<int64_t, std::vector<int64_t>> ways_of_node;
        for (const auto& tunnel : tunnels) {
            for (const auto& ref : tunnel_ways.find<osmium::Way>(tunnel.first)->nodes()) {
                ways_of_node[ref.ref()].push_back(tunnel.first);
            }
        }
        std::map<Tile, std::set<int64_t>> result;
        std::set<int64_t> known;
        for (const auto& tunnel : tunnels) {
            if (!known.insert(tunnel.first).second) {
                continue;
            }
            std::vector<int64_t> chain{tunnel.first};
            std::set<Tile> touched;
            double left = HUGE_VAL, top = HUGE_VAL, right = -HUGE_VAL, bottom = -HUGE_VAL;
            bool is_complete = true;
            for (size_t i = 0; i < chain.size(); i++) {
                const auto& tiles = tunnels.at(chain[i]);
                touched.insert(tiles.begin(), tiles.end());
                for (const auto& ref : tunnel_ways.find<osmium::Way>(chain[i])->nodes()) {
                    if (const auto* location = find_location(ref.ref())) {
                        const Point point = position(*location);
                        left = std::min(left, point.x);
                        top = std::min(top, point.y);
                        right = std::max(right, point.x);
                        bottom = std::max(bottom, point.y);
                    } else {
                        is_complete = false;
                    }
                    for (const auto other : ways_of_node[ref.ref()]) {
                        if (known.insert(other).second) {
                            chain.push_back(other);
                        }
                    }
                }
            }
            if (is_complete && std::hypot(right - left, bottom - top) < TUNNEL_TILES) {
                complete_tunnels.insert(chain.begin(), chain.end());
                for (const auto& tile : touched) {
                    result[tile].insert(chain.begin(), chain.end());
                }
            }
        }
        return result;
    }

    void add_tower(const osmium::OSMObject& object, const osmium::Location& location, const Tiles& wanted) {
        const Point point = position(location);
        if (point.x < wanted.x - TOWER_REACH || point.y < wanted.y - TOWER_REACH || point.x > wanted.x + wanted.width + TOWER_REACH || point.y > wanted.y + wanted.height + TOWER_REACH) {
            return;
        }
        char text[80];
        std::snprintf(text, sizeof text, "[%.7f,%.7f,", location.lat(), location.lon());
        std::string out = text;
        add_json_tags(out, object, TOWER_TAGS);
        towers.emplace_back(point, out + "]");
    }

    void add_tower(const osmium::Way& way, const Tiles& wanted) {
        double lon = 0, lat = 0;
        int count = 0;
        for (size_t i = way.is_closed() ? 1 : 0; i < way.nodes().size(); i++) {
            if (const auto* location = find_location(way.nodes()[i].ref())) {
                lon += location->lon();
                lat += location->lat();
                count++;
            }
        }
        if (count > 0) {
            add_tower(way, osmium::Location{lon / count, lat / count}, wanted);
        }
    }

    void add_coast(const osmium::Way& way) {
        const osmium::Location* last = nullptr;
        for (const auto& ref : way.nodes()) {
            const auto* location = find_location(ref.ref());
            if (last && location) {
                coast.emplace_back(position(*last), position(*location));
            }
            last = location;
        }
    }

    void add_line(Outline& outline, const osmium::Way& way, const std::set<Tile>& touched) const {
        const osmium::Location* last = nullptr;
        for (const auto& ref : way.nodes()) {
            const auto* location = find_location(ref.ref());
            if (!location) {
                outline.missing++;
                continue;
            }
            const Point point = position(*location);
            outline.left = std::min(outline.left, point.x);
            outline.top = std::min(outline.top, point.y);
            outline.right = std::max(outline.right, point.x);
            outline.bottom = std::max(outline.bottom, point.y);
            if (last) {
                outline.lines.emplace_back(position(*last), point);
            }
            last = location;
        }
        if (!way.nodes().empty()) {
            outline.add_end(way.nodes().front().ref());
            outline.add_end(way.nodes().back().ref());
        }
        outline.touched.insert(touched.begin(), touched.end());
    }

    // Relations come after the ways in every file, and their outlines need to know their ways first
    void find_outlines() {
        std::set<int64_t> known;
        read(osmium::osm_entity_bits::relation, [&](const osmium::OSMObject& object) {
            const auto& relation = static_cast<const osmium::Relation&>(object);
            if (!is_area(relation) || !known.insert(relation.id()).second) {
                return;
            }
            Outline outline;
            outline.tags = describe_area(relation);
            outline.ground = area_ground(relation);
            for (const auto& member : relation.members()) {
                if (member.type() == item_type::way) {
                    outline.missing++;
                    outlines_of_way[member.ref()].push_back(outlines.size());
                }
            }
            outlines.push_back(std::move(outline));
        });
    }

    void add_outline(const osmium::Way& way, const std::set<Tile>& touched) {
        const auto found = outlines_of_way.find(way.id());
        if (found != outlines_of_way.end()) {
            for (const auto index : found->second) {
                outlines[index].missing--;
                add_line(outlines[index], way, touched);
            }
        }
        if (way.is_closed() && way.nodes().size() > 3 && has_area_key(way)) {
            Outline outline;
            add_line(outline, way, touched);
            // Smaller ones have no tile in their middle
            if (outline.right - outline.left > 1 && outline.bottom - outline.top > 1) {
                outline.tags = describe_area(way);
                outline.ground = area_ground(way);
                outlines.push_back(std::move(outline));
            }
        }
    }

    static std::string describe_area(const osmium::OSMObject& object) {
        std::string out = "<around>";
        for (const char* key : AROUND_TAGS) {
            if (const char* value = object.tags().get_value_by_key(key)) {
                out += std::string{"<tag k=\""} + key + "\" v=\"";
                add_text(out, value);
                out += "\"/>";
            }
        }
        return out + "</around>";
    }

    // Looks in four directions for the closest coastline, and places far away from any are land
    bool is_sea(const Point& point) const {
        double closest = HUGE_VAL;
        bool result = false;
        const auto look = [&](double distance, bool is_wet) {
            if (std::abs(distance) < closest) {
                closest = std::abs(distance);
                result = is_wet;
            }
        };
        for (const auto& [a, b] : coast) {
            if ((a.y > point.y) != (b.y > point.y)) {
                const double distance = a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x) - point.x;
                look(distance, (b.y > a.y) == (distance > 0));
            }
            if ((a.x > point.x) != (b.x > point.x)) {
                const double distance = a.y + (point.x - a.x) / (b.x - a.x) * (b.y - a.y) - point.y;
                look(distance, (b.x < a.x) == (distance > 0));
            }
        }
        return result;
    }

    // Tells what a tile can't find out from its own ways, which are the towers around it, the areas that it's in the middle of, and whether its northwestern corner is in the sea
    std::string describe_surroundings(const Tile& tile) const {
        std::string list;
        for (const auto& [point, text] : towers) {
            if (point.x > tile.first - TOWER_REACH && point.y > tile.second - TOWER_REACH && point.x < tile.first + 1 + TOWER_REACH && point.y < tile.second + 1 + TOWER_REACH) {
                list += (list.empty() ? "" : ",") + text;
            }
        }
        std::string out;
        if (!list.empty()) {
            out += "<towers data=\"";
            add_text(out, ("[" + list + "]").c_str());
            out += "\"/>";
        }
        for (const auto& outline : outlines) {
            if (outline.missing == 0 && outline.open_ends.empty() && outline.left < tile.first && outline.top < tile.second && outline.right > tile.first + 1 && outline.bottom > tile.second + 1 && !outline.touched.count(tile) && outline.contains({tile.first + 0.5, tile.second + 0.5})) {
                out += outline.tags;
            }
        }
        return out + (is_sea({static_cast<double>(tile.first), static_cast<double>(tile.second)}) ? "<sea/>" : "");
    }

    Lines find_lines(const osmium::Way& way) const {
        Lines result;
        const osmium::Location* last = nullptr;
        for (const auto& ref : way.nodes()) {
            const auto* location = find_location(ref.ref());
            if (last && location) {
                result.emplace_back(position(*last), position(*location));
            }
            last = location;
        }
        return result;
    }

    // Draws a picture for each part of the wanted tiles, which have to start at the border of one
    void draw_pictures(const Tiles& wanted, const std::string& folder) const {
        std::map<Tile, Picture> pictures;
        for (int x = wanted.x / PICTURE_TILES; x < (wanted.x + wanted.width) / PICTURE_TILES; x++) {
            for (int y = wanted.y / PICTURE_TILES; y < (wanted.y + wanted.height) / PICTURE_TILES; y++) {
                pictures.emplace(Tile{x, y}, Picture{x, y});
            }
        }
        // Draws everything on those pictures that it reaches
        const auto draw = [&](const Lines& lines, double margin, auto&& function) {
            double left = HUGE_VAL, top = HUGE_VAL, right = -HUGE_VAL, bottom = -HUGE_VAL;
            for (const auto& [a, b] : lines) {
                left = std::min({left, a.x, b.x}), top = std::min({top, a.y, b.y}), right = std::max({right, a.x, b.x}), bottom = std::max({bottom, a.y, b.y});
            }
            for (auto& [place, picture] : pictures) {
                if (right + margin > place.first * PICTURE_TILES && bottom + margin > place.second * PICTURE_TILES && left - margin < (place.first + 1) * PICTURE_TILES && top - margin < (place.second + 1) * PICTURE_TILES) {
                    function(picture);
                }
            }
        };
        const auto fill = [&](const Lines& lines, Ground ground) {
            if (ground != LAND) {
                draw(lines, 0, [&](Picture& picture) { picture.fill(lines, ground); });
            }
        };
        const double latitude = std::atan(std::sinh(M_PI * (1 - 2 * (wanted.y + 0.5 * wanted.height) / (1 << TILE_ZOOM))));
        const double meter = (1 << TILE_ZOOM) / (40075017 * std::cos(latitude));
        for (const auto& outline : outlines) {
            if (outline.missing == 0 && outline.open_ends.empty()) {
                fill(outline.lines, outline.ground);
            }
        }
        for (const auto& [id, offset] : ways.offsets) {
            const auto& way = ways.buffer.get<osmium::Way>(offset);
            const auto lines = find_lines(way);
            if (way.is_closed() && lines.size() > 2) {
                fill(lines, area_ground(way));
            }
            if (const double width = meter * road_width(way)) {
                draw(lines, width, [&](Picture& picture) { picture.draw_line(lines, width, width < 5 * meter ? SMALL_ROAD : ROAD); });
            }
        }
        for (const auto& [id, offset] : relations.offsets) {
            const auto& relation = relations.buffer.get<osmium::Relation>(offset);
            if (is_area(relation) || !relation.tags().has_key("building")) {
                continue;
            }
            Lines lines;
            bool is_whole = true;
            for (const auto& member : relation.members()) {
                if (member.type() == item_type::way) {
                    const auto* way = ways.find<osmium::Way>(member.ref());
                    is_whole = is_whole && way;
                    if (way) {
                        const auto part = find_lines(*way);
                        lines.insert(lines.end(), part.begin(), part.end());
                    }
                }
            }
            if (is_whole) {
                fill(lines, area_ground(relation));
            }
        }
        for (auto& [place, picture] : pictures) {
            picture.fill_sea(coast, [&](const Point& point) { return is_sea(point); });
            picture.write(folder + "/ground_" + std::to_string(place.first) + "_" + std::to_string(place.second) + ".png");
        }
    }

    // -- output

    template <size_t size>
    static void add_json_tags(std::string& out, const osmium::OSMObject& object, const char* const (&keys)[size]) {
        out += '{';
        bool is_first = true;
        for (const char* key : keys) {
            if (const char* value = object.tags().get_value_by_key(key)) {
                out += is_first ? "" : ",";
                is_first = false;
                add_json(out, key);
                out += ':';
                add_json(out, value);
            }
        }
        out += '}';
    }

    static void add_json(std::string& out, const char* text) {
        out += '"';
        for (; *text; text++) {
            if (*text == '"' || *text == '\\') {
                out += '\\';
            }
            if (static_cast<unsigned char>(*text) >= ' ') {
                out += *text;
            }
        }
        out += '"';
    }

    // Describes the highways around a tile with one, as [[node, lat, lon, exit number], ...] and [[way, [nodes], {tags}], ...]
    std::string describe_highways(const Tile& tile) const {
        const double latitude = std::atan(std::sinh(M_PI * (1 - 2 * (tile.second + 0.5) / (1 << TILE_ZOOM))));
        const double reach = std::min<double>(HIGHWAY_REACH, HIGHWAY_METERS / (40075017 * std::cos(latitude) / (1 << TILE_ZOOM)));
        std::string nodes, list;
        std::set<int64_t> known;
        for (const auto& highway : highways) {
            if (highway.right < tile.first - reach || highway.bottom < tile.second - reach || highway.left > tile.first + 1 + reach || highway.top > tile.second + 1 + reach) {
                continue;
            }
            const auto& way = *highway_ways.find<osmium::Way>(highway.id);
            list += (list.empty() ? "[\"" : ",[\"") + std::to_string(way.id()) + "\",[";
            bool is_first = true;
            for (const auto& ref : way.nodes()) {
                const auto* location = find_location(ref.ref());
                if (!location) {
                    continue;
                }
                list += (is_first ? "\"" : ",\"") + std::to_string(ref.ref()) + '"';
                is_first = false;
                if (known.insert(ref.ref()).second) {
                    char text[80];
                    std::snprintf(text, sizeof text, "%s[\"%lld\",%.7f,%.7f", nodes.empty() ? "" : ",", static_cast<long long>(ref.ref()), location->lat(), location->lon());
                    nodes += text;
                    const auto* node = tagged_nodes.find<osmium::Node>(ref.ref());
                    if (node && node->tags().has_tag("highway", "motorway_junction") && node->tags().has_key("ref")) {
                        nodes += ',';
                        add_json(nodes, node->tags().get_value_by_key("ref"));
                    }
                    nodes += ']';
                }
            }
            list += "],";
            add_json_tags(list, way, HIGHWAY_TAGS);
            list += "]";
        }
        std::string out = "<highways data=\"";
        add_text(out, ("{\"nodes\":[" + nodes + "],\"ways\":[" + list + "]}").c_str());
        return out + "\"/>";
    }

    static void add_text(std::string& out, const char* text) {
        for (; *text; text++) {
            switch (*text) {
                case '&': out += "&amp;"; break;
                case '<': out += "&lt;"; break;
                case '>': out += "&gt;"; break;
                case '"': out += "&quot;"; break;
                case '\n': out += "&#10;"; break;
                default:
                    if (static_cast<unsigned char>(*text) >= ' ') {
                        out += *text;
                    }
            }
        }
    }

    static void add_tags(std::string& out, const osmium::OSMObject& object) {
        for (const auto& tag : object.tags()) {
            out += "<tag k=\"";
            add_text(out, tag.key());
            out += "\" v=\"";
            add_text(out, tag.value());
            out += "\"/>";
        }
    }

    static void write(const std::string& path, const std::string& elements) {
        const std::string text = "<?xml version='1.0' encoding='utf-8'?>\n<osm version=\"0.6\" generator=\"godot-openstreetmap map server\"><note>Map data from OpenStreetMap contributors, openstreetmap.org/copyright, available under the Open Database License</note>" + elements + "</osm>";
        gzFile file = gzopen(path.c_str(), "wb6");
        const bool is_written = file && gzwrite(file, text.data(), text.size()) == static_cast<int>(text.size());
        if (!file || gzclose(file) != Z_OK || !is_written) {
            throw std::runtime_error{"can't write " + path};
        }
    }

    void write_elements(const std::string& path, Ids& node_ids, Ids& way_ids, Ids& relation_ids, std::string out = "") const {
        way_ids.sort();
        relation_ids.sort();
        for (const auto id : way_ids.list()) {
            for (const auto& ref : ways.find<osmium::Way>(id)->nodes()) {
                node_ids.add(ref.ref());
            }
        }
        node_ids.sort();
        for (const auto id : node_ids.list()) {
            const auto* location = find_location(id);
            if (!location) {
                continue;
            }
            out += "<node id=\"" + std::to_string(id) + "\" lat=\"";
            location->as_string(std::back_inserter(out), ' ');
            // The library writes the longitude first
            const auto start = out.rfind('"') + 1, middle = out.find(' ', start);
            const std::string lon = out.substr(start, middle - start), lat = out.substr(middle + 1);
            out.resize(start);
            out += lat + "\" lon=\"" + lon + '"';
            if (const auto* node = tagged_nodes.find<osmium::Node>(id)) {
                out += '>';
                add_tags(out, *node);
                out += "</node>";
            } else {
                out += "/>";
            }
        }
        for (const auto id : way_ids.list()) {
            const auto& way = *ways.find<osmium::Way>(id);
            out += "<way id=\"" + std::to_string(id) + "\">";
            for (const auto& ref : way.nodes()) {
                out += "<nd ref=\"" + std::to_string(ref.ref()) + "\"/>";
            }
            add_tags(out, way);
            if (complete_tunnels.count(id)) {
                out += "<tag k=\"tunnel:complete\" v=\"yes\"/>";
            }
            out += "</way>";
        }
        for (const auto id : relation_ids.list()) {
            const auto& relation = *relations.find<osmium::Relation>(id);
            out += "<relation id=\"" + std::to_string(id) + "\">";
            for (const auto& member : relation.members()) {
                out += std::string{"<member type=\""} + osmium::item_type_to_name(member.type()) + "\" ref=\"" + std::to_string(member.ref()) + "\" role=\"";
                add_text(out, member.role());
                out += "\"/>";
            }
            add_tags(out, relation);
            out += "</relation>";
        }
        write(path, out);
    }

    void write_areas(const std::string& folder, const std::set<int64_t>& ids) {
        Ids wanted;
        for (const auto id : ids) {
            for (const auto& member : relations.find<osmium::Relation>(id)->members()) {
                if (member.type() == item_type::way) {
                    wanted.add(member.ref());
                }
            }
        }
        wanted.sort();
        if (wanted.size() > 0) {
            read(osmium::osm_entity_bits::way, [&](const osmium::OSMObject& way) {
                if (wanted.has(way.id())) {
                    ways.add(way);
                }
            });
        }
        for (const auto id : ids) {
            Ids nodes, members, relation;
            relation.add(id);
            for (const auto& member : relations.find<osmium::Relation>(id)->members()) {
                if (member.type() == item_type::way && ways.find<osmium::Way>(member.ref())) {
                    members.add(member.ref());
                }
            }
            write_elements(folder + "/area_" + std::to_string(id) + ".osm.gz", nodes, members, relation);
        }
    }

public:
    explicit Map(std::vector<std::string> files) : parts(std::move(files)) {}

    // Writes a file for every wanted tile, and one for every area that continues outside of a tile
    void cut_tiles(const Tiles& wanted, const std::string& folder) {
        struct Content {
            Ids nodes, ways, relations;
        };
        std::map<Tile, Content> tiles;
        for (int x = 0; x < wanted.width; x++) {
            for (int y = 0; y < wanted.height; y++) {
                tiles[{wanted.x + x, wanted.y + y}];
            }
        }
        read_nodes(wanted);
        for (const auto& [id, offset] : tagged_nodes.offsets) {
            const Point point = position(tagged_nodes.buffer.get<osmium::Node>(offset).location());
            const auto tile = tiles.find({static_cast<int>(std::floor(point.x)), static_cast<int>(std::floor(point.y))});
            if (tile != tiles.end()) {
                tile->second.nodes.add(id);
            }
        }
        std::unordered_map<int64_t, std::set<Tile>> tiles_of_way;
        find_outlines();
        std::set<int64_t> known_ways;
        read(osmium::osm_entity_bits::way, [&](const osmium::OSMObject& object) {
            const auto touched = find_tiles(static_cast<const osmium::Way&>(object), wanted);
            if ((outlines_of_way.count(object.id()) || has_area_key(object)) && known_ways.insert(object.id()).second) {
                add_outline(static_cast<const osmium::Way&>(object), touched);
            }
            if (is_highway(object)) {
                add_highway(static_cast<const osmium::Way&>(object), wanted);
            }
            if (is_road_tunnel(object) && tunnel_ways.add(object)) {
                tunnels[object.id()] = touched;
            }
            if (is_bridge_tower(object)) {
                add_tower(static_cast<const osmium::Way&>(object), wanted);
            }
            if (object.tags().has_tag("natural", "coastline")) {
                add_coast(static_cast<const osmium::Way&>(object));
            }
            if (!touched.empty() && ways.add(object)) {
                for (const auto& tile : touched) {
                    tiles[tile].ways.add(object.id());
                }
                tiles_of_way[object.id()] = touched;
            }
        });
        for (const auto& [tile, ids] : join_tunnels()) {
            for (const auto id : ids) {
                if (tiles_of_way[id].insert(tile).second) {
                    ways.add(*tunnel_ways.find<osmium::Way>(id));
                    tiles[tile].ways.add(id);
                }
            }
        }
        std::set<int64_t> areas;
        read(osmium::osm_entity_bits::relation, [&](const osmium::OSMObject& object) {
            const auto& relation = static_cast<const osmium::Relation&>(object);
            std::map<Tile, size_t> touched;
            size_t member_count = 0;
            for (const auto& member : relation.members()) {
                if (member.type() == item_type::way) {
                    member_count++;
                    const auto found = tiles_of_way.find(member.ref());
                    if (found != tiles_of_way.end()) {
                        for (const auto& tile : found->second) {
                            touched[tile]++;
                        }
                    }
                }
            }
            if (!touched.empty() && relations.add(relation)) {
                for (const auto& [tile, number] : touched) {
                    tiles[tile].relations.add(relation.id());
                    if (number < member_count && is_area(relation)) {
                        areas.insert(relation.id());
                    }
                }
            }
        });
        for (auto& [tile, content] : tiles) {
            const auto& own = content.ways.list();
            const bool has_highway = std::any_of(own.begin(), own.end(), [&](int64_t id) { return is_highway(*ways.find<osmium::Way>(id)); });
            write_elements(folder + "/" + std::to_string(tile.first) + "_" + std::to_string(tile.second) + ".osm.gz", content.nodes, content.ways, content.relations, (has_highway ? describe_highways(tile) : "") + describe_surroundings(tile));
        }
        draw_pictures(wanted, folder);
        write_areas(folder, areas);
    }

    void cut_area(int64_t id, const std::string& folder) {
        read_nodes({0, 0, 0, 0});
        read(osmium::osm_entity_bits::relation, [&](const osmium::OSMObject& relation) {
            if (relation.id() == id) {
                relations.add(relation);
            }
        });
        if (relations.find<osmium::Relation>(id)) {
            write_areas(folder, {id});
        }
    }
};

int main(int argc, char* argv[]) {
    const std::vector<std::string> args{argv + 1, argv + argc};
    try {
        if (args.size() == 8 && args[0] == "region") {
            cut_region(osmium::Box{std::stod(args[1]), std::stod(args[2]), std::stod(args[3]), std::stod(args[4])}, std::stoull(args[5]), args[6], args[7]);
        } else if (args.size() >= 7 && args[0] == "tiles") {
            Map{{args.begin() + 6, args.end()}}.cut_tiles({std::stoi(args[1]), std::stoi(args[2]), std::stoi(args[3]), std::stoi(args[4])}, args[5]);
        } else if (args.size() >= 4 && args[0] == "area") {
            Map{{args.begin() + 3, args.end()}}.cut_area(std::stoll(args[1]), args[2]);
        } else {
            std::cerr << "Usage: cut-map region <west> <south> <east> <north> <most nodes> <output.pbf> <extract.pbf>\n"
                         "       cut-map tiles <x> <y> <width> <height> <folder> <region.pbf>...\n"
                         "       cut-map area <relation> <folder> <region.pbf>...\n";
            return 2;
        }
    } catch (const TooMuch&) {
        return TOO_MUCH;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
    return 0;
}
