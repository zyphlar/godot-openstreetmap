// Cuts regions out of Geofabrik extracts, and tiles for the game out of regions
#include <algorithm>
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

bool is_area(const osmium::Relation& relation) {
    return !std::strcmp(relation.tags().get_value_by_key("type", ""), "multipolygon") && std::any_of(std::begin(AREA_KEYS), std::end(AREA_KEYS), [&](const char* key) { return relation.tags().has_key(key); });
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

struct Point {
    double x, y;
};

Point position(const osmium::Location& location) {
    const double n = 1 << TILE_ZOOM;
    return {n * (location.lon() / 360 + 0.5), n * (1 - std::asinh(std::tan(location.lat() * M_PI / 180)) / M_PI) * 0.5};
}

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
    Store tagged_nodes, ways, relations;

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

    // The tags of nodes far away from the block get left out to save memory
    void read_nodes(const Tile& first, int count) {
        read(osmium::osm_entity_bits::node, [&](const osmium::OSMObject& object) {
            const auto& node = static_cast<const osmium::Node&>(object);
            locations.emplace_back(node.id(), node.location());
            if (!node.tags().empty()) {
                const Point point = position(node.location());
                if (point.x > first.first - count && point.y > first.second - count && point.x < first.first + 2 * count && point.y < first.second + 2 * count) {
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
    static void add_segment(const Point& a, const Point& b, const Tile& first, int count, std::set<Tile>& result) {
        if (std::max(a.x, b.x) < first.first - 1 || std::max(a.y, b.y) < first.second - 1 || std::min(a.x, b.x) > first.first + count + 1 || std::min(a.y, b.y) > first.second + count + 1) {
            return;
        }
        const int steps = std::max(1, static_cast<int>(std::ceil(4 * std::max(std::abs(b.x - a.x), std::abs(b.y - a.y)))));
        for (int i = 0; i < steps; i++) {
            const Point p{a.x + (b.x - a.x) * i / steps, a.y + (b.y - a.y) * i / steps}, q{a.x + (b.x - a.x) * (i + 1) / steps, a.y + (b.y - a.y) * (i + 1) / steps};
            for (int x = std::floor(std::min(p.x, q.x)); x <= std::floor(std::max(p.x, q.x)); x++) {
                for (int y = std::floor(std::min(p.y, q.y)); y <= std::floor(std::max(p.y, q.y)); y++) {
                    if (x >= first.first && y >= first.second && x < first.first + count && y < first.second + count) {
                        result.emplace(x, y);
                    }
                }
            }
        }
    }

    std::set<Tile> find_tiles(const osmium::Way& way, const Tile& first, int count) const {
        std::vector<Point> points;
        for (const auto& ref : way.nodes()) {
            if (const auto* location = find_location(ref.ref())) {
                points.push_back(position(*location));
            }
        }
        std::set<Tile> result;
        for (size_t i = 0; i < points.size(); i++) {
            add_segment(points[i], points[std::min(i + 1, points.size() - 1)], first, count, result);
        }
        return result;
    }

    // -- output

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

    void write_elements(const std::string& path, Ids& node_ids, Ids& way_ids, Ids& relation_ids) const {
        std::string out;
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

    // Writes a file for every tile of a block, and one for every area that continues outside of a tile
    void cut_tiles(int block_zoom, int block_x, int block_y, const std::string& folder) {
        struct Content {
            Ids nodes, ways, relations;
        };
        const int count = 1 << (TILE_ZOOM - block_zoom);
        const Tile first{block_x * count, block_y * count};
        std::map<Tile, Content> tiles;
        for (int x = 0; x < count; x++) {
            for (int y = 0; y < count; y++) {
                tiles[{first.first + x, first.second + y}];
            }
        }
        read_nodes(first, count);
        for (const auto& [id, offset] : tagged_nodes.offsets) {
            const Point point = position(tagged_nodes.buffer.get<osmium::Node>(offset).location());
            const auto tile = tiles.find({static_cast<int>(std::floor(point.x)), static_cast<int>(std::floor(point.y))});
            if (tile != tiles.end()) {
                tile->second.nodes.add(id);
            }
        }
        std::unordered_map<int64_t, std::set<Tile>> tiles_of_way;
        read(osmium::osm_entity_bits::way, [&](const osmium::OSMObject& object) {
            const auto touched = find_tiles(static_cast<const osmium::Way&>(object), first, count);
            if (!touched.empty() && ways.add(object)) {
                for (const auto& tile : touched) {
                    tiles[tile].ways.add(object.id());
                }
                tiles_of_way[object.id()] = touched;
            }
        });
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
            write_elements(folder + "/" + std::to_string(tile.first) + "_" + std::to_string(tile.second) + ".osm.gz", content.nodes, content.ways, content.relations);
        }
        write_areas(folder, areas);
    }

    void cut_area(int64_t id, const std::string& folder) {
        read_nodes({0, 0}, 0);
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
        } else if (args.size() >= 6 && args[0] == "tiles") {
            Map{{args.begin() + 5, args.end()}}.cut_tiles(std::stoi(args[1]), std::stoi(args[2]), std::stoi(args[3]), args[4]);
        } else if (args.size() >= 4 && args[0] == "area") {
            Map{{args.begin() + 3, args.end()}}.cut_area(std::stoll(args[1]), args[2]);
        } else {
            std::cerr << "Usage: cut-map region <west> <south> <east> <north> <most nodes> <output.pbf> <extract.pbf>\n"
                         "       cut-map tiles <zoom> <x> <y> <folder> <region.pbf>...\n"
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
