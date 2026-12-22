-- highway_area_kerb.sql — reshape road areas to mapped kerbs (barrier=kerb)
-- Depends on: highway_areas (highway_area_centerline_junctions.sql), highway, barrier_way.
-- Must run before highway_area_merge.sql. Skipped with KERB_AREAS=false.
--
-- Every few metres along a road the distance to the first kerb is measured on both
-- sides. Where both are plausible, the road reaches from kerb to kerb; short openings
-- (side streets, driveways) are bridged. Everywhere else the area derived from
-- lanes/width stays as it is. Areas mapped in OSM (area:highway) always win.
--
-- Output: highway_areas (geometry only), kerb_check (places to review in OSM)

\i 'processing/sql/params/params.sql'

DROP TABLE IF EXISTS _kerb;
CREATE TEMP TABLE _kerb AS
SELECT osm_id, COALESCE(layer, 0) AS layer, geom FROM barrier_way WHERE barrier = 'kerb';
CREATE INDEX ON _kerb USING GIST (geom);
ANALYZE _kerb;

DROP TABLE IF EXISTS _kerb_road;
CREATE TEMP TABLE _kerb_road AS
SELECT row_number() OVER () AS road_id, osm_id, highway, type, COALESCE(layer, 0) AS layer,
       metres(width) AS width, geom, ST_Length(geom) AS len
FROM highway
WHERE type IN ('road', 'motorway', 'service')
  AND (tunnel IS NULL OR tunnel = 'no')
  AND ST_GeometryType(geom) = 'ST_LineString'
  AND ST_Length(geom) > metres(1);
CREATE INDEX ON _kerb_road USING GIST (geom);
ANALYZE _kerb_road;

-- Single segments keep the ray tests below cheap
DROP TABLE IF EXISTS _kerb_seg;
CREATE TEMP TABLE _kerb_seg AS
SELECT layer, (ST_DumpSegments(geom)).geom AS geom FROM _kerb;
CREATE INDEX ON _kerb_seg USING GIST (geom);
ANALYZE _kerb_seg;

DROP TABLE IF EXISTS _kerb_road_seg;
CREATE TEMP TABLE _kerb_road_seg AS
SELECT osm_id, type, layer, (ST_DumpSegments(geom)).geom AS geom FROM _kerb_road;
CREATE INDEX ON _kerb_road_seg USING GIST (geom);
ANALYZE _kerb_road_seg;

-- 1) Stations along each road, with a ray to the left and to the right
DROP TABLE IF EXISTS _kerb_station;
CREATE TEMP TABLE _kerb_station AS
WITH s AS MATERIALIZED (
    SELECT r.*, i, n, ST_LineInterpolatePoint(r.geom, i::float8 / n) AS p,
           ST_Azimuth(
               ST_LineInterpolatePoint(r.geom, GREATEST(0, i::float8 / n - metres(0.5) / len)),
               ST_LineInterpolatePoint(r.geom, LEAST(1, i::float8 / n + metres(0.5) / len))
           ) AS az
    FROM _kerb_road r
    CROSS JOIN LATERAL (SELECT GREATEST(1, ceil(len / metres(:'kerb_station_step'::numeric)))::int AS n) c
    CROSS JOIN LATERAL generate_series(0, n) AS i
    WHERE r.type IN ('road', 'motorway')
),
rays AS MATERIALIZED (
    SELECT s.*, side,
           -side * cos(az) AS dx, side * sin(az) AS dy,
           ST_MakeLine(p, ST_Translate(p, -side * cos(az) * m.reach, side * sin(az) * m.reach)) AS ray
    FROM s
    CROSS JOIN (VALUES (1), (-1)) AS v(side)
    CROSS JOIN LATERAL (SELECT s.width / 2 + metres(:'kerb_max_extra_side'::numeric) AS reach) m
    WHERE az IS NOT NULL
)
SELECT r.road_id, r.osm_id, r.layer, r.width, r.i, r.n, r.len * r.i / r.n AS pos, r.side, r.p, r.dx, r.dy,
       CASE
           -- another carriageway comes before the kerb: meet halfway
           WHEN o.d < COALESCE(k.d, 1e9) AND o.type <> 'service' THEN o.d / 2
           WHEN o.d < COALESCE(k.d, 1e9) THEN NULL
           ELSE k.d
       END AS d,
       COALESCE(k.d < COALESCE(o.d, 1e9), false) AS at_kerb
FROM rays r
LEFT JOIN LATERAL (
    SELECT min(ST_Distance(r.p, ST_Intersection(k.geom, r.ray))) AS d
    FROM _kerb_seg k
    WHERE k.layer = r.layer AND ST_Intersects(k.geom, r.ray)
) k ON true
LEFT JOIN LATERAL (
    SELECT x.type, x.d
    FROM (
        SELECT h.type, ST_Distance(r.p, ST_Intersection(h.geom, r.ray)) AS d
        FROM _kerb_road_seg h
        WHERE h.osm_id <> r.osm_id AND h.layer = r.layer AND ST_Intersects(h.geom, r.ray)
    ) x
    WHERE x.d > metres(1)
    ORDER BY x.d LIMIT 1
) o ON true;

UPDATE _kerb_station SET d = NULL, at_kerb = false WHERE d < metres(:'kerb_min_side'::numeric);
CREATE INDEX ON _kerb_station (road_id, side, i);
ANALYZE _kerb_station;

-- 2) Bridge short openings: interpolate between valid stations, hold the value at road ends
DROP TABLE IF EXISTS _kerb_profile;
CREATE TEMP TABLE _kerb_profile AS
WITH g AS (
    SELECT s.*,
           count(d) OVER w AS grp_prev,
           count(d) OVER (PARTITION BY road_id, side ORDER BY i DESC) AS grp_next
    FROM _kerb_station s
    WINDOW w AS (PARTITION BY road_id, side ORDER BY i)
),
f AS (
    SELECT g.*,
           max(d) OVER a AS d0, max(CASE WHEN d IS NOT NULL THEN pos END) OVER a AS p0,
           max(d) OVER b AS d1, max(CASE WHEN d IS NOT NULL THEN pos END) OVER b AS p1,
           max(pos) OVER (PARTITION BY road_id, side) AS len
    FROM g
    WINDOW a AS (PARTITION BY road_id, side, grp_prev), b AS (PARTITION BY road_id, side, grp_next)
)
SELECT road_id, osm_id, layer, width, i, pos, side, p, dx, dy, at_kerb,
       CASE
           WHEN d IS NOT NULL THEN d
           WHEN d0 IS NOT NULL AND d1 IS NOT NULL THEN
               CASE WHEN p1 - p0 <= metres(:'kerb_max_opening'::numeric)
                     AND abs(d1 - d0) <= metres(:'kerb_max_opening_step'::numeric)
                    THEN d0 + (d1 - d0) * (pos - p0) / (p1 - p0) END
           WHEN d0 IS NOT NULL AND len - p0 <= metres(:'kerb_max_end'::numeric) THEN d0
           WHEN d1 IS NOT NULL AND p1 <= metres(:'kerb_max_end'::numeric) THEN d1
       END AS e
FROM f;

DROP TABLE IF EXISTS _kerb_cross;
CREATE TEMP TABLE _kerb_cross AS
SELECT l.road_id, l.osm_id, l.layer, l.width, l.i, l.pos, l.p,
       ST_Translate(l.p, l.dx * l.e, l.dy * l.e) AS lp, ST_Translate(r.p, r.dx * r.e, r.dy * r.e) AS rp,
       -- beyond the kerb: what the lane-based area may cover too much
       CASE WHEN l.at_kerb THEN ST_Translate(l.p, l.dx * GREATEST(l.e, l.width / 2 + metres(0.3)), l.dy * GREATEST(l.e, l.width / 2 + metres(0.3))) END AS lo,
       CASE WHEN r.at_kerb THEN ST_Translate(r.p, r.dx * GREATEST(r.e, r.width / 2 + metres(0.3)), r.dy * GREATEST(r.e, r.width / 2 + metres(0.3))) END AS ro
FROM _kerb_profile l
JOIN _kerb_profile r USING (road_id, i)
WHERE l.side = 1 AND r.side = -1
  AND l.e IS NOT NULL AND r.e IS NOT NULL
  AND l.e + r.e BETWEEN metres(:'kerb_min_width'::numeric) AND l.width + metres(:'kerb_max_extra_width'::numeric);
CREATE INDEX ON _kerb_cross (road_id, i);
ANALYZE _kerb_cross;

-- 3) Kerb-to-kerb strips, and strips behind the kerb
DROP TABLE IF EXISTS _kerb_strip;
CREATE TEMP TABLE _kerb_strip AS
SELECT a.layer, kind, ST_ConvexHull(ST_Collect(pts)) AS geom
FROM _kerb_cross a
JOIN _kerb_cross b ON b.road_id = a.road_id AND b.i = a.i + 1
CROSS JOIN LATERAL (VALUES
    ('road', ARRAY[a.lp, a.rp, b.lp, b.rp]),
    ('behind', CASE WHEN a.lo IS NOT NULL AND b.lo IS NOT NULL THEN ARRAY[a.lp, a.lo, b.lp, b.lo] END),
    ('behind', CASE WHEN a.ro IS NOT NULL AND b.ro IS NOT NULL THEN ARRAY[a.rp, a.ro, b.rp, b.ro] END)
) AS v(kind, pts)
WHERE pts IS NOT NULL;

DROP TABLE IF EXISTS _kerb_zone;
CREATE TEMP TABLE _kerb_zone AS
WITH u AS (
    SELECT layer, kind, ST_Union(ST_Buffer(geom, 0.01, 'join=mitre')) AS geom
    FROM _kerb_strip
    WHERE ST_GeometryType(geom) = 'ST_Polygon'
    GROUP BY layer, kind
),
-- mapped areas always win
road AS (
    SELECT u.layer, ST_Difference(u.geom, COALESCE((
        SELECT ST_Union(ha.geom) FROM highway_area ha
        WHERE COALESCE(ha.layer, 0) = u.layer
          AND ha.type IN ('road', 'motorway', 'service', 'parking', 'parking_space')
    ), ST_SetSRID('POLYGON EMPTY'::geometry, ST_SRID(u.geom)))) AS geom
    FROM u WHERE kind = 'road'
)
SELECT layer, 'road' AS kind, (ST_Dump(geom)).geom AS geom FROM road
UNION ALL
SELECT layer, 'behind', (ST_Dump(geom)).geom FROM u WHERE kind = 'behind';
CREATE INDEX ON _kerb_zone USING GIST (geom);
ANALYZE _kerb_zone;

-- 4) Cut the lane-based areas at the kerb, then hand the missing pieces to the
--    neighbouring road area with the longest common edge
ALTER TABLE highway_areas ADD COLUMN IF NOT EXISTS _kid bigserial;

UPDATE highway_areas ha
SET geom = x.geom
FROM (
    SELECT ha2._kid, ST_CollectionExtract(ST_Difference(ha2.geom, ST_Difference(b.g, COALESCE(z.g, ST_SetSRID('POLYGON EMPTY'::geometry, ST_SRID(b.g))))), 3) AS geom
    FROM highway_areas ha2
    CROSS JOIN LATERAL (
        SELECT ST_Union(geom) AS g FROM _kerb_zone k
        WHERE k.kind = 'behind' AND k.layer = COALESCE(ha2.layer, 0) AND ST_Intersects(k.geom, ha2.geom)
    ) b
    CROSS JOIN LATERAL (
        SELECT ST_Union(ST_Intersection(k.geom, ST_Expand(ha2.geom, 1))) AS g FROM _kerb_zone k
        WHERE k.kind = 'road' AND k.layer = COALESCE(ha2.layer, 0) AND ST_Intersects(k.geom, ha2.geom)
    ) z
    WHERE b.g IS NOT NULL
) x
WHERE x._kid = ha._kid;
DELETE FROM highway_areas WHERE geom IS NULL OR ST_IsEmpty(geom);

DROP TABLE IF EXISTS _kerb_missing;
CREATE TEMP TABLE _kerb_missing AS
SELECT row_number() OVER () AS mid, layer, geom
FROM (
    SELECT z.layer, (ST_Dump(ST_CollectionExtract(ST_Difference(z.geom, COALESCE((
        SELECT ST_Union(ha.geom) FROM highway_areas ha
        WHERE COALESCE(ha.layer, 0) = z.layer AND ST_Intersects(ha.geom, z.geom)
    ), ST_SetSRID('POLYGON EMPTY'::geometry, ST_SRID(z.geom)))), 3))).geom AS geom
    FROM _kerb_zone z WHERE z.kind = 'road'
) q
WHERE ST_Area(geom) > 0.05;

UPDATE highway_areas ha
SET geom = ST_Union(ST_Buffer(m.geom, 0.01, 'join=mitre'), ha.geom)
FROM (
    SELECT o._kid, ST_Union(m.geom) AS geom
    FROM _kerb_missing m
    CROSS JOIN LATERAL (
        SELECT h._kid FROM highway_areas h
        WHERE COALESCE(h.layer, 0) = m.layer AND ST_DWithin(h.geom, m.geom, 0.05)
        ORDER BY ST_Area(ST_Intersection(ST_Buffer(m.geom, 0.1), h.geom)) DESC, h._kid
        LIMIT 1
    ) o
    GROUP BY o._kid
) m
WHERE m._kid = ha._kid;

-- 4b) Paved leftovers between the strips (e.g. painted splitters at roundabouts):
--     small gaps next to a kerb-to-kerb stretch, not behind a kerb and not green
-- small parts of the kerb-to-kerb zones: much faster to test against
DROP TABLE IF EXISTS _kerb_zone_part;
CREATE TEMP TABLE _kerb_zone_part AS
SELECT layer, ST_Subdivide(geom, 64) AS geom FROM _kerb_zone WHERE kind = 'road';
CREATE INDEX ON _kerb_zone_part USING GIST (geom);
ANALYZE _kerb_zone_part;

DROP TABLE IF EXISTS _kerb_fill_cell;
CREATE TEMP TABLE _kerb_fill_cell AS
-- small cells with a margin keep the overlay operations local
SELECT DISTINCT z.layer, g.geom
FROM _kerb_zone_part z
CROSS JOIN LATERAL ST_SquareGrid(metres(120), ST_Expand(z.geom, metres(5))) AS g
WHERE ST_DWithin(g.geom, z.geom, metres(5));

DROP TABLE IF EXISTS _kerb_fill_loc;
CREATE TEMP TABLE _kerb_fill_loc AS
SELECT c.layer, c.geom AS cell,
       -- roads plus kerbs as thin walls
       ST_Union(a.geom, COALESCE(l.geom, ST_SetSRID('POLYGON EMPTY'::geometry, ST_SRID(c.geom)))) AS solid
FROM _kerb_fill_cell c
CROSS JOIN LATERAL (
    SELECT ST_Union(ST_MakeValid(ST_ClipByBox2D(ha.geom, ST_Expand(c.geom, metres(15))::box2d))) AS geom
    FROM highway_areas ha
    WHERE COALESCE(ha.layer, 0) = c.layer AND ha.geom && ST_Expand(c.geom, metres(15))
) a
CROSS JOIN LATERAL (
    SELECT ST_Buffer(ST_Collect(k.geom), metres(0.05), 'endcap=square') AS geom
    FROM _kerb_seg k
    WHERE k.layer = c.layer AND k.geom && ST_Expand(c.geom, metres(15))
) l
WHERE a.geom IS NOT NULL;

-- narrow gaps ...
DROP TABLE IF EXISTS _kerb_fill_closed;
CREATE TEMP TABLE _kerb_fill_closed AS
SELECT layer, cell, solid,
       ST_Union(solid, ST_Buffer(ST_Buffer(solid, metres(:'kerb_fill_width'::numeric / 2), 'quad_segs=3'),
                                 -metres(:'kerb_fill_width'::numeric / 2), 'quad_segs=3')) AS geom
FROM _kerb_fill_loc;

-- ... and the small holes they leave
DROP TABLE IF EXISTS _kerb_fill_pieces;
CREATE TEMP TABLE _kerb_fill_pieces AS
WITH filled AS MATERIALIZED (
    SELECT c.layer, c.cell, c.solid,
           (SELECT ST_Union(ST_MakePolygon(ST_ExteriorRing(d.geom), ARRAY(
                       SELECT ST_ExteriorRing(q.geom) FROM ST_DumpRings(d.geom) q
                       WHERE q.path[1] > 0
                         AND ST_Area(q.geom) >= metres(1) * metres(:'kerb_fill_max_area'::numeric))))
            FROM ST_Dump(ST_CollectionExtract(c.geom, 3)) d) AS geom
    FROM _kerb_fill_closed c
),
part AS MATERIALIZED (
    SELECT layer, (ST_Dump(ST_CollectionExtract(ST_Intersection(ST_Difference(geom, solid), cell), 3))).geom AS geom
    FROM filled
)
SELECT layer, (ST_Dump(ST_Union(geom))).geom AS geom
FROM part
WHERE ST_Area(geom) > 0.05
GROUP BY layer;

CREATE INDEX ON _kerb_fill_pieces USING GIST (geom);
ANALYZE _kerb_fill_pieces;

TRUNCATE _kerb_missing;
-- (OFFSET 0 keeps each test an index lookup per piece)
INSERT INTO _kerb_missing
SELECT row_number() OVER (), p.layer, p.geom
FROM _kerb_fill_pieces p
WHERE ST_Area(p.geom) BETWEEN 0.3 AND metres(1) * metres(:'kerb_fill_max_area'::numeric)
  AND EXISTS (SELECT 1 FROM _kerb_zone_part z WHERE z.layer = p.layer AND ST_DWithin(z.geom, p.geom, metres(1)) OFFSET 0)
  AND EXISTS (SELECT 1 FROM highway_areas ha WHERE COALESCE(ha.layer, 0) = p.layer AND ST_DWithin(ha.geom, p.geom, 0.01) OFFSET 0)
  -- a kerb inside the gap means an island
  AND NOT EXISTS (
      SELECT 1 FROM _kerb_seg k
      WHERE k.layer = p.layer AND k.geom && p.geom AND ST_Intersects(k.geom, ST_Buffer(p.geom, -metres(0.5))) OFFSET 0)
  -- neither green nor already mapped
  AND NOT EXISTS (
      SELECT 1 FROM landuse u
      WHERE u.class IN ('grass', 'grassland', 'forest', 'village_green', 'flowerbed', 'garden', 'park', 'wood', 'scrub', 'meadow')
        AND ST_Intersects(u.geom, ST_PointOnSurface(p.geom)) OFFSET 0)
  AND NOT EXISTS (
      SELECT 1 FROM highway_area ha
      WHERE COALESCE(ha.layer, 0) = p.layer AND ST_Intersects(ha.geom, ST_PointOnSurface(p.geom)) OFFSET 0);

UPDATE highway_areas ha
SET geom = ST_Union(ST_Buffer(m.geom, 0.01, 'join=mitre'), ha.geom)
FROM (
    SELECT o._kid, ST_Union(m.geom) AS geom
    FROM _kerb_missing m
    CROSS JOIN LATERAL (
        SELECT h._kid FROM highway_areas h
        WHERE COALESCE(h.layer, 0) = m.layer AND ST_DWithin(h.geom, m.geom, 0.05)
        ORDER BY ST_Area(ST_Intersection(ST_Buffer(m.geom, 0.1), h.geom)) DESC, h._kid
        LIMIT 1
    ) o
    GROUP BY o._kid
) m
WHERE m._kid = ha._kid;

ALTER TABLE highway_areas DROP COLUMN _kid;

-- 5) Places to review in OSM
DROP TABLE IF EXISTS kerb_check;
CREATE TABLE kerb_check AS
-- loose kerb ends that nearly touch another kerb
SELECT 'gap'::text AS kind, e.osm_id, round((n.d / metres(1))::numeric, 2) AS metres, ST_ShortestLine(e.p, n.geom) AS geom
FROM (
    SELECT osm_id, layer, ST_StartPoint(geom) AS p, geom AS own FROM _kerb WHERE NOT ST_IsClosed(geom)
    UNION ALL
    SELECT osm_id, layer, ST_EndPoint(geom), geom FROM _kerb WHERE NOT ST_IsClosed(geom)
) e
CROSS JOIN LATERAL (
    SELECT k.geom, ST_Distance(k.geom, e.p) AS d FROM _kerb k
    WHERE k.osm_id <> e.osm_id AND k.layer = e.layer
    ORDER BY k.geom <-> e.p LIMIT 1
) n
WHERE n.d BETWEEN metres(0.02) AND metres(5)
UNION ALL
-- road stretches without a usable kerb on both sides
SELECT 'no_kerb', osm_id, round((ST_Length(geom) / metres(1))::numeric, 1), geom
FROM (
    SELECT osm_id, road_id, i - rn AS run, ST_MakeLine(p ORDER BY i) AS geom
    FROM (
        SELECT s.osm_id, s.road_id, s.i, s.p, row_number() OVER (PARTITION BY s.road_id ORDER BY s.i) AS rn
        FROM _kerb_station s
        WHERE s.side = 1
          AND NOT EXISTS (SELECT 1 FROM _kerb_cross c WHERE c.road_id = s.road_id AND c.i = s.i)
    ) q
    GROUP BY osm_id, road_id, i - rn
    HAVING count(*) > 1
) runs
WHERE ST_Length(geom) >= metres(10);
