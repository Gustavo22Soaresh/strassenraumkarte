#!/bin/bash
# Export the processed database to vector tiles (one PMTiles file).
# Run after ./run.sh ... --skip-render, inside the tools container:
#   ./vector/export_tiles.sh [name] [title]      (default: sudoeste)
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/data/db_config.sh"
NAME="${1:-sudoeste}"
TITLE="${2:-Mapa do espaço viário – Sudoeste/Octogonal}"
OUT="$ROOT/vector/web/$NAME.pmtiles"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

LAYERS=()
# layer <name> <SQL with columns geom, minzoom and the tile attributes>
layer() {
  psql_base -d "$DB_NAME" -v ON_ERROR_STOP=1 -At -c "
    SELECT json_build_object(
      'type', 'Feature',
      'tippecanoe', json_build_object('minzoom', q.minzoom),
      'properties', json_strip_nulls(to_json(p)),
      'geometry', ST_AsGeoJSON(ST_Transform(q.geom, 4326), 8)::json)
    FROM ($2) q
    CROSS JOIN LATERAL (SELECT (to_jsonb(q) - 'geom' - 'minzoom') AS p) j(p)
    WHERE q.geom IS NOT NULL AND NOT ST_IsEmpty(q.geom)" > "$TMP/$1.geojsonl"
  echo "$1: $(wc -l < "$TMP/$1.geojsonl")"
  [[ -s "$TMP/$1.geojsonl" ]] && LAYERS+=(-L "$1:$TMP/$1.geojsonl")
  return 0
}

layer landuse  "SELECT geom, 12 AS minzoom, class, name, surface FROM landuse"
layer pitch    "SELECT geom, 14 AS minzoom, sport, surface, \"surface:colour\" AS colour FROM pitch"
layer water    "SELECT geom, 12 AS minzoom, name FROM water_body"
layer waterway "SELECT geom, 13 AS minzoom, name, waterway, width FROM waterway_clipped WHERE COALESCE(tunnel, 'no') = 'no'"
layer bridge   "SELECT geom, 14 AS minzoom, name, layer FROM bridge"
layer road     "SELECT geom, layer, surface, osm_id, \"area:highway\" AS highway,
    (SELECT max(h.name) FROM highway h WHERE h.osm_id = highway_area.osm_id) AS name,
    CASE WHEN type = 'path' THEN 14 ELSE 12 END AS minzoom,
    CASE WHEN type IN ('road', 'motorway') AND \"area:highway\" NOT IN ('pedestrian', 'living_street') THEN 'road'
         WHEN \"area:highway\" IN ('pedestrian', 'living_street') THEN 'pedestrian'
         WHEN type IN ('service', 'track') THEN 'service'
         WHEN \"area:highway\" = 'cycleway' THEN 'cycleway'
         WHEN type = 'path' AND (class IN ('sidewalk', 'link', 'crossing') OR role = 'crossing') THEN 'sidewalk'
         WHEN type = 'path' THEN 'path'
         ELSE type END AS kind
    FROM highway_area"
layer steps    "SELECT geom, 16 AS minzoom, COALESCE(width, 1.8) AS width, layer FROM highway_steps"
layer railway  "SELECT geom, 13 AS minzoom, railway, layer FROM railway_way WHERE COALESCE(tunnel, 'no') <> 'yes'"
layer barrier  "SELECT geom, CASE WHEN barrier = 'kerb' THEN 16 ELSE 15 END AS minzoom, barrier, kerb, height, layer FROM barrier_way"
layer marking  "SELECT geom, 16 AS minzoom, road_marking AS kind, dasharray AS dash, width, NULLIF(colour, 'white') AS colour, layer FROM road_marking_way"
layer stripe   "SELECT geom, 16 AS minzoom, road_marking AS kind, NULLIF(colour, 'white') AS colour, layer FROM road_marking_polygon"
layer arrow    "SELECT geom, 17 AS minzoom, arrow, length, direction, layer FROM road_marking_node WHERE road_marking = 'arrow'"
layer tree     "SELECT geom, 14 AS minzoom, round(COALESCE(NULLIF(diameter_crown, 0), 7)::numeric, 1) AS d,
    round(height::numeric, 1) AS h, genus,
    CASE WHEN leaf_type = 'needleleaved' THEN 'needleleaved0' || (1 + abs(hashtext(ST_AsText(geom))) % 6)
         ELSE 'broadleaved' || lpad((1 + abs(hashtext(ST_AsText(geom))) % 19)::text, 2, '0') END AS icon
    FROM tree"
# merged, so that overlapping shadows do not add up
layer shade    "SELECT (ST_Dump(ST_Union(geom))).geom AS geom, 15 AS minzoom FROM building_shade"
layer building "SELECT geom, 12 AS minzoom, round(height::numeric, 1) AS height, layer FROM building_parts_dissolved_height"
layer roof     "SELECT geom, 16 AS minzoom, class, round(shade::numeric, 2) AS shade FROM roof_parts"
layer roofline "SELECT geom, 16 AS minzoom, class FROM roof_lines
    UNION ALL SELECT geom, 16, class FROM building_lines"
layer bus_stop "SELECT geom, 15 AS minzoom, name FROM bus_stop_sign"
layer feature  "SELECT geom, 16 AS minzoom, class FROM feature_node
    WHERE class IN ('street_lamp', 'bench', 'telephone', 'recycling', 'drinking_water', 'fire_hydrant', 'toilets', 'bicycle_parking')"
layer street_label "SELECT geom, CASE WHEN zoom = 'low' THEN 14 ELSE 16 END AS minzoom, name, class, zoom FROM label_highway"
layer place_label  "SELECT geom, 12 AS minzoom, name, place FROM place_node WHERE name IS NOT NULL
    UNION SELECT ST_PointOnSurface(geom), 12, name, place FROM place_polygon WHERE name IS NOT NULL"

# Building names and addresses are not in the database: read them from the
# latest OSM extract that run.sh --bbox left in data/osm.
EXTRACT=$(ls -t "$ROOT"/data/osm/extract_*.pbf 2>/dev/null | head -1 || true)
if [[ -n "$EXTRACT" ]]; then
  osmium tags-filter -O -o "$TMP/b.osm.pbf" "$EXTRACT" wr/building 2>/dev/null
  osmium export -O -f geojsonseq -x print_record_separator=false --geometry-types=polygon \
    -o "$TMP/b.geojsonl" "$TMP/b.osm.pbf" 2>/dev/null
  python3 "$ROOT/vector/building_labels.py" "$TMP/b.geojsonl" > "$TMP/building_label.geojsonl"
  echo "building_label: $(wc -l < "$TMP/building_label.geojsonl")"
  [[ -s "$TMP/building_label.geojsonl" ]] && LAYERS+=(-L "building_label:$TMP/building_label.geojsonl")
fi

# z17 with 8192 units per tile is about 4 cm; higher zooms are drawn from it.
tippecanoe -q -f -o "$OUT" -n "$TITLE" -A '© OpenStreetMap contributors' \
  -Z12 -z17 -d13 -D12 -b8 --no-feature-limit --no-tile-size-limit \
  --no-tiny-polygon-reduction --simplification=4 --simplification-at-maximum-zoom=1 -r1 \
  "${LAYERS[@]}"
ls -la "$OUT"
