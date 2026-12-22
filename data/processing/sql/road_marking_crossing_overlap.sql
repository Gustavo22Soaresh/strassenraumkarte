-- road_marking_crossing_overlap.sql — zebra crossings must not be painted twice
-- Depends on: road_marking_polygon (road_marking_crossing.sql, road_marking_buffer_marking.sql), crossing

-- 1) Same crossing drawn from its node and from its way: keep the way
DELETE FROM road_marking_polygon n
USING road_marking_polygon w
WHERE n.road_marking = 'zebra_stripe' AND n.source = 'crossing_generic'
  AND w.road_marking = 'zebra_stripe' AND w.source = 'crossing_way'
  AND COALESCE(n.layer, 0) = COALESCE(w.layer, 0)
  AND n.geom && w.geom
  AND (ST_Area(ST_Intersection(n.geom, w.geom)) > 0.5 * LEAST(ST_Area(n.geom), ST_Area(w.geom))
       -- second node on the same way: the zebra of the way already covers it
       OR EXISTS (SELECT 1 FROM crossing c
                  WHERE c.osm_id = n.osm_id AND ST_DWithin(ST_ConvexHull(w.geom), c.geom, metres(0.5))));

-- 2) One node per carriageway without a median: each crossing keeps the stripes closest to its node
UPDATE road_marking_polygon z
SET geom = k.geom
FROM (
    SELECT s.osm_id, ST_Multi(ST_Collect(s.stripe)) AS geom
    FROM (
        SELECT a.osm_id, a.layer, c.geom AS node, (ST_Dump(a.geom)).geom AS stripe
        FROM road_marking_polygon a
        JOIN crossing c ON c.osm_id = a.osm_id
        WHERE a.road_marking = 'zebra_stripe' AND a.source = 'crossing_generic'
          AND EXISTS (
              SELECT 1 FROM road_marking_polygon b
              WHERE b.road_marking = 'zebra_stripe' AND b.source = 'crossing_generic'
                AND b.osm_id <> a.osm_id AND COALESCE(b.layer, 0) = COALESCE(a.layer, 0)
                AND ST_Intersects(a.geom, b.geom))
    ) s
    WHERE NOT EXISTS (
        SELECT 1
        FROM road_marking_polygon b
        JOIN crossing o ON o.osm_id = b.osm_id
        WHERE b.road_marking = 'zebra_stripe' AND b.source = 'crossing_generic'
          AND b.osm_id <> s.osm_id AND COALESCE(b.layer, 0) = COALESCE(s.layer, 0)
          AND ST_DWithin(b.geom, s.node, metres(15))
          AND ST_Distance(ST_Centroid(s.stripe), o.geom) < ST_Distance(ST_Centroid(s.stripe), s.node))
    GROUP BY s.osm_id
) k
WHERE z.osm_id = k.osm_id AND z.road_marking = 'zebra_stripe' AND z.source = 'crossing_generic';
