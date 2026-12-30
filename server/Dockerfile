# Build this from the main folder of the repository, which compose.yaml does, because the converter needs the addon
FROM python:3.13-slim-trixie AS godot
# Change the version and its checksum together with the Godot version of the project
ADD --checksum=sha256:df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893 https://github.com/godotengine/godot/releases/download/4.8-stable/Godot_v4.8-stable_linux.x86_64.zip /godot.zip
RUN python3 -m zipfile -e /godot.zip / && install -m 755 /Godot_v4.8-stable_linux.x86_64 /usr/local/bin/godot

FROM debian:trixie-slim AS cutter
RUN apt-get update && apt-get install -y --no-install-recommends g++ libosmium2-dev zlib1g-dev
COPY server/cut_map.cpp server/draw_map.cpp server/picture.hpp /
RUN for name in cut draw; do g++ -std=c++17 -O2 -s -o /$name-map /${name}_map.cpp -lz -lpthread || exit 1; done

FROM python:3.13-slim-trixie
RUN useradd -u 1000 maps && install -d -o maps /cache /extracts
COPY --from=godot /usr/local/bin/godot /usr/local/bin/godot
COPY --from=cutter /cut-map /draw-map /usr/local/bin/
COPY server/map_server.py server/geofabrik.py server/extracts.py server/elevation.py server/wide_maps.py /app/
COPY server/converter /app/converter
COPY addons/openstreetmap /app/addons/openstreetmap
USER maps
ENV MAP_HOST=0.0.0.0 MAP_CACHE=/cache MAP_EXTRACTS=/extracts MAP_GODOT=/usr/local/bin/godot PYTHONUNBUFFERED=1
VOLUME /cache /extracts
EXPOSE 8016
CMD ["python3", "/app/map_server.py"]
