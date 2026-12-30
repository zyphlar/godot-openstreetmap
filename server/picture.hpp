// Reads tags and writes PNG pictures for cut_map.cpp and draw_map.cpp
#pragma once
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <initializer_list>
#include <stdexcept>
#include <string>

#include <osmium/osm.hpp>
#include <zlib.h>

inline const char* tag(const osmium::OSMObject& object, const char* key) {
    return object.tags().get_value_by_key(key, "");
}

inline bool is_any(const char* value, std::initializer_list<const char*> list) {
    return std::any_of(list.begin(), list.end(), [&](const char* other) { return !std::strcmp(value, other); });
}

inline void add_big_endian(std::string& out, uint32_t value) {
    for (int shift = 24; shift >= 0; shift -= 8) {
        out += static_cast<char>(value >> shift);
    }
}

inline void add_chunk(std::string& out, const std::string& content) {
    add_big_endian(out, content.size() - 4);
    out += content;
    add_big_endian(out, crc32(0, reinterpret_cast<const Bytef*>(content.data()), content.size()));
}

// Every row starts with a zero. Pixels are three bytes of color, or one byte that is a number in the palette
inline void write_png(const std::string& path, int width, int height, const std::string& rows, const std::string& palette = "") {
    uLongf size = compressBound(rows.size());
    std::string packed(size, '\0');
    if (compress2(reinterpret_cast<Bytef*>(packed.data()), &size, reinterpret_cast<const Bytef*>(rows.data()), rows.size(), 6) != Z_OK) {
        throw std::runtime_error{"can't pack " + path};
    }
    packed.resize(size);
    std::string out = "\x89PNG\r\n\x1a\n", header = "IHDR";
    add_big_endian(header, width);
    add_big_endian(header, height);
    header += std::string{"\x08\x02\x00\x00\x00", 5};
    header[13] = palette.empty() ? 2 : 3;
    add_chunk(out, header);
    if (!palette.empty()) {
        add_chunk(out, "PLTE" + palette);
    }
    add_chunk(out, "IDAT" + packed);
    add_chunk(out, "IEND");
    std::ofstream file{path, std::ios::binary};
    if (!file.write(out.data(), out.size()) || !file.flush()) {
        throw std::runtime_error{"can't write " + path};
    }
}
