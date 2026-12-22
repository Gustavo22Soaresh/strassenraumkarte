// Surface textures and hatches as fill patterns.
// A pattern is named "<texture>@<zoom>@<background>" and drawn when the map
// first needs it. Textures keep their size in metres, hatches keep their size
// on screen. The background is part of the pattern, so a polygon hides the
// texture of the one below it.
import { PX_PER_M } from "./scale.js";

const SIZE_M = {
  asphalt: 5, concrete: 4, grass: 14, gravel: 4, sand: 9, sett: 6, woodchips: 5,
  paving_stones: 2, water: 30, garden: 20, wetland: 30,
};
const HATCH = {
  // side of the repeated square (px), then how to draw it
  lines: [8, (c, s) => diagonal(c, s, 1, "rgba(90,98,112,.20)")],
  wide: [14, (c, s) => diagonal(c, s, 1.2, "rgba(140,105,70,.20)")],
  cross: [12, (c, s) => { diagonal(c, s, 1, "rgba(110,110,110,.12)"); c.setTransform(-1, 0, 0, 1, c.canvas.width, 0); diagonal(c, s, 1, "rgba(110,110,110,.12)"); }],
  dots: [10, (c, s) => {
    c.fillStyle = "rgba(95,125,70,.30)";
    for (const [x, y] of [[0.25, 0.25], [0.75, 0.75]]) { c.beginPath(); c.arc(x * s, y * s, s * 0.09, 0, 7); c.fill(); }
  }],
  plain: [8, () => {}],
};
function diagonal(c, s, width, color) {
  c.strokeStyle = color;
  c.lineWidth = (width * s) / 8;
  c.beginPath();
  for (const o of [-s, 0, s]) { c.moveTo(o - s, s * 2); c.lineTo(o + s * 2, -s); }
  c.stroke();
}

const files = {};
const load = (name) => (files[name] ??= new Promise((resolve, reject) => {
  const img = new Image();
  img.onload = () => resolve(img);
  img.onerror = () => reject(new Error(`texture ${name}`));
  img.src = `textures/${name}.webp`;
}));

export const patternResolver = (map) => async (id) => {
  let [name, zoom, background] = id.split("@");
  if (!background) return;
  // stones must have their real size: leave them out while too small to see
  if (["paving_stones", "sett"].includes(name) && SIZE_M[name] * PX_PER_M * 2 ** zoom < 12) name = "plain";
  const hatch = HATCH[name];
  const img = hatch ? null : await load(name);
  let css = hatch ? hatch[0] : SIZE_M[name] * PX_PER_M * 2 ** Number(zoom);
  while (css < 16 && !hatch) css *= 2;
  const width = Math.min(512, Math.max(4, Math.round(css * (window.devicePixelRatio || 1))));
  const height = img ? Math.max(4, Math.round((width * img.height) / img.width)) : width;
  const canvas = Object.assign(document.createElement("canvas"), { width, height });
  const ctx = canvas.getContext("2d");
  if (background !== "none") { ctx.fillStyle = background; ctx.fillRect(0, 0, width, height); }
  if (hatch) hatch[1](ctx, width);
  else {
    ctx.imageSmoothingQuality = "high";
    ctx.drawImage(img, 0, 0, width, height);
  }
  if (!map.hasImage(id)) map.addImage(id, ctx.getImageData(0, 0, width, height), { pixelRatio: width / css });
};

// fill-pattern expression: texture and background are expressions too
export const pattern = (texture, background) => {
  const at = (z) => ["image", ["concat", texture, `@${z}@`, background]];
  return ["step", ["zoom"], at(15), ...[16, 17, 18, 19, 20, 21, 22, 23, 24].flatMap((z) => [z, at(z)])];
};
