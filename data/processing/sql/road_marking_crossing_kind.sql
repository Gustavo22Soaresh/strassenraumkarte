-- road_marking_crossing_kind.sql — which marking a crossing node gets (Brazil)
-- Depends on: crossing (osm_import.lua), highway (highway_preparation.sql)
-- Output: crossing."crossing:markings"; table cycle_crossing (painted cycleway crossings, drawn
--         in road_marking_crossing_cycleway.sql)
\i 'processing/sql/params/params.sql'

-- 1) Painted crossings on a cycleway only: red cycle crossing (unless tagged as zebra)
DROP TABLE IF EXISTS cycle_crossing;
CREATE TABLE cycle_crossing AS
SELECT c.osm_type, c.osm_id, c.layer, c.geom, p.width
FROM crossing c
CROSS JOIN LATERAL (
    SELECT max(h.width) AS width, bool_and(h.highway = 'cycleway') AS cycleway_only
    FROM highway h
    WHERE h.type = 'path' AND ST_DWithin(h.geom, c.geom, metres(0.1))
) p
WHERE p.cycleway_only
  AND COALESCE(c.crossing, '') <> 'zebra'
  AND (c."crossing:markings" = 'yes'
       OR (c."crossing:markings" IS NULL AND c.crossing IN ('uncontrolled', 'marked')));

-- 'dashes' lets road_marking_crossing.sql clip the lane markings inside the crossing
UPDATE crossing c SET "crossing:markings" = 'dashes'
FROM cycle_crossing y WHERE y.osm_id = c.osm_id;

-- 2) All other painted crossings: zebra
UPDATE crossing SET "crossing:markings" = 'zebra'
WHERE "crossing:markings" = 'yes'
   OR ("crossing:markings" IS NULL AND crossing IN ('uncontrolled', 'marked', 'zebra'));

-- 3) Footway crossing without any detail right beside a painted cycle crossing: zebra
UPDATE crossing c SET "crossing:markings" = 'zebra'
WHERE c.crossing IS NULL AND c."crossing:markings" IS NULL AND c.crossing_ref IS NULL
  AND EXISTS (
      SELECT 1 FROM cycle_crossing y
      WHERE ST_DWithin(y.geom, c.geom, metres(:'cycle_crossing_zebra_distance'::double precision)))
  AND EXISTS (
      SELECT 1 FROM highway h
      WHERE h.highway = 'footway' AND ST_DWithin(h.geom, c.geom, metres(0.1)));
