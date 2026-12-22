# PostgreSQL 17 + PostGIS on trixie. The SQL needs GEOS >= 3.11 (the image
# postgis/postgis:17-3.5 has an older one) and fails on PostgreSQL 18
# ("function max(geometry) is not unique").
FROM postgres:17-trixie
RUN apt-get update \
 && apt-get install -y --no-install-recommends postgresql-17-postgis-3 postgresql-17-postgis-3-scripts \
 && rm -rf /var/lib/apt/lists/*
