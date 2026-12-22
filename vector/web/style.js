// Map style: the Straßenraumkarte look (style/strassenraumkarte.qgz) for MapLibre.
// Widths and sizes are ground metres, like in the QGIS project.

import { pattern } from "./textures.js";
import { PX_PER_M } from "./scale.js";

const grow = (value, factor = 1) => {
  const at = (z) => ["*", value, PX_PER_M * 2 ** z * factor];
  return ["interpolate", ["exponential", 2], ["zoom"], 10, at(10), 24, at(24)];
};
const m = (metres) => grow(metres);
const get = (k) => ["get", k];
const is = (k, ...v) => ["match", ["get", k], v, true, false];

// highway_area colours by kind of way and surface (same table as in QGIS)
const SURFACES = [
  ["compacted", "gravel", "fine_gravel", "pebblestone"], ["grass"], ["sand"], ["woodchips"],
  ["ground", "dirt", "earth", "unpaved"], ["grass_paver"], ["wood"], ["metal"], ["stone"],
];
const bySurface = (...c) =>
  ["match", ["coalesce", get("surface"), ""], ...SURFACES.flatMap((s, i) => [s, c[i]]), c[9]];
const service = bySurface("#E0E0E0", "#C6D3BC", "#E0D7BA", "#D3C4AA", "#D6CFC4", "#CFD6CA", "#DBCFBF", "#D7D8DB", "#D3D3CF", "#C6C6C6");
const roadColor = ["match", get("kind"),
  "road", bySurface("#D0D0D0", "#A8BE96", "#D6C692", "#BEA476", "#C4B8A4", "#B7C4AE", "#CDB89A", "#C5C8CC", "#BEBEB8", "#A8A8A7"),
  "pedestrian", bySurface("#DDDDDD", "#C1CFB5", "#DED4B3", "#CFBEA1", "#D3CBBE", "#CBD3C5", "#D9CBB8", "#D4D5D8", "#CFCFCB", "#C1C1C1"),
  "service", service,
  "cycleway", bySurface("#E3E3E3", "#C6D4C9", "#DCD8C7", "#D0C8BA", "#D3D2D0", "#CDD7D5", "#D8D2CB", "#D4D9E3", "#D0D4DA", "#C6CAD1"),
  "sidewalk", bySurface("#F3F3EC", "#E6E9DD", "#EDEBDC", "#E9E6D8", "#EAE9DF", "#E8EAE0", "#ECE9DD", "#EAEBE4", "#E9E9E2", "#E6E6DF"),
  "path", bySurface("#EFEFE8", "#DFE5D4", "#EAE7D3", "#E5DECC", "#E6E3D7", "#E3E6DA", "#E8E3D5", "#E6E7E1", "#E5E5DC", "#DFDFD8"),
  ["parking", "parking_space", "parking_two_wheel"], "#DBDDE1",
  "traffic_island", "#EDEDED",
  service];

const landuseColor = ["match", get("class"),
  ["park", "allotments", "cemetery"], "#d8ecc4",
  ["grass", "recreation_ground", "village_green", "dog_park", "greenery", "flowerbed", "tree_pit", "bbq", "biergarten"], "#cbdfb5",
  ["grassland", "meadow", "heath", "orchard", "plant_nursery", "vineyard", "greenhouse_horticulture"], "#c6d9b2",
  ["forest", "wood", "trees", "scrub", "shrub", "shrubbery"], "#bcd4a4",
  "garden", "#c5d9af",
  ["playground", "fitness_station", "miniature_golf", "traffic_park"], "#dce6cb",
  "schoolyard", "#e1e3bd",
  ["school", "kindergarten", "college", "community_centre", "social_facility"], "#ede6e0",
  ["sand", "beach", "dune"], "#e3e6c0",
  "swimming_pool", "#cac7ed",
  "parking", "#dbdde1",
  ["fuel", "fire_station", "car_rental"], "#e8e8e8",
  ["farmland", "brownfield", "ground", "bare_ground"], "#d8dacf",
  ["railway", "gravel", "quarry", "landfill", "scree"], "#dddddd",
  "rgba(0,0,0,0)"];

const pitchColor = ["case",
  ["in", "red", ["coalesce", get("colour"), ""]], "#dbc1b9",
  ["in", "blue", ["coalesce", get("colour"), ""]], "#bfcbdb",
  ["in", "green", ["coalesce", get("colour"), ""]], "#c6d7c0",
  is("surface", "sand"), "#e3dcb9",
  is("surface", "clay", "tartan"), "#dbc1b9",
  is("surface", "grass", "artificial_turf"), "#c9dbb6",
  "#d1d7c6"];

// Textures by surface; where nothing is mapped, by kind of area
const surfaceTexture = (fallback) => ["match", ["coalesce", get("surface"), ""],
  ["asphalt", "paved", "rubber", "tartan", "artificial_turf"], "asphalt",
  ["concrete", "concrete:plates", "concrete:lanes", "grass_paver"], "concrete",
  ["paving_stones", "brick"], "paving_stones",
  ["sett", "cobblestone", "unhewn_cobblestone"], "sett",
  ["compacted", "gravel", "fine_gravel", "pebblestone"], "gravel",
  ["sand", "ground", "dirt", "earth", "unpaved", "clay"], "sand",
  "grass", "grass",
  "woodchips", "woodchips",
  fallback];
const roadTexture = ["match", get("kind"),
  ["road", "service"], surfaceTexture("asphalt"),
  ["parking", "parking_space", "parking_two_wheel"], surfaceTexture("lines"),
  surfaceTexture("plain")];
const landuseTexture = surfaceTexture(["match", get("class"),
  ["park", "allotments", "cemetery", "grass", "recreation_ground", "village_green", "dog_park", "greenery", "tree_pit",
    "grassland", "meadow", "heath", "orchard", "plant_nursery", "vineyard",
    "forest", "wood", "trees", "scrub", "shrub", "shrubbery"], "grass",
  ["garden", "flowerbed"], "garden",
  ["sand", "beach", "dune"], "sand",
  ["railway", "gravel", "quarry", "landfill", "scree"], "gravel",
  "swimming_pool", "water",
  "parking", "lines",
  ["playground", "fitness_station", "miniature_golf", "traffic_park"], "dots",
  ["school", "schoolyard", "kindergarten", "college", "community_centre", "social_facility"], "wide",
  ["construction", "brownfield", "fuel", "fire_station", "car_rental"], "cross",
  "plain"]);

const roadOrder = ["match", get("kind"), "path", 1, "sidewalk", 2, "cycleway", 3, ["parking", "parking_space"], 4, "service", 5, "road", 7, "traffic_island", 8, 6];
const landuseOrder = ["match", get("class"), ["park", "school", "college", "kindergarten", "recreation_ground"], 0, ["forest", "wood", "grassland", "grass", "garden"], 1, 2];

const paintColor = { "line-color": ["coalesce", get("colour"), "#ffffff"], "line-opacity": ["case", ["has", "colour"], 0.9, 0.67] };
const FONT = ["DejaVu Sans Condensed", "Arial Narrow", "Arial"];

// Everything that belongs to a street level is drawn once at ground level and
// once more for bridges (layer >= 1), so bridges cover what is below them.
function streetLayers(suffix, level) {
  const src = (id, type, layer, minzoom, extra) =>
    ({ id: id + suffix, type, source: "map", "source-layer": layer, minzoom, ...extra });
  const f = (...more) => ["all", level, ...more];
  const dash = (id, value, pattern) => src(id, "line", "marking", 16, {
    filter: f(value === null ? ["!", ["has", "dash"]] : is("dash", value)),
    paint: { ...paintColor, "line-width": m(get("width")), ...(pattern && { "line-dasharray": pattern }) },
  });
  return [
    src("road", "fill", "road", 12, {
      filter: level,
      layout: { "fill-sort-key": roadOrder },
      paint: { "fill-color": roadColor },
    }),
    src("road-texture", "fill", "road", 16, {
      filter: level,
      layout: { "fill-sort-key": roadOrder },
      paint: { "fill-pattern": pattern(roadTexture, roadColor) },
    }),
    src("steps", "line", "steps", 16, { filter: level, paint: { "line-color": "#b9b9b0", "line-width": m(get("width")), "line-dasharray": [0.12, 0.12] } }),
    src("stripe", "fill", "stripe", 16, { filter: level, paint: {
      "fill-color": ["match", ["coalesce", get("colour"), ""], "red", "#b5675a", "", "#ffffff", ["to-color", get("colour"), "#ffffff"]],
      "fill-opacity": ["match", ["coalesce", get("colour"), ""], "red", 0.8, 0.85],
    } }),
    src("kerb-shade", "line", "barrier", 17, {
      filter: f(is("barrier", "kerb")),
      paint: { "line-color": "#000000", "line-opacity": 0.13, "line-width": m(0.7), "line-offset": m(0.35), "line-blur": m(0.4) },
    }),
    src("kerb", "line", "barrier", 16, {
      filter: f(is("barrier", "kerb")),
      paint: { "line-color": ["match", ["coalesce", get("kerb"), ""], "flush", "#cccccc", "#7e7e7e"], "line-width": m(0.15) },
    }),
    dash("marking-solid", null),
    dash("marking-3", "3;3", [25, 25]),
    dash("marking-6", "6;6", [40, 40]),
    dash("marking-edge", "0.5;0.25", [4.17, 2.08]),
    src("arrow", "symbol", "arrow", 17, {
      filter: level,
      layout: {
        "icon-image": ["concat", "arrow-", get("arrow")],
        "icon-size": grow(get("length"), 1 / 160),
        "icon-rotate": get("direction"), "icon-rotation-alignment": "map", "icon-pitch-alignment": "map",
        "icon-allow-overlap": true, "icon-ignore-placement": true,
      },
      paint: { "icon-opacity": 0.67 },
    }),
  ];
}

const upper = [">=", ["coalesce", get("layer"), 0], 1];
const v = (id, type, layer, minzoom, extra) => ({ id, type, source: "map", "source-layer": layer, minzoom, ...extra });

export const style = (url) => ({
  version: 8,
  light: { anchor: "map", color: "#ffffff", intensity: 0.2, position: [1.3, 220, 40] },
  sources: { map: { type: "vector", url: `pmtiles://${url}`, attribution: '© <a href="https://www.openstreetmap.org/copyright">OpenStreetMap contributors</a> · estilo <a href="https://github.com/osmberlin/strassenraumkarte">Straßenraumkarte</a>' } },
  layers: [
    { id: "background", type: "background", paint: { "background-color": "#ededed" } },
    v("landuse", "fill", "landuse", 12, {
      layout: { "fill-sort-key": landuseOrder },
      paint: { "fill-color": landuseColor },
    }),
    v("landuse-texture", "fill", "landuse", 16, {
      filter: ["!", is("class", "commercial", "industrial", "retail", "residential")],
      layout: { "fill-sort-key": landuseOrder },
      paint: { "fill-pattern": pattern(landuseTexture, ["match", get("class"), "construction", "none", landuseColor]) },
    }),
    v("pitch", "fill", "pitch", 14, { paint: { "fill-color": pitchColor, "fill-outline-color": "#b9c2ab" } }),
    v("pitch-texture", "fill", "pitch", 16, { paint: { "fill-pattern": pattern(surfaceTexture("asphalt"), pitchColor) } }),
    v("water", "fill", "water", 12, { paint: { "fill-color": "#cac7ed" } }),
    v("water-texture", "fill", "water", 16, { paint: { "fill-pattern": pattern("water", "#cac7ed") } }),
    v("waterway", "line", "waterway", 13, { paint: { "line-color": "#cac7ed", "line-width": m(["coalesce", get("width"), 2]) } }),
    ...streetLayers("", ["!", upper]),
    v("railway", "line", "railway", 13, { paint: { "line-color": "#808080", "line-width": m(1.6), "line-dasharray": [0.25, 0.3] } }),
    v("bridge", "fill", "bridge", 14, { paint: { "fill-color": "#dddddd", "fill-outline-color": "#bdbdbd" } }),
    ...streetLayers("-upper", upper),
    v("hedge", "line", "barrier", 15, { filter: is("barrier", "hedge", "fence;hedge", "hedge;fence"), paint: { "line-color": "#a7cd9d", "line-width": m(0.5) } }),
    v("barrier", "line", "barrier", 16, { filter: is("barrier", "fence", "wall", "gate", "chain"), paint: { "line-color": "#606060", "line-width": m(["match", get("barrier"), "wall", 0.3, 0.12]) } }),
    v("tree", "symbol", "tree", 15, {
      layout: {
        "icon-image": get("icon"), "icon-size": grow(get("d"), 1 / 128),
        "icon-pitch-alignment": "map", "icon-rotation-alignment": "map",
        "icon-allow-overlap": true, "icon-ignore-placement": true,
      },
      paint: { "icon-opacity": 0.5 },
    }),
    v("shade", "fill", "shade", 15, { paint: { "fill-color": "#000000", "fill-opacity": 0.1, "fill-antialias": false } }),
    v("building", "fill", "building", 12, { paint: { "fill-color": "#f4e7e5" } }),
    v("roof", "fill", "roof", 16, {
      paint: { "fill-color": ["case", is("class", "flat"), "#f4e7e5", ["interpolate", ["linear"], ["coalesce", get("shade"), 0], 0, "#fff1ef", 1, "#cdc2c0"]], "fill-opacity": ["interpolate", ["linear"], ["zoom"], 16, 0, 16.5, 1] },
    }),
    v("roofline", "line", "roofline", 16, { paint: { "line-color": "#808080", "line-opacity": 0.4, "line-width": ["interpolate", ["exponential", 2], ["zoom"], 16, 0.15, 18, 0.45, 20, 1.2] } }),
    v("building-3d", "fill-extrusion", "building", 14, {
      layout: { visibility: "none" },
      paint: { "fill-extrusion-color": "#f4e7e5", "fill-extrusion-height": ["max", ["coalesce", get("height"), 0], 0.1], "fill-extrusion-opacity": 0.95 },
    }),
    v("feature", "circle", "feature", 17, {
      paint: { "circle-color": ["match", get("class"), "street_lamp", "#f0d98a", "drinking_water", "#a396d9", "#bababa"], "circle-stroke-color": "#808080", "circle-stroke-width": 0.5, "circle-radius": m(0.45), "circle-pitch-alignment": "map" },
    }),
    v("bus-stop", "symbol", "bus_stop", 15, {
      layout: { "icon-image": "bus_stop", "icon-size": ["interpolate", ["linear"], ["zoom"], 15, 0.14, 17, 0.24, 20, 0.5], "icon-allow-overlap": true },
      paint: { "icon-opacity": 0.9 },
    }),
    v("street-label", "symbol", "street_label", 14, {
      filter: ["any", ["all", is("zoom", "low"), ["<", ["zoom"], 17]], ["all", is("zoom", "high"), [">=", ["zoom"], 17]]],
      layout: { "symbol-placement": "line", "text-field": get("name"), "text-font": FONT, "text-size": ["interpolate", ["linear"], ["zoom"], 14, 10, 17, 12, 20, 18], "text-letter-spacing": 0.03 },
      paint: { "text-color": ["match", get("class"), ["main", "minor"], "#ffffff", "#707070"], "text-halo-color": ["match", get("class"), ["main", "minor"], "rgba(140,140,139,.9)", "rgba(240,240,236,.9)"], "text-halo-width": 1.2 },
    }),
    v("building-label", "symbol", "building_label", 16.5, {
      layout: { "text-field": ["coalesce", get("name"), get("housename"), get("number")], "text-font": FONT, "text-size": ["interpolate", ["linear"], ["zoom"], 16.5, 9, 20, 14], "text-max-width": 7, "text-padding": 4 },
      paint: { "text-color": "#8b6d68", "text-halo-color": "rgba(255,246,244,.9)", "text-halo-width": 1.1 },
    }),
    v("place-label", "symbol", "place_label", 12, {
      maxzoom: 16.5,
      layout: { "text-field": get("name"), "text-font": FONT, "text-size": ["match", get("place"), "town", 16, "suburb", 14, 12], "symbol-sort-key": ["match", get("place"), "town", 0, "suburb", 1, 2], "text-max-width": 8 },
      paint: { "text-color": "#505050", "text-halo-color": "rgba(255,255,255,.85)", "text-halo-width": 1.6 },
    }),
  ],
});
