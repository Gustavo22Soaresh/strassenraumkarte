-- road_marking_crossing_cycleway.sql — cycle crossings: red band with white squares on both sides
-- Depends on: cycle_crossing (road_marking_crossing_kind.sql), highway, highway_area,
--             road_marking_way crossing_edge (road_marking_crossing.sql)
-- Output: road_marking_polygon (surface_colour | cycle_crossing_square, source cycle_crossing)
\i 'processing/sql/params/params.sql'
\i 'processing/sql/helper/highway_road_area.sql'

DELETE FROM road_marking_polygon WHERE source = 'cycle_crossing';

-- Dashed edge lines of the original are replaced by the squares
DELETE FROM road_marking_way w
USING cycle_crossing y
WHERE w.road_marking = 'crossing_edge' AND w.source <> 'osm_feature'
  AND ST_DWithin(w.geom, y.geom, metres(4));

-- Carriageway around each crossing, and the cycleway on it
DROP TABLE IF EXISTS _cycle_crossing_line;
CREATE TEMP TABLE _cycle_crossing_line AS
WITH around AS MATERIALIZED (
    SELECT y.*,
        (SELECT ST_Union(ST_Intersection(a.geom, ST_Expand(y.geom, metres(30))))
         FROM highway_area a JOIN _highway_road_area r ON r.area_highway = a."area:highway"
         WHERE a.geom && ST_Expand(y.geom, metres(30))) AS road,
        (SELECT ST_LineMerge(ST_Union(ST_Intersection(h.geom, ST_Expand(y.geom, metres(30)))))
         FROM highway h
         WHERE h.highway = 'cycleway' AND h.geom && ST_Expand(y.geom, metres(30))) AS way
    FROM cycle_crossing y
), piece AS (
    SELECT a.*, (ST_Dump(ST_CollectionExtract(ST_Intersection(a.way, a.road), 2))).geom AS line
    FROM around a
)
SELECT DISTINCT ON (p.osm_id)
    p.osm_type, p.osm_id, p.layer, p.road, p.way, p.line,
    metres(GREATEST(p.width, :'cycle_crossing_min_width'::double precision)) AS w
FROM piece p
WHERE ST_DWithin(p.line, p.geom, metres(1)) AND ST_Length(p.line) > metres(1.5)
ORDER BY p.osm_id, ST_Distance(p.line, p.geom), ST_Length(p.line) DESC;

-- One node per direction on the same carriageway: draw it once
DELETE FROM _cycle_crossing_line a
USING _cycle_crossing_line b
WHERE a.osm_id > b.osm_id
  AND ST_Length(ST_Intersection(a.line, ST_Buffer(b.line, metres(0.2)))) > 0.5 * ST_Length(a.line);

INSERT INTO road_marking_polygon (osm_type, osm_id, source, road_marking, colour, layer, geom)
SELECT l.osm_type, l.osm_id, 'cycle_crossing', 'surface_colour', 'red', l.layer,
    ST_Multi(ST_CollectionExtract(ST_Intersection(
        -- a little longer than the carriageway, so that both ends follow the kerb
        ST_Buffer(ST_LineMerge(ST_Intersection(l.way, ST_Buffer(l.line, metres(1.5)))), l.w / 2, 'endcap=flat join=mitre'),
        l.road), 3))
FROM _cycle_crossing_line l;

INSERT INTO road_marking_polygon (osm_type, osm_id, source, road_marking, colour, layer, geom)
SELECT q.osm_type, q.osm_id, 'cycle_crossing', 'cycle_crossing_square', 'white', q.layer, ST_Multi(ST_Collect(q.square))
FROM (
    SELECT l.osm_type, l.osm_id, l.layer, l.road,
        ST_Buffer(ST_LineSubstring(e.edge, k * 2 * s.size / ST_Length(e.edge),
                                   LEAST(1, (k * 2 + 1) * s.size / ST_Length(e.edge))),
                  s.size / 2, 'endcap=flat join=mitre') AS square
    FROM _cycle_crossing_line l
    CROSS JOIN LATERAL (SELECT metres(:'cycle_crossing_square'::double precision) AS size) s
    CROSS JOIN LATERAL (VALUES (1), (-1)) AS side(sign)
    CROSS JOIN LATERAL (
        SELECT (ST_Dump(ST_OffsetCurve(l.line, side.sign * (l.w + s.size) / 2, 'join=mitre'))).geom AS edge
    ) e
    CROSS JOIN LATERAL generate_series(0, floor(ST_Length(e.edge) / (2 * s.size))::integer) AS k
    WHERE k * 2 * s.size < ST_Length(e.edge)
) q
WHERE ST_Area(ST_Intersection(q.square, q.road)) > 0.9 * ST_Area(q.square)
GROUP BY q.osm_type, q.osm_id, q.layer;
