"""Turn named OSM buildings (GeoJSON lines) into label points."""
import json
import sys

KEEP = {"name": "name", "addr:housename": "housename", "addr:street": "street",
        "addr:housenumber": "number", "building:levels": "levels", "building": "building",
        "amenity": "amenity", "shop": "shop"}


def centroid(ring):
    x0, y0 = ring[0]
    a = cx = cy = 0.0
    for (x1, y1), (x2, y2) in zip(ring, ring[1:]):
        x1, y1, x2, y2 = x1 - x0, y1 - y0, x2 - x0, y2 - y0
        c = x1 * y2 - x2 * y1
        a, cx, cy = a + c, cx + (x1 + x2) * c, cy + (y1 + y2) * c
    if not a:
        return [x0, y0], 0.0
    return [round(x0 + cx / (3 * a), 7), round(y0 + cy / (3 * a), 7)], abs(a) / 2


for line in open(sys.argv[1], encoding="utf-8"):
    f = json.loads(line)
    props = {new: f["properties"][old] for old, new in KEEP.items() if old in f["properties"]}
    if not ({"name", "housename", "number"} & props.keys()):
        continue
    polys = f["geometry"]["coordinates"]
    if f["geometry"]["type"] == "Polygon":
        polys = [polys]
    point, _ = max((centroid(p[0]) for p in polys), key=lambda r: r[1])
    print(json.dumps({"type": "Feature", "tippecanoe": {"minzoom": 16}, "properties": props,
                      "geometry": {"type": "Point", "coordinates": point}}, ensure_ascii=False))
