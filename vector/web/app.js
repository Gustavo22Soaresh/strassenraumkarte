import * as maplibregl from "./lib/maplibre-gl.mjs";
import { style } from "./style.js";
import { patternResolver } from "./textures.js";

const FILE = "sudoeste.pmtiles";
const BOUNDS = [-47.9485, -15.8111, -47.9084, -15.7801];

maplibregl.addProtocol("pmtiles", new pmtiles.Protocol().tile);

// Icons: ready before the map starts, at the size the style expects.
const drawIcon = (url, width, height) =>
  new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => {
      const c = Object.assign(document.createElement("canvas"), { width, height });
      const ctx = c.getContext("2d");
      ctx.imageSmoothingQuality = "high";
      ctx.drawImage(img, 0, 0, width, height);
      resolve(ctx.getImageData(0, 0, width, height));
    };
    img.onerror = () => reject(new Error(`icon ${url}`));
    img.src = url;
  });
const pad = (n) => String(n).padStart(2, "0");
const ICONS = [
  ...Array.from({ length: 19 }, (_, i) => [`broadleaved${pad(i + 1)}`, `icons/broadleaved${pad(i + 1)}.png`, 128, 128]),
  ...Array.from({ length: 6 }, (_, i) => [`needleleaved${pad(i + 1)}`, `icons/needleleaved${pad(i + 1)}.png`, 128, 128]),
  ["bus_stop", "icons/bus_stop.svg", 64, 64],
  ...["left", "left;right", "left;through", "merge_to_left", "merge_to_right", "reverse", "right", "slight_left",
    "slight_left;through", "slight_right", "through", "through;right", "through;slight_right"]
    .map((a) => [`arrow-${a}`, `icons/arrows/${a.replaceAll(";", "+")}.svg`, 48, 160]),
];
const images = await Promise.all(ICONS.map(async ([name, url, w, h]) => {
  try { return [name, await drawIcon(url, w, h)]; } catch (err) { console.error(err); return null; }
}));

const map = new maplibregl.Map({
  container: "map",
  style: style(new URL(FILE, location.href).href),
  center: [-47.9254, -15.7975],
  zoom: 17,
  minZoom: 12,
  maxZoom: 24,
  maxPitch: 70,
  maxBounds: [BOUNDS[0] - 0.03, BOUNDS[1] - 0.03, BOUNDS[2] + 0.03, BOUNDS[3] + 0.03],
  hash: true,
});
window.map = map;
map.setMissingStyleImageResolver(patternResolver(map));
map.on("style.load", () => images.forEach((i) => i && !map.hasImage(i[0]) && map.addImage(...i)));
map.addControl(new maplibregl.NavigationControl({ visualizePitch: true }), "top-right");
map.addControl(new maplibregl.ScaleControl({ maxWidth: 120 }), "bottom-left");

const showError = (text) => {
  const box = document.getElementById("error");
  box.textContent = text;
  box.hidden = false;
};
map.on("error", (e) => {
  console.error(e.error);
  if (String(e.error?.message || "").match(/pmtiles|magic|fetch|status/i)) {
    showError("Não foi possível carregar os dados do mapa. Verifique se o arquivo sudoeste.pmtiles foi gerado e recarregue a página.");
  }
});

// Layer switches
const GROUPS = {
  "Texturas e hachuras": ["landuse-texture", "pitch-texture", "water-texture", "road-texture", "road-texture-upper"],
  "Árvores": ["tree"],
  "Meio-fio": ["kerb", "kerb-shade", "kerb-upper", "kerb-shade-upper"],
  "Marcações na pista": ["marking-solid", "marking-3", "marking-6", "marking-edge", "arrow", "stripe"].flatMap((l) => [l, `${l}-upper`]),
  "Prédios": ["shade", "building", "roof", "roofline"],
  "Paradas de ônibus": ["bus-stop"],
  "Nomes": ["street-label", "building-label", "place-label"],
};
const off = new Set();
let is3d = false;
const applyVisibility = () => {
  for (const [name, ids] of Object.entries(GROUPS)) {
    for (const id of ids) {
      const flat = is3d && ["roof", "roofline", "shade"].includes(id);
      map.setLayoutProperty(id, "visibility", off.has(name) || flat ? "none" : "visible");
    }
  }
  map.setLayoutProperty("building-3d", "visibility", is3d && !off.has("Prédios") ? "visible" : "none");
};
const box = document.getElementById("layers");
for (const name of Object.keys(GROUPS)) {
  const label = document.createElement("label");
  const input = Object.assign(document.createElement("input"), { type: "checkbox", checked: true });
  input.addEventListener("change", () => { off[input.checked ? "delete" : "add"](name); applyVisibility(); });
  label.append(input, name);
  box.append(label);
}
const b3d = document.getElementById("b3d");
b3d.addEventListener("click", () => {
  is3d = !is3d;
  b3d.setAttribute("aria-pressed", is3d);
  b3d.textContent = is3d ? "Voltar ao mapa plano" : "Ver prédios em 3D";
  applyVisibility();
  map.easeTo({ pitch: is3d ? 55 : 0, bearing: is3d ? -25 : 0, duration: matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 900 });
});

// Click: what is this?
const PT = {
  primary: "Via principal", secondary: "Via secundária", tertiary: "Via coletora", residential: "Rua local", service: "Via de serviço",
  trunk: "Via expressa", unclassified: "Via local", footway: "Calçada ou caminho", path: "Caminho", cycleway: "Ciclovia", pedestrian: "Área de pedestres",
  parking: "Estacionamento", parking_space: "Vaga", steps: "Escada", traffic_island: "Ilha",
  asphalt: "asfalto", concrete: "concreto", "concrete:plates": "placas de concreto", paved: "pavimentado", paving_stones: "bloquete", sett: "paralelepípedo",
  grass: "grama", sand: "areia", ground: "terra", dirt: "terra", unpaved: "sem pavimento", compacted: "solo compactado",
  park: "Parque", grassland: "Gramado", garden: "Jardim", playground: "Parquinho", fitness_station: "Academia ao ar livre", swimming_pool: "Piscina",
  forest: "Área arborizada", wood: "Mata", school: "Escola", recreation_ground: "Área de lazer", fuel: "Posto de combustível", dog_park: "Parcão",
  soccer: "futebol", tennis: "tênis", basketball: "basquete", volleyball: "vôlei", beachvolleyball: "vôlei de praia", multi: "poliesportiva", athletics: "atletismo",
};
const pt = (x) => PT[String(x).replace(/_link$/, "")] || String(x).replaceAll("_", " ");
const num = (x) => Number(x).toLocaleString("pt-BR", { maximumFractionDigits: 1 });
const DESCRIBE = {
  "bus-stop": (p) => [p.name || "Parada de ônibus", p.name && { Tipo: "Parada de ônibus" }],
  "building-label": (p) => [p.name || p.housename || p.number, { Endereço: [p.street, p.number].filter(Boolean).join(", "), Andares: p.levels }],
  building: (p) => ["Prédio", { Altura: p.height > 0 && `${num(p.height)} m` }],
  tree: (p) => ["Árvore", { Copa: `${num(p.d)} m`, Altura: p.h && `${num(p.h)} m`, Gênero: p.genus }],
  road: (p) => [p.name || pt(p.highway || p.kind), { Tipo: p.name && pt(p.highway), Piso: p.surface && pt(p.surface) }],
  pitch: (p) => ["Quadra esportiva", { Esporte: p.sport && p.sport.split(";").map(pt).join(", "), Piso: p.surface && pt(p.surface) }],
  landuse: (p) => [p.name || pt(p.class), { Tipo: p.name && pt(p.class) }],
};
DESCRIBE["road-upper"] = DESCRIBE.road;
DESCRIBE["building-3d"] = DESCRIBE.building;
const clickable = Object.keys(DESCRIBE);
map.on("click", (e) => {
  const hit = map.queryRenderedFeatures(e.point, { layers: clickable })[0];
  if (!hit) return;
  const [title, rows] = DESCRIBE[hit.layer.id](hit.properties);
  const el = document.createElement("div");
  el.append(Object.assign(document.createElement("strong"), { textContent: title }));
  const dl = document.createElement("dl");
  for (const [k, val] of Object.entries(rows || {})) {
    if (!val) continue;
    dl.append(Object.assign(document.createElement("dt"), { textContent: k }), Object.assign(document.createElement("dd"), { textContent: val }));
  }
  if (dl.children.length) el.append(dl);
  new maplibregl.Popup({ maxWidth: "280px" }).setLngLat(e.lngLat).setDOMContent(el).addTo(map);
});
