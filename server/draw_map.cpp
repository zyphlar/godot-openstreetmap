// Draws the wide maps, which the game shows beyond its tiles on the large map, straight from Geofabrik extracts
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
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
#include <osmium/osm.hpp>

#include "picture.hpp"

using osmium::item_type;

// Keep these the same in wide_maps.py and wide_map.gd
constexpr int AREA_ZOOM = 8;
constexpr int LEVELS[] = {8, 10, 12};
// Tells the server that the area has more points than allowed
constexpr int TOO_MUCH = 3;
constexpr size_t MAX_POINTS = 25000000;
// The sea has this many columns where no coastline crosses a row
constexpr int COLUMNS = 32;
// Everything this far beyond the border of the area still gets read, as a share of its width
constexpr double MARGIN = 0.02;
constexpr int PICTURE_PIXELS = 512;
// Every pixel is the average of this many in both directions
constexpr int FINE = 3;
constexpr int FINE_PIXELS = PICTURE_PIXELS * FINE;

// Later ones cover the earlier ones
enum Ground : uint8_t { LAND, TOWN, SAND, GRASS, WOOD, PAVED, SEA, WATER, STREET, MINOR, MAJOR, MOTORWAY, GROUND_COUNT };
constexpr uint8_t COLORS[GROUND_COUNT][3] = {{212, 207, 194}, {196, 190, 181}, {226, 216, 184}, {186, 211, 162}, {173, 204, 148}, {184, 181, 176}, {140, 189, 230}, {140, 189, 230}, {240, 238, 233}, {255, 255, 255}, {255, 244, 196}, {246, 196, 110}};
// Width of roads in pixels at every level, from STREET to MOTORWAY
constexpr double WIDTHS[][4] = {{0, 0, 0.7, 1.7}, {0, 0.7, 1.5, 2.6}, {0.8, 1.6, 2.6, 3.8}};

struct Point {
    double x, y;
};
using Lines = std::vector<std::pair<Point, Point>>;

struct Feature {
    Ground ground;
    bool is_area;
    size_t start, end;
};

// Returns LAND for areas that look like everything around them
Ground area_ground(const osmium::OSMObject& object) {
    if (is_any(tag(object, "location"), {"underground"}) || is_any(tag(object, "tunnel"), {"yes", "culvert"})) {
        return LAND;
    }
    const char *natural = tag(object, "natural"), *landuse = tag(object, "landuse"), *leisure = tag(object, "leisure");
    if (is_any(natural, {"water", "bay"}) || is_any(tag(object, "waterway"), {"riverbank", "dock"}) || is_any(landuse, {"reservoir", "basin"})) {
        return WATER;
    }
    if (is_any(natural, {"wood", "scrub"}) || is_any(landuse, {"forest"})) {
        return WOOD;
    }
    if (is_any(natural, {"beach", "sand", "bare_rock", "scree", "shingle"}) || is_any(landuse, {"quarry"})) {
        return SAND;
    }
    if (is_any(natural, {"grassland", "wetland"}) || is_any(landuse, {"grass", "meadow", "recreation_ground", "cemetery", "village_green"}) || is_any(leisure, {"park", "garden", "golf_course", "nature_reserve"})) {
        return GRASS;
    }
    if (is_any(landuse, {"residential", "commercial", "retail", "industrial"})) {
        return TOWN;
    }
    return is_any(tag(object, "aeroway"), {"apron", "aerodrome"}) ? PAVED : LAND;
}

Ground road_ground(const osmium::Way& way) {
    static const std::map<std::string, Ground> grounds{{"motorway", MOTORWAY}, {"trunk", MOTORWAY}, {"primary", MAJOR}, {"secondary", MAJOR}, {"motorway_link", MINOR}, {"trunk_link", MINOR}, {"primary_link", MINOR}, {"tertiary", MINOR}, {"residential", STREET}, {"unclassified", STREET}, {"living_street", STREET}};
    if (is_any(tag(way, "aeroway"), {"runway"})) {
        return MINOR;
    }
    const auto found = grounds.find(tag(way, "highway"));
    return found == grounds.end() || is_any(tag(way, "area"), {"yes"}) ? LAND : found->second;
}

struct TooMuch {};

// Remembers ids in little memory, and rarely claims to know one that nobody added
class IdFilter {
    static constexpr int BITS = 30;
    std::vector<uint64_t> words = std::vector<uint64_t>(size_t{1} << (BITS - 6));

    template <typename Function>
    static bool both(int64_t id, Function&& function) {
        const uint64_t hash = static_cast<uint64_t>(id) * 0x9E3779B97F4A7C15;
        return function(hash >> (64 - BITS)) && function((hash >> 4) & ((uint64_t{1} << BITS) - 1));
    }

public:
    void add(int64_t id) {
        both(id, [&](uint64_t bit) { return words[bit >> 6] |= uint64_t{1} << (bit & 63); });
    }

    bool has(int64_t id) const {
        return both(id, [&](uint64_t bit) { return words[bit >> 6] >> (bit & 63) & 1; });
    }
};

class Picture {
    double left, top, scale;
    std::vector<uint8_t> pixels = std::vector<uint8_t>(FINE_PIXELS * FINE_PIXELS, LAND);

    void set(int x, int y, Ground ground) {
        auto& pixel = pixels[y * FINE_PIXELS + x];
        pixel = std::max(pixel, static_cast<uint8_t>(ground));
    }

public:
    // The whole area has a width and a height of 1
    Picture(int x, int y, double size) : left(x * size), top(y * size), scale(FINE_PIXELS / size) {}

    void fill_row(int y, double from, double to, Ground ground) {
        const int end = std::min<double>(FINE_PIXELS, std::ceil((to - left) * scale - 0.5));
        for (int x = std::max(0.0, std::ceil((from - left) * scale - 0.5)); x < end; x++) {
            set(x, y, ground);
        }
    }

    void fill(const std::pair<Point, Point>* begin, const std::pair<Point, Point>* end, Ground ground) {
        static std::vector<std::vector<double>> rows{FINE_PIXELS};
        int first = FINE_PIXELS, last = -1;
        for (auto line = begin; line != end; line++) {
            const auto& [a, b] = *line;
            const double ay = (a.y - top) * scale, by = (b.y - top) * scale;
            const int bottom = std::min<double>(FINE_PIXELS, std::ceil(std::max(ay, by) - 0.5));
            for (int y = std::max(0.0, std::ceil(std::min(ay, by) - 0.5)); y < bottom; y++) {
                first = std::min(first, y);
                last = std::max(last, y);
                rows[y].push_back(a.x + (y + 0.5 - ay) / (by - ay) * (b.x - a.x));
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

    void draw_line(const std::pair<Point, Point>* begin, const std::pair<Point, Point>* end, double width, Ground ground) {
        const double reach = 0.5 * width * FINE;
        for (auto line = begin; line != end; line++) {
            const auto& [a, b] = *line;
            const double ax = (a.x - left) * scale, ay = (a.y - top) * scale, dx = (b.x - a.x) * scale, dy = (b.y - a.y) * scale, length = dx * dx + dy * dy;
            const int bottom = std::min<double>(FINE_PIXELS - 1, std::max(ay, ay + dy) + reach), right = std::min<double>(FINE_PIXELS - 1, std::max(ax, ax + dx) + reach);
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

    void write(const std::string& path) const {
        std::string rows;
        for (int y = 0; y < PICTURE_PIXELS; y++) {
            rows += '\0';
            for (int x = 0; x < PICTURE_PIXELS; x++) {
                int sum[3] = {};
                for (int i = 0; i < FINE * FINE; i++) {
                    const auto* color = COLORS[pixels[(y * FINE + i / FINE) * FINE_PIXELS + x * FINE + i % FINE]];
                    for (int c = 0; c < 3; c++) {
                        sum[c] += color[c];
                    }
                }
                for (int c = 0; c < 3; c++) {
                    rows += static_cast<char>(sum[c] / (FINE * FINE));
                }
            }
        }
        write_png(path, PICTURE_PIXELS, PICTURE_PIXELS, rows);
    }
};

struct Place {
    double lat, lon;
    std::string name, kind;
    long population;
};

class Area {
    int left, top;
    std::vector<std::string> extracts;
    // Features are parts of this list, where every way ends with a 0
    std::vector<int64_t> refs;
    std::vector<Feature> features;
    // The nodes of all features, and where they are
    std::vector<int64_t> ids;
    std::vector<osmium::Location> locations;
    // Relations by the ids of their ways
    std::unordered_map<int64_t, std::vector<int>> members;
    struct Relation {
        Ground ground;
        int missing;
        bool is_near;
        std::vector<int64_t> refs;
    };
    std::vector<Relation> relations;
    std::vector<int64_t> coast_refs;
    Lines lines, coast;
    std::vector<Place> places;
    // Airports with the node that tells where they are
    std::vector<std::pair<int64_t, Place>> airports;

    template <typename Function>
    void read(osmium::osm_entity_bits::type kinds, Function&& function) {
        for (const auto& extract : extracts) {
            osmium::io::Reader reader{osmium::io::File{extract}, kinds, osmium::io::read_meta::no};
            while (const auto buffer = reader.read()) {
                for (const auto& object : buffer.select<osmium::OSMObject>()) {
                    function(object);
                }
            }
            reader.close();
        }
    }

    Point position(const osmium::Location& location) const {
        const double n = 1 << AREA_ZOOM;
        return {n * (location.lon() / 360 + 0.5) - left, n * (1 - std::asinh(std::tan(location.lat() * M_PI / 180)) / M_PI) * 0.5 - top};
    }

    void add_refs(std::vector<int64_t>& list, const osmium::Way& way) {
        for (const auto& ref : way.nodes()) {
            list.push_back(ref.ref());
        }
        list.push_back(0);
    }

    // Leaves out points that nobody can tell apart in the finest picture
    void add_lines(Lines& out, const int64_t* begin, const int64_t* end, bool is_fine) {
        const double step = 0.3 / (PICTURE_PIXELS << (LEVELS[2] - AREA_ZOOM));
        bool has_last = false;
        Point last{};
        for (auto ref = begin; ref != end; ref++) {
            if (*ref == 0) {
                has_last = false;
                continue;
            }
            const auto& location = locations[std::lower_bound(ids.begin(), ids.end(), *ref) - ids.begin()];
            if (!location.valid()) {
                has_last = false;
                continue;
            }
            const Point point = position(location);
            if (has_last) {
                if (!is_fine && ref[1] != 0 && std::abs(point.x - last.x) + std::abs(point.y - last.y) < step) {
                    continue;
                }
                out.emplace_back(last, point);
            }
            last = point;
            has_last = true;
        }
    }

public:
    Area(int x, int y, std::vector<std::string> list) : left(x), top(y), extracts(std::move(list)) {}

    void load() {
        {
            IdFilter near;
            read(osmium::osm_entity_bits::node, [&](const osmium::OSMObject& object) {
                const auto& node = static_cast<const osmium::Node&>(object);
                if (!node.location().valid()) {
                    return;
                }
                const Point point = position(node.location());
                if (point.x < -MARGIN || point.y < -MARGIN || point.x > 1 + MARGIN || point.y > 1 + MARGIN) {
                    return;
                }
                near.add(node.id());
                if (!node.tags().empty() && is_any(tag(node, "place"), {"city", "town", "village", "suburb", "hamlet"})) {
                    add_place(node, tag(node, "place"), node.location());
                }
            });
            find_features(near);
        }
        ids.reserve(refs.size() + coast_refs.size());
        ids = refs;
        ids.insert(ids.end(), coast_refs.begin(), coast_refs.end());
        for (const auto& [ref, place] : airports) {
            ids.push_back(ref);
        }
        std::sort(ids.begin(), ids.end());
        ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
        locations.resize(ids.size());
        read(osmium::osm_entity_bits::node, [&](const osmium::OSMObject& object) {
            const auto found = std::lower_bound(ids.begin(), ids.end(), object.id());
            if (found != ids.end() && *found == object.id()) {
                locations[found - ids.begin()] = static_cast<const osmium::Node&>(object).location();
            }
        });
        add_lines(coast, coast_refs.data(), coast_refs.data() + coast_refs.size(), false);
        for (auto& [ref, place] : airports) {
            const auto& location = locations[std::lower_bound(ids.begin(), ids.end(), ref) - ids.begin()];
            if (location.valid()) {
                place.lat = location.lat();
                place.lon = location.lon();
                places.push_back(place);
            }
        }
    }

    // Collects everything with a node near the area
    void find_features(const IdFilter& near) {
        std::set<int64_t> known;
        std::map<int64_t, Place> airport_ways;
        read(osmium::osm_entity_bits::relation, [&](const osmium::OSMObject& object) {
            const auto& relation = static_cast<const osmium::Relation&>(object);
            if (is_airport(relation)) {
                for (const auto& member : relation.members()) {
                    if (member.type() == item_type::way) {
                        add_place(relation, "airport", osmium::Location{});
                        airport_ways.emplace(member.ref(), places.back());
                        places.pop_back();
                        break;
                    }
                }
            }
            const Ground ground = is_any(tag(relation, "type"), {"multipolygon"}) ? area_ground(relation) : LAND;
            // Extracts share relations at their border
            if (ground == LAND || !known.insert(relation.id()).second) {
                return;
            }
            Relation found{ground, 0, false, {}};
            for (const auto& member : relation.members()) {
                if (member.type() == item_type::way) {
                    members[member.ref()].push_back(relations.size());
                    found.missing++;
                }
            }
            relations.push_back(std::move(found));
        });
        read(osmium::osm_entity_bits::way, [&](const osmium::OSMObject& object) {
            const auto& way = static_cast<const osmium::Way&>(object);
            const auto found = members.find(way.id());
            const auto airport = airport_ways.find(way.id());
            if (airport != airport_ways.end() && !way.nodes().empty()) {
                add_airport(way, airport->second);
                airport_ways.erase(airport);
            }
            const bool is_coast = is_any(tag(way, "natural"), {"coastline"});
            const Ground road = road_ground(way), ground = way.is_closed() && way.nodes().size() > 3 ? area_ground(way) : LAND;
            // Coastlines far away still tell where the sea is
            if (is_coast) {
                add_refs(coast_refs, way);
            }
            if (road == LAND && ground == LAND && found == members.end()) {
                return;
            }
            const bool is_near = std::any_of(way.nodes().begin(), way.nodes().end(), [&](const auto& ref) { return near.has(ref.ref()); });
            if (found != members.end()) {
                for (const int index : found->second) {
                    auto& relation = relations[index];
                    relation.missing--;
                    relation.is_near = relation.is_near || is_near;
                    add_refs(relation.refs, way);
                }
                members.erase(found);
            }
            if (!is_near) {
                return;
            }
            if (ground != LAND) {
                add_feature(ground, true, way);
            }
            if (road != LAND) {
                add_feature(road, false, way);
            }
            if (is_airport(way) && !way.nodes().empty()) {
                add_place(way, "airport", osmium::Location{});
                const Place place = places.back();
                places.pop_back();
                add_airport(way, place);
            }
        });
        members.clear();
        for (auto& relation : relations) {
            if (!relation.missing && relation.is_near) {
                const size_t start = refs.size();
                refs.insert(refs.end(), relation.refs.begin(), relation.refs.end());
                features.push_back({relation.ground, true, start, refs.size()});
            }
            std::vector<int64_t>{}.swap(relation.refs);
        }
        if (refs.size() + coast_refs.size() > MAX_POINTS) {
            throw TooMuch{};
        }
    }

    static bool is_airport(const osmium::OSMObject& object) {
        return is_any(tag(object, "aeroway"), {"aerodrome"}) && *tag(object, "iata");
    }

    void add_airport(const osmium::Way& way, const Place& place) {
        airports.emplace_back(way.nodes().front().ref(), place);
    }

    void add_feature(Ground ground, bool is_area, const osmium::Way& way) {
        const size_t start = refs.size();
        add_refs(refs, way);
        features.push_back({ground, is_area, start, refs.size()});
    }

    void add_place(const osmium::OSMObject& object, const char* kind, const osmium::Location& location) {
        const char* name = *tag(object, "iata") ? tag(object, "iata") : tag(object, "name");
        places.push_back({location.valid() ? location.lat() : 0, location.valid() ? location.lon() : 0, name, kind, std::atol(tag(object, "population"))});
        if (!*name) {
            places.pop_back();
        }
    }

    // Everything inside the area as a list of names with their kind, population, latitude and longitude
    void write_places(const std::string& path) const {
        std::ofstream file{path};
        file << '[';
        file.precision(8);
        bool is_first = true;
        for (const auto& place : places) {
            const Point point = position(osmium::Location{place.lon, place.lat});
            if (point.x < 0 || point.y < 0 || point.x >= 1 || point.y >= 1) {
                continue;
            }
            file << (is_first ? "[\"" : ",\n[\"");
            is_first = false;
            for (const char letter : place.name) {
                if (letter == '"' || letter == '\\') {
                    file << '\\';
                }
                if (static_cast<unsigned char>(letter) >= ' ') {
                    file << letter;
                }
            }
            file << "\",\"" << place.kind << "\"," << place.population << ',' << place.lat << ',' << place.lon << ']';
        }
        file << "]\n";
        if (!file.flush()) {
            throw std::runtime_error{"can't write " + path};
        }
    }

    // Returns the left, top, right and bottom of some lines
    static std::array<double, 4> find_box(const Lines& lines, size_t start, size_t end) {
        std::array<double, 4> box{HUGE_VAL, HUGE_VAL, -HUGE_VAL, -HUGE_VAL};
        for (size_t i = start; i < end; i++) {
            for (const auto& point : {lines[i].first, lines[i].second}) {
                box = {std::min(box[0], point.x), std::min(box[1], point.y), std::max(box[2], point.x), std::max(box[3], point.y)};
            }
        }
        return box;
    }

    // Returns a place to look up and down from for every column of the area, which has a coastline above or below
    std::array<double, COLUMNS> find_columns() const {
        std::array<double, COLUMNS> result;
        for (int i = 0; i < COLUMNS; i++) {
            const double wanted = (i + 0.5) / COLUMNS;
            double closest = HUGE_VAL;
            for (const auto& [a, b] : coast) {
                const double left = std::min(a.x, b.x), right = std::max(a.x, b.x), x = left < wanted && right > wanted ? wanted : 0.5 * (left + right);
                if (left < right && std::abs(x - wanted) < closest) {
                    closest = std::abs(x - wanted);
                    result[i] = x;
                }
            }
        }
        return result;
    }

    // Looks in four directions for the closest coastline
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

    void draw(const std::string& folder) {
        for (size_t level = 0; level < std::size(LEVELS); level++) {
            const int count = 1 << (LEVELS[level] - AREA_ZOOM);
            const double size = 1.0 / count, pixel = size / PICTURE_PIXELS;
            std::vector<std::vector<const Feature*>> wanted(count * count);
            std::vector<Feature> drawn;
            Lines all;
            for (const auto& feature : features) {
                const double width = feature.is_area ? 0 : WIDTHS[level][feature.ground - STREET];
                if (!feature.is_area && width == 0) {
                    continue;
                }
                const size_t start = all.size();
                add_lines(all, refs.data() + feature.start, refs.data() + feature.end, feature.is_area);
                const auto box = find_box(all, start, all.size());
                const double margin = width * pixel;
                if (start == all.size() || box[2] < -margin || box[3] < -margin || box[0] > 1 + margin || box[1] > 1 + margin || (feature.is_area && (box[2] - box[0]) * (box[3] - box[1]) < pixel * pixel)) {
                    all.resize(start);
                    continue;
                }
                drawn.push_back({feature.ground, feature.is_area, start, all.size()});
            }
            const auto cell = [&](double value) { return std::clamp<int>(std::floor(value * count), 0, count - 1); };
            for (const auto& feature : drawn) {
                const auto box = find_box(all, feature.start, feature.end);
                for (int y = cell(box[1] - 4 * pixel); y <= cell(box[3] + 4 * pixel); y++) {
                    for (int x = cell(box[0] - 4 * pixel); x <= cell(box[2] + 4 * pixel); x++) {
                        wanted[y * count + x].push_back(&feature);
                    }
                }
            }
            // Coastlines have the sea on their right
            const int fine = count * FINE_PIXELS;
            std::vector<std::vector<std::pair<float, bool>>> rows(fine);
            for (const auto& [a, b] : coast) {
                const int bottom = std::min<double>(fine, std::ceil(std::max(a.y, b.y) * fine - 0.5));
                for (int y = std::max(0.0, std::ceil(std::min(a.y, b.y) * fine - 0.5)); y < bottom; y++) {
                    rows[y].emplace_back(a.x + ((y + 0.5) / fine - a.y) / (b.y - a.y) * (b.x - a.x), b.y < a.y);
                }
            }
            std::vector<std::vector<std::pair<float, float>>> seas(fine);
            const auto columns = find_columns();
            for (int y = 0; y < fine; y++) {
                auto& row = rows[y];
                auto& sea = seas[y];
                if (row.empty()) {
                    if (y > 0 && rows[y - 1].empty()) {
                        sea = seas[y - 1];
                    } else if (!coast.empty()) {
                        // Extracts end somewhere, and columns without a coastline look like the one with the closest
                        for (int i = 0; i < COLUMNS; i++) {
                            if (is_sea({columns[i], (y + 0.5) / fine})) {
                                sea.emplace_back(i / static_cast<float>(COLUMNS), (i + 1) / static_cast<float>(COLUMNS));
                            }
                        }
                    }
                    continue;
                }
                std::sort(row.begin(), row.end());
                if (!row.front().second) {
                    sea.emplace_back(-1, row.front().first);
                }
                for (size_t i = 0; i < row.size(); i++) {
                    const bool is_last = i + 1 == row.size(), is_wet = row[i].second, is_next_wet = is_last ? is_wet : !row[i + 1].second;
                    const float next = is_last ? 2 : row[i + 1].first, middle = 0.5 * (row[i].first + next);
                    if (is_wet || is_next_wet) {
                        sea.emplace_back(is_wet ? row[i].first : middle, is_next_wet ? next : middle);
                    }
                }
            }
            for (int i = 0; i < count * count; i++) {
                Picture picture{i % count, i / count, size};
                for (int y = 0; y < FINE_PIXELS; y++) {
                    for (const auto& [from, to] : seas[i / count * FINE_PIXELS + y]) {
                        picture.fill_row(y, from, to, SEA);
                    }
                }
                for (const auto* feature : wanted[i]) {
                    if (feature->is_area) {
                        picture.fill(all.data() + feature->start, all.data() + feature->end, feature->ground);
                    } else {
                        picture.draw_line(all.data() + feature->start, all.data() + feature->end, WIDTHS[level][feature->ground - STREET], feature->ground);
                    }
                }
                picture.write(folder + "/" + std::to_string(LEVELS[level]) + "_" + std::to_string(left * count + i % count) + "_" + std::to_string(top * count + i / count) + ".png");
            }
        }
    }
};

int main(int argc, char* argv[]) {
    const std::vector<std::string> args{argv + 1, argv + argc};
    if (args.size() < 4) {
        std::cerr << "Usage: draw-map <x> <y> <folder> <extract.pbf>...\n";
        return 2;
    }
    try {
        Area area{std::stoi(args[0]), std::stoi(args[1]), {args.begin() + 3, args.end()}};
        area.load();
        area.draw(args[2]);
        area.write_places(args[2] + "/places.json");
    } catch (const TooMuch&) {
        return TOO_MUCH;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
    return 0;
}
