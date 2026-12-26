FROM python:3.13-alpine
RUN adduser -D -u 1000 maps && mkdir /cache && chown maps /cache
COPY map_server.py /map_server.py
USER maps
ENV MAP_HOST=0.0.0.0 MAP_CACHE=/cache PYTHONUNBUFFERED=1
VOLUME /cache
EXPOSE 8016
CMD ["python3", "/map_server.py"]
