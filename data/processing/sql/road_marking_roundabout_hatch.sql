-- road_marking_roundabout_hatch.sql — yellow hatching between entry and exit of a roundabout
-- Depends on: highway, lanes (lane_markings:junction = 'roundabout'), highway_area, landuse, barrier_way,
--             zebra_stripe / surface_colour polygons of the crossings
-- Output: road_marking_polygon (roundabout_hatch): stripes and outline as one geometry per piece
--
-- OSM has no geometry for these markings. Per arm: the paved space enclosed by the entry, the
-- exit and the ring that no lane uses. Green or kerbed islands are not part of it.
\i 'processing/sql/params/params.sql'
\i 'processing/sql/helper/highway_road_area.sql'

DELETE FROM road_marking_polygon WHERE source = 'roundabout_hatch';

DROP TABLE IF EXISTS _hatch_ring;
CREATE TEMP TABLE _hatch_ring AS
SELECT row_number() OVER () AS ring_id, g AS geom, ST_Centroid(g) AS centre
FROM (
    SELECT unnest(ST_ClusterIntersecting(h.geom)) AS g
    FROM highway h
    WHERE h.osm_id IN (SELECT osm_id FROM lanes WHERE "lane_markings:junction" = 'roundabout')
) q
WHERE ST_Length(g) > metres(20);

DROP TABLE IF EXISTS _hatch_road;
CREATE TEMP TABLE _hatch_road AS
SELECT row_number() OVER () AS id, geom, ST_StartPoint(geom) AS a, ST_EndPoint(geom) AS b
FROM highway h
WHERE type IN ('road', 'motorway') AND oneway = 'yes' AND ST_GeometryType(geom) = 'ST_LineString'
  AND osm_id NOT IN (SELECT osm_id FROM lanes WHERE "lane_markings:junction" = 'roundabout');
CREATE INDEX ON _hatch_road USING GIST (a);
CREATE INDEX ON _hatch_road USING GIST (b);
ANALYZE _hatch_road;

-- Entries and exits, always directed away from the ring, followed over several ways
DROP TABLE IF EXISTS _hatch_arm;
CREATE TEMP TABLE _hatch_arm AS
WITH RECURSIVE walk AS (
    SELECT r.ring_id, r.centre, w.kind, w.id AS first_id, ARRAY[w.id] AS ids, w.geom
    FROM _hatch_ring r
    JOIN LATERAL (
        SELECT 'exit' AS kind, id, geom FROM _hatch_road WHERE ST_DWithin(a, r.geom, 0.01)
        UNION ALL
        SELECT 'entry', id, ST_Reverse(geom) FROM _hatch_road WHERE ST_DWithin(b, r.geom, 0.01)
    ) w ON true
    UNION ALL
    SELECT k.ring_id, k.centre, k.kind, k.first_id, k.ids || n.id, ST_MakeLine(k.geom, n.geom)
    FROM walk k
    JOIN LATERAL (
        SELECT id, g AS geom
        FROM (
            SELECT id, geom AS g FROM _hatch_road WHERE k.kind = 'exit' AND ST_DWithin(a, ST_EndPoint(k.geom), 0.01)
            UNION ALL
            SELECT id, ST_Reverse(geom) FROM _hatch_road WHERE k.kind = 'entry' AND ST_DWithin(b, ST_EndPoint(k.geom), 0.01)
        ) c
        WHERE id <> ALL (k.ids)
        -- straight on
        ORDER BY cos(ST_Azimuth(ST_StartPoint(g), ST_PointN(g, 2))
                   - ST_Azimuth(ST_PointN(k.geom, -2), ST_EndPoint(k.geom))) DESC
        LIMIT 1
    ) n ON true
    WHERE ST_Length(k.geom) < metres(:'roundabout_hatch_max_length'::double precision) AND cardinality(k.ids) < 10
)
SELECT DISTINCT ON (ring_id, kind, first_id) ring_id, centre, kind, first_id,
    ST_LineSubstring(geom, 0, LEAST(1, metres(:'roundabout_hatch_max_length'::double precision) / ST_Length(geom))) AS geom
FROM walk
ORDER BY ring_id, kind, first_id, cardinality(ids) DESC;

-- Entry and exit of the same arm: mutually nearest
DROP TABLE IF EXISTS _hatch_pair;
CREATE TEMP TABLE _hatch_pair AS
SELECT row_number() OVER () AS pair_id, q.*
FROM (
    SELECT e.ring_id, e.geom AS entry, x.geom AS exit,
        row_number() OVER (PARTITION BY e.ring_id, e.first_id ORDER BY d.dist) AS re,
        row_number() OVER (PARTITION BY e.ring_id, x.first_id ORDER BY d.dist) AS rx,
        ST_Azimuth(e.centre, ST_Centroid(ST_Collect(ST_EndPoint(e.geom), ST_EndPoint(x.geom)))) AS axis
    FROM _hatch_arm e
    JOIN _hatch_arm x ON x.ring_id = e.ring_id AND x.kind = 'exit'
    CROSS JOIN LATERAL (
        SELECT ST_Distance(ST_LineInterpolatePoint(e.geom, LEAST(1, metres(15) / ST_Length(e.geom))),
                           ST_LineInterpolatePoint(x.geom, LEAST(1, metres(15) / ST_Length(x.geom)))) AS dist
    ) d
    WHERE e.kind = 'entry' AND d.dist < metres(25)
) q
WHERE re = 1 AND rx = 1;

-- The hatching ends where a median begins: first distance from the ring at which the straight
-- line from entry to exit leaves the pavement or crosses a kerb (the ring itself does not count)
DROP TABLE IF EXISTS _hatch_reach;
CREATE TEMP TABLE _hatch_reach AS
WITH around AS MATERIALIZED (
    SELECT p.pair_id, p.entry, p.exit, b.box,
        (SELECT ST_Union(ST_Intersection(a.geom, b.box))
         FROM highway_area a JOIN _highway_road_area r ON r.area_highway = a."area:highway"
         WHERE a.geom && b.box) AS road,
        (SELECT ST_Union(ST_Intersection(k.geom, b.box)) FROM barrier_way k
         WHERE k.barrier = 'kerb' AND k.geom && b.box) AS kerb,
        (SELECT ST_Buffer(ST_ConvexHull(r.geom), metres(1)) FROM _hatch_ring r WHERE r.ring_id = p.ring_id) AS ring
    FROM _hatch_pair p
    CROSS JOIN LATERAL (SELECT ST_Expand(ST_Envelope(ST_Collect(p.entry, p.exit)), metres(1)) AS box) b
), cross_line AS (
    SELECT a.*, d, ST_Difference(ST_MakeLine(
        ST_LineInterpolatePoint(entry, LEAST(1, metres(d) / ST_Length(entry))),
        ST_LineInterpolatePoint(exit, LEAST(1, metres(d) / ST_Length(exit)))), ring) AS line
    FROM around a CROSS JOIN generate_series(1, :roundabout_hatch_max_length) AS d
)
SELECT pair_id, metres(min(d) - 1) AS reach
FROM cross_line
WHERE NOT ST_IsEmpty(line)
  AND (ST_Length(ST_Difference(line, road)) > metres(0.3) OR ST_Intersects(line, kerb))
GROUP BY pair_id;

DROP TABLE IF EXISTS _hatch_area;
CREATE TEMP TABLE _hatch_area AS
WITH zone AS MATERIALIZED (
    -- both ways plus the ring between them; the far end is closed straight
    SELECT p.pair_id, p.axis,
        -- never inside the ring (paved edge of the island)
        ST_Difference(ST_Buffer(ST_MakeValid(ST_MakePolygon(ST_AddPoint(l, ST_StartPoint(l)))), 0),
                      ST_ConvexHull(g.geom)) AS geom
    FROM _hatch_pair p
    JOIN _hatch_ring g USING (ring_id)
    LEFT JOIN _hatch_reach r USING (pair_id)
    CROSS JOIN LATERAL (
        SELECT ST_MakeLine(
            ST_LineSubstring(p.entry, 0, LEAST(1, COALESCE(r.reach / ST_Length(p.entry), 1))),
            ST_Reverse(ST_LineSubstring(p.exit, 0, LEAST(1, COALESCE(r.reach / ST_Length(p.exit), 1))))) AS l
    ) m
    -- right at the ring a median leaves no room for hatching
    WHERE r.reach IS NULL OR r.reach > metres(:'roundabout_hatch_min_reach'::double precision)
), used AS MATERIALIZED (
    SELECT z.*,
        (SELECT ST_Union(ST_Intersection(a.geom, ST_Envelope(z.geom)))
         FROM highway_area a JOIN _highway_road_area r ON r.area_highway = a."area:highway"
         WHERE a.geom && z.geom) AS road,
        (SELECT ST_Union(ST_Buffer(ST_Intersection(l.geom, ST_Expand(z.geom, metres(10))),
                                   metres(l.width / 2 + :'roundabout_hatch_lane_gap'::double precision)))
         FROM lanes l WHERE l.width > 0 AND l.geom && ST_Expand(z.geom, metres(5))) AS lane,
        (SELECT ST_Union(ST_Buffer(k.geom, metres(:'roundabout_hatch_lane_gap'::double precision)))
         FROM barrier_way k WHERE k.barrier = 'kerb' AND k.geom && z.geom) AS kerb,
        (SELECT ST_Union(g.geom) FROM landuse g WHERE g.class IN ('grass', 'grassland', 'garden', 'park', 'forest', 'flowerbed') AND g.geom && z.geom) AS green,
        (SELECT ST_Union(ST_Buffer(ST_ConvexHull(m.geom), metres(0.5)))
         FROM road_marking_polygon m
         WHERE m.road_marking IN ('zebra_stripe', 'surface_colour', 'cycle_crossing_square') AND m.geom && z.geom) AS crossing
    FROM zone z
    WHERE ST_Area(z.geom) > 1
), free AS (
    SELECT pair_id, axis, ST_Intersection(geom, road) AS g, lane, kerb, green, crossing FROM used WHERE road IS NOT NULL
), cut AS (
    SELECT pair_id, axis,
        ST_Difference(ST_Difference(ST_Difference(ST_Difference(g,
            COALESCE(lane, 'SRID=3857;POLYGON EMPTY')), COALESCE(kerb, 'SRID=3857;POLYGON EMPTY')),
            COALESCE(green, 'SRID=3857;POLYGON EMPTY')), COALESCE(crossing, 'SRID=3857;POLYGON EMPTY')) AS g
    FROM free
), opened AS (
    -- drop slivers
    SELECT pair_id, axis, (ST_Dump(ST_Buffer(ST_Buffer(g, metres(-:roundabout_hatch_min_width / 2.0)),
                                             metres(:roundabout_hatch_min_width / 2.0), 'join=mitre mitre_limit=3'))).geom AS geom
    FROM cut
)
SELECT row_number() OVER () AS id, pair_id, axis, ST_SimplifyPreserveTopology(geom, metres(0.05)) AS geom
FROM opened
WHERE ST_Area(geom) > power(metres(1), 2) * :'roundabout_hatch_min_area'::double precision;

-- Stripes lean so that following one leads back to the own lane (right-hand traffic)
INSERT INTO road_marking_polygon (osm_type, osm_id, source, road_marking, colour, layer, geom)
SELECT 'W', a.id, 'roundabout_hatch', 'roundabout_hatch', :'road_marking_opposite_colour', 0,
    ST_Multi(ST_CollectionExtract(ST_Union(
        ST_Difference(a.geom, ST_Buffer(a.geom, metres(-:roundabout_hatch_line))),
        COALESCE(ST_Intersection(a.geom, s.geom), 'SRID=3857;POLYGON EMPTY')), 3))
FROM _hatch_area a
CROSS JOIN LATERAL (
    SELECT ST_Centroid(a.geom) AS c, a.axis + pi() / 4 AS az,
        ST_Length(ST_BoundingDiagonal(a.geom)) / 2 + 1 AS r,
        metres(:roundabout_hatch_stripe + :roundabout_hatch_space) AS step
) k
CROSS JOIN LATERAL (
    SELECT ST_Union(ST_Buffer(ST_MakeLine(ST_Project(p, k.r, k.az), ST_Project(p, k.r, k.az + pi())),
                              metres(:roundabout_hatch_stripe / 2.0), 'endcap=flat')) AS geom
    FROM generate_series(-ceil(k.r / k.step)::int, ceil(k.r / k.step)::int) AS i
    CROSS JOIN LATERAL (SELECT ST_Translate(k.c, i * k.step * cos(k.az), -i * k.step * sin(k.az)) AS p) t
) s;
