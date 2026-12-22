# Tools for run.sh: osm2pgsql, osmium, GDAL, QGIS (PyQGIS)
FROM debian:trixie-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash ca-certificates curl file fonts-dejavu fonts-liberation fonts-noto-core \
      gdal-bin osm2pgsql tippecanoe osmium-tool postgresql-client procps \
      python3 python3-pil python3-psycopg2 python3-qgis qgis-providers \
      libqt5svg5 qt5-image-formats-plugins socat tini \
 && rm -rf /var/lib/apt/lists/*
ENV QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 HOME=/root
WORKDIR /work
ENTRYPOINT ["tini", "-g", "--"]
CMD ["sleep", "infinity"]
