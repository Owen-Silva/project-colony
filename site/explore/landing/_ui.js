// Draws the page's frame/button PNGs (1 px = 1 art px) with a straight port of the game's own
// UI art code (ui/theme/ui_art.gd + game/art/px.gd + game/art/palette.gd), so the page wears the
// exact pieces the game draws at runtime. Run: node _ui.js  (writes ./ui/*.png). No dependencies.
'use strict';
const fs = require('fs'), path = require('path'), zlib = require('zlib');
const hex = (h, a = 1) => { h = h.replace('#', ''); return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16), Math.round(a * 255)]; };
const P = {
  INK: hex('#1d1728'), INK_SOFT: hex('#3a2c44'), WHITE: hex('#fff8ea'),
  GRASS: ['#2f5d43', '#4a8a46', '#6fae4c', '#9ccc5a', '#cfe07c'].map(c => hex(c)),
  LEAF: ['#1c3b3f', '#245a48', '#33804f', '#57a854', '#9bd164'].map(c => hex(c)),
  WATER: ['#1e3f6e', '#24609a', '#2f86b6', '#56b3cf', '#a8e6e4'].map(c => hex(c)),
  FIRE: ['#7a1f2a', '#d4432c', '#f2862e', '#ffc94a', '#fff3b8'].map(c => hex(c)),
  ROOF: ['#4a1f33', '#7e2c3a', '#b5443e', '#de7449', '#f4a868'].map(c => hex(c)),
  MOUNTAIN: ['#2a2638', '#463e55', '#675c72', '#8e8191', '#b9aaa8'].map(c => hex(c)),
  PARCHMENT: ['#a98a62', '#d3b885', '#ecd9ac', '#faf0d2'].map(c => hex(c)),
  UI_WOOD: ['#3a2130', '#5f3634', '#8a5640', '#b47c52', '#d9a56c'].map(c => hex(c)),
  BRASS: ['#5e3424', '#a3632a', '#dc9e36', '#ffd86b', '#fff3bf'].map(c => hex(c)),
};
const CLEAR = [0, 0, 0, 0];
const lerp = (a, b, t) => [0, 1, 2, 3].map(i => Math.round(a[i] + (b[i] - a[i]) * t));
const withA = (c, a) => [c[0], c[1], c[2], Math.round(a * 255)];

// --- Image ---------------------------------------------------------------------------------------
function img(w, h) { return { w, h, d: new Uint8ClampedArray(w * h * 4) }; }
const inside = (im, x, y) => x >= 0 && y >= 0 && x < im.w && y < im.h;
const get = (im, x, y) => { const i = (y * im.w + x) * 4; return [im.d[i], im.d[i + 1], im.d[i + 2], im.d[i + 3]]; };
const getA = (im, x, y) => inside(im, x, y) ? im.d[(y * im.w + x) * 4 + 3] / 255 : 0;
function set(im, x, y, c) { if (!inside(im, x, y)) return; const i = (y * im.w + x) * 4; im.d[i] = c[0]; im.d[i + 1] = c[1]; im.d[i + 2] = c[2]; im.d[i + 3] = c[3]; }
function over(dst, src) { // Godot Color.blend
  const sa = src[3] / 255, da = dst[3] / 255, a = sa + da * (1 - sa);
  if (a <= 0) return [0, 0, 0, 0];
  return [0, 1, 2].map(i => Math.round((src[i] * sa + dst[i] * da * (1 - sa)) / a)).concat([Math.round(a * 255)]);
}
function put(im, x, y, c) { if (!inside(im, x, y)) return; if (c[3] >= 255) set(im, x, y, c); else if (c[3] > 0) set(im, x, y, over(get(im, x, y), c)); }
function rect(im, x, y, w, h, c) { for (let yy = Math.max(0, y); yy < Math.min(im.h, y + h); yy++) for (let xx = Math.max(0, x); xx < Math.min(im.w, x + w); xx++) put(im, xx, yy, c); }
function paste(dst, src, x, y) { for (let yy = 0; yy < src.h; yy++) for (let xx = 0; xx < src.w; xx++) { const c = get(src, xx, yy); if (c[3] > 0 && inside(dst, x + xx, y + yy)) set(dst, x + xx, y + yy, over(get(dst, x + xx, y + yy), c)); } }
function dup(im) { return { w: im.w, h: im.h, d: new Uint8ClampedArray(im.d) }; }
function flipX(im) { const o = img(im.w, im.h); for (let y = 0; y < im.h; y++) for (let x = 0; x < im.w; x++) set(o, im.w - 1 - x, y, get(im, x, y)); return o; }
function flipY(im) { const o = img(im.w, im.h); for (let y = 0; y < im.h; y++) for (let x = 0; x < im.w; x++) set(o, x, im.h - 1 - y, get(im, x, y)); return o; }
function outline(im, ink, corners = false) {
  const src = dup(im);
  for (let y = 0; y < im.h; y++) for (let x = 0; x < im.w; x++) {
    if (getA(src, x, y) > 0.5) continue;
    let hit = getA(src, x - 1, y) > 0.5 || getA(src, x + 1, y) > 0.5 || getA(src, x, y - 1) > 0.5 || getA(src, x, y + 1) > 0.5;
    if (!hit && corners) hit = getA(src, x - 1, y - 1) > 0.5 || getA(src, x + 1, y - 1) > 0.5 || getA(src, x - 1, y + 1) > 0.5 || getA(src, x + 1, y + 1) > 0.5;
    if (hit) set(im, x, y, ink);
  }
}
function edgeLight(im, hi, lo) {
  const src = dup(im);
  for (let y = 0; y < im.h; y++) for (let x = 0; x < im.w; x++) {
    if (getA(src, x, y) < 0.5) continue;
    if (lo[3] > 0 && (getA(src, x, y + 1) < 0.5 || getA(src, x + 1, y) < 0.5)) set(im, x, y, lo);
    else if (hi[3] > 0 && (getA(src, x, y - 1) < 0.5 || getA(src, x - 1, y) < 0.5)) set(im, x, y, hi);
  }
}
function ellipse(im, cx, cy, rx, ry, c) {
  for (let y = Math.floor(cy - ry); y <= Math.ceil(cy + ry); y++) {
    const dy = (y + 0.5 - cy) / ry; if (Math.abs(dy) > 1) continue;
    const hw = rx * Math.sqrt(1 - dy * dy), x0 = Math.round(cx - hw), x1 = Math.round(cx + hw);
    if (x1 > x0) rect(im, x0, y, x1 - x0, 1, c);
  }
}
const LIGHT = (() => { const v = [-0.55, -0.7, 0.62], l = Math.hypot(...v); return v.map(a => a / l); })();
function shadedEllipse(im, cx, cy, rx, ry, ramp, lo = 0, hi = -1, flat = 0.35) {
  if (hi < 0) hi = ramp.length - 1; const steps = hi - lo + 1;
  for (let y = Math.floor(cy - ry); y <= Math.ceil(cy + ry); y++) for (let x = Math.floor(cx - rx); x <= Math.ceil(cx + rx); x++) {
    const nx = (x + 0.5 - cx) / rx, ny = (y + 0.5 - cy) / ry, r2 = nx * nx + ny * ny;
    if (r2 > 1 || !inside(im, x, y)) continue;
    let n = [nx, ny, Math.sqrt(1 - r2) + flat]; const ln = Math.hypot(...n); n = n.map(a => a / ln);
    const s = Math.min(Math.max((n[0] * LIGHT[0] + n[1] * LIGHT[1] + n[2] * LIGHT[2] + 0.15) / 1.15, 0), 0.999);
    set(im, x, y, ramp[Math.min(Math.max(lo + Math.floor(s * steps), lo), hi)]);
  }
}
function line(im, x0, y0, x1, y1, c) {
  const dx = Math.abs(x1 - x0), dy = -Math.abs(y1 - y0), sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1; let err = dx + dy;
  for (;;) { put(im, x0, y0, c); if (x0 === x1 && y0 === y1) break; const e2 = 2 * err; if (e2 >= dy) { err += dy; x0 += sx; } if (e2 <= dx) { err += dx; y0 += sy; } }
}
function hash3(a, b, c) { // exact port of game/art/px.gd hash3 (64-bit ints)
  const M = 0x7fffffffn; let h = (BigInt(a) * 374761393n + BigInt(b) * 668265263n + BigInt(c) * 2147483647n) & M;
  h = ((h ^ (h >> 13n)) * 1274126177n) & M; return Number((h ^ (h >> 16n)) & M);
}

// --- ui_art.gd ------------------------------------------------------------------------------------
const CUT1 = [1], CUT2 = [2, 1], CUT3 = [3, 2, 1];
function dist(w, h, cut) {
  const d = new Int32Array(w * h), BIG = 1 << 20;
  const dd = (x, y) => (x < 0 || y < 0 || x >= w || y >= h) ? 0 : d[y * w + x];
  for (let y = 0; y < h; y++) { const ry = Math.min(y, h - 1 - y), c = ry < cut.length ? cut[ry] : 0; for (let x = 0; x < w; x++) d[y * w + x] = (x >= c && x < w - c) ? BIG : 0; }
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const i = y * w + x; if (d[i]) d[i] = Math.min(d[i], Math.min(dd(x, y - 1), dd(x - 1, y)) + 1); }
  for (let y = h - 1; y >= 0; y--) for (let x = w - 1; x >= 0; x--) { const i = y * w + x; if (d[i]) d[i] = Math.min(d[i], Math.min(dd(x, y + 1), dd(x + 1, y)) + 1); }
  return { d, dd };
}
function plate(w, h, cut, bands) {
  const im = img(w, h), { d, dd } = dist(w, h, cut);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const k = d[y * w + x]; if (!k) continue;
    let band = bands[bands.length - 1], acc = 0;
    for (const b of bands) { if (!('t' in b)) { band = b; break; } acc += b.t; if (k <= acc) { band = b; break; } }
    let c = band.c;
    if (band.hi || band.lo) {
      if (dd(x, y - 1) < k) c = band.hi || c; else if (dd(x, y + 1) < k) c = band.lo || c;
      else if (dd(x - 1, y) < k) c = band.hi || c; else if (dd(x + 1, y) < k) c = band.lo || c;
    }
    set(im, x, y, c);
  }
  return im;
}
const ink = (t = 1) => ({ t, c: P.INK });
const wood = (t, l = 2) => ({ t, c: P.UI_WOOD[l], hi: P.UI_WOOD[Math.min(l + 1, 4)], lo: P.UI_WOOD[Math.max(l - 1, 0)] });
const inset = (c, shadow, lip) => ({ t: 1, c, hi: shadow, lo: lip });
const fill = c => ({ c });
function fourCorners(im, deco, x, y) {
  paste(im, deco, x, y); const fx = flipX(deco); paste(im, fx, im.w - x - deco.w, y);
  paste(im, flipY(deco), x, im.h - y - deco.h); paste(im, flipY(fx), im.w - x - deco.w, im.h - y - deco.h);
}
function rivet() { const r = img(2, 2); set(r, 0, 0, P.BRASS[4]); set(r, 1, 0, P.BRASS[3]); set(r, 0, 1, P.BRASS[3]); set(r, 1, 1, P.BRASS[1]); return r; }
function bracket(leg = 7) {
  const b = img(leg + 2, leg + 2); rect(b, 1, 1, leg, 2, P.BRASS[2]); rect(b, 1, 1, 2, leg, P.BRASS[2]);
  edgeLight(b, P.BRASS[4], P.BRASS[1]); set(b, 2, 2, P.BRASS[0]); outline(b, P.INK); return b;
}
function slot() {
  const im = plate(24, 24, CUT2, [ink(), wood(2, 3), { t: 1, c: P.INK_SOFT }, inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[2]), fill(P.PARCHMENT[2])]);
  for (const [x, y] of [[2, 2], [21, 2], [2, 21], [21, 21]]) set(im, x, y, P.BRASS[3]); return im;
}
function slotSelected() {
  const im = plate(28, 28, CUT3, [ink(), { t: 1, c: P.BRASS[3], hi: P.BRASS[4], lo: P.BRASS[2] }, { t: 2, c: P.BRASS[2], hi: P.BRASS[3], lo: P.BRASS[1] },
    { t: 1, c: P.INK_SOFT }, inset(P.PARCHMENT[3], P.PARCHMENT[2], P.PARCHMENT[3]), fill(P.PARCHMENT[3])]);
  set(im, 4, 2, P.WHITE); set(im, 3, 3, P.WHITE); set(im, 2, 4, P.WHITE); return im;
}
function slotBar() {
  const im = plate(32, 32, CUT3, [ink(), wood(3, 2), { t: 1, c: P.INK_SOFT }, inset(P.UI_WOOD[1], P.UI_WOOD[0], P.UI_WOOD[1]), fill(P.UI_WOOD[1])]);
  fourCorners(im, rivet(), 3, 3); return im;
}
function resourceBar() {
  const im = plate(24, 24, CUT2, [ink(), wood(2, 3), { t: 1, c: P.INK_SOFT }, inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[3]), fill(P.PARCHMENT[2])]);
  for (const [x, y] of [[2, 2], [21, 2], [2, 21], [21, 21]]) set(im, x, y, P.BRASS[3]); return im;
}
function gamePanel() {
  const w = 48, im = plate(w, w, CUT3, [ink(), wood(3, 2), { t: 1, c: P.INK_SOFT }, inset(P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[3]), fill(P.PARCHMENT[2])]);
  for (let y = 13; y < w - 13; y++) for (let x = 13; x < w - 13; x++) {
    const r = hash3(x, y, 77) % 100;
    if (r < 3) set(im, x, y, P.PARCHMENT[3]); else if (r < 5) set(im, x, y, lerp(P.PARCHMENT[1], P.PARCHMENT[2], 0.5));
  }
  fourCorners(im, bracket(7), 0, 0); return im;
}
// state: normal|hover|pressed|disabled; `face`/`lip` override = the page's one accent (brass download button).
function button(state, accent = false) {
  const w = 24, h = 21;
  let face = [P.UI_WOOD[3], P.UI_WOOD[4], P.UI_WOOD[2]], rim = P.INK, trim = true, lipC = P.UI_WOOD[0];
  if (state === 'hover') face = [P.UI_WOOD[4], P.BRASS[4], P.UI_WOOD[3]];
  if (state === 'pressed') face = [P.UI_WOOD[2], P.UI_WOOD[1], P.UI_WOOD[3]];
  if (state === 'disabled') { const g = P.MOUNTAIN[1]; face = [lerp(P.UI_WOOD[2], g, 0.55), lerp(P.UI_WOOD[3], g, 0.55), lerp(P.UI_WOOD[1], g, 0.55)]; rim = lerp(P.INK, P.MOUNTAIN[0], 0.3); trim = false; }
  if (accent) {
    lipC = P.BRASS[0];
    face = state === 'hover' ? [P.BRASS[4], P.WHITE, P.BRASS[3]] : state === 'pressed' ? [P.BRASS[2], P.BRASS[1], P.BRASS[3]] : [P.BRASS[3], P.BRASS[4], P.BRASS[2]];
  }
  const bands = [{ t: 1, c: rim }, { t: 1, c: face[0], hi: face[1], lo: face[2] }, fill(face[0])];
  const im = img(w, h), top = state === 'pressed' ? 1 : 0;
  paste(im, plate(w, h - top, CUT2, [{ t: 1, c: rim }, fill(trim ? lipC : rim)]), 0, top);
  const f = plate(w, h - 3, CUT2, bands);
  rect(f, 4, 3, w - 8, 1, lerp(face[0], accent ? P.BRASS[1] : P.UI_WOOD[1], 0.35));
  if (trim) {
    const cap = img(3, 3); const cc = accent ? [P.WHITE, P.BRASS[4], P.BRASS[2]] : [P.BRASS[4], P.BRASS[3], P.BRASS[2]];
    rect(cap, 0, 0, 3, 1, cc[1]); rect(cap, 0, 1, 1, 2, cc[2]); set(cap, 0, 0, cc[0]); fourCorners(f, cap, 1, 1);
  }
  paste(im, f, 0, top);
  return im;
}
function tooltip() { return plate(16, 16, CUT1, [ink(), { t: 1, c: P.PARCHMENT[3], hi: P.WHITE, lo: P.PARCHMENT[1] }, fill(P.PARCHMENT[3])]); }
function worldRow(state) {
  const w = 24, h = 16; let im = img(w, h);
  if (state === 'normal') rect(im, 2, h - 1, w - 4, 1, P.PARCHMENT[1]);
  if (state === 'hover') im = plate(w, h, CUT2, [{ t: 1, c: P.PARCHMENT[0] }, inset(P.PARCHMENT[3], P.WHITE, P.PARCHMENT[3]), fill(P.PARCHMENT[3])]);
  if (state === 'pressed') { im = plate(w, h, CUT2, [ink(), { t: 1, c: P.BRASS[3], hi: P.BRASS[4], lo: P.BRASS[2] }, fill(P.BRASS[4])]); rect(im, 3, 3, 2, h - 6, P.ROOF[2]); rect(im, 3, 3, 1, h - 6, P.ROOF[3]); }
  return im;
}
function consoleBox() {
  return plate(16, 16, CUT2, [{ t: 1, c: withA(P.INK, 0.9) }, { t: 1, c: withA(P.INK_SOFT, 0.8), hi: withA(P.UI_WOOD[2], 0.85), lo: withA(P.INK_SOFT, 0.8) }, fill(withA(P.INK, 0.78))]);
}

// --- Logo (UiArt.logo_image) -----------------------------------------------------------------------
const GLYPHS = {
  ' ': '...',
  C: '.###./#...#/#..../#..../#..../#...#/.###.', E: '#####/#..../#..../####./#..../#..../#####',
  J: '....#/....#/....#/....#/#...#/#...#/.###.', L: '#..../#..../#..../#..../#..../#..../#####',
  N: '#...#/##..#/#.#.#/#..##/#...#/#...#/#...#', O: '.###./#...#/#...#/#...#/#...#/#...#/.###.',
  P: '####./#...#/#...#/####./#..../#..../#....', R: '####./#...#/#...#/####./#.#../#..#./#...#',
  T: '#####/..#../..#../..#../..#../..#../..#..', Y: '#...#/#...#/.#.#./..#../..#../..#../..#..',
};
const SIZE = 9, ASCENT = 7;
function glyph(ch) { const rows = GLYPHS[ch].split('/'), w = Math.max(...rows.map(r => r.length)), g = img(w, SIZE); rows.forEach((r, y) => [...r].forEach((c, x) => { if (c === '#') set(g, x, y, [255, 255, 255, 255]); })); return g; }
function textImage(text, k) {
  const gs = [...text].map(glyph), w = Math.max(gs.reduce((a, g) => a + g.w + 1, 0) - 1, 0), im = img(w * k, SIZE * k); let x = 0;
  for (const g of gs) { for (let gy = 0; gy < g.h; gy++) for (let gx = 0; gx < g.w; gx++) if (getA(g, gx, gy) > 0.5) rect(im, (x + gx) * k, gy * k, k, k, [255, 255, 255, 255]); x += g.w + 1; }
  return im;
}
function logoLine(text, k, big) {
  const src = textImage(text, k), w = src.w, h = src.h, letters = img(w, h);
  const top = big ? P.BRASS[4] : P.PARCHMENT[3];
  const bands = big ? [P.BRASS[4], P.BRASS[3], P.BRASS[3], P.BRASS[2], P.FIRE[2], P.FIRE[1]] : [P.PARCHMENT[3], P.PARCHMENT[3], P.PARCHMENT[2], P.PARCHMENT[2], P.PARCHMENT[1], P.PARCHMENT[1]];
  const capH = ASCENT * k;
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { if (getA(src, x, y) < 0.5) continue; set(letters, x, y, bands[Math.min(Math.max(Math.floor(y * bands.length / capH), 0), bands.length - 1)]); }
  edgeLight(letters, big ? P.FIRE[4] : top, CLEAR);
  const shade = dup(letters);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (getA(shade, x, y) > 0.5 && getA(shade, x, y + 1) < 0.5) set(letters, x, y, big ? P.FIRE[0] : P.PARCHMENT[0]);
  const pad = 4, out = img(w + pad * 2, h + pad * 2 + 2), body = img(w + pad * 2, h + pad * 2 + 2);
  paste(body, letters, pad, pad); outline(body, P.INK, true); outline(body, P.INK, true);
  for (let y = 0; y < body.h; y++) for (let x = 0; x < body.w; x++) if (getA(body, x, y) > 0.5) put(out, x, y + 2, withA(P.INK, 0.55));
  paste(out, body, 0, 0); return out;
}
function logoEmblem() {
  const w = 40, h = 48, cx = 20, cy = 31, im = img(w, h);
  shadedEllipse(im, cx, cy, 15, 15, P.WATER, 1, 4);
  const land = img(w, h), W = [255, 255, 255, 255];
  ellipse(land, cx - 7, cy - 5, 6.5, 4.5, W); ellipse(land, cx + 4, cy + 7, 7.5, 4.5, W); ellipse(land, cx + 9, cy - 6, 3.5, 2.5, W); ellipse(land, cx - 9, cy + 6, 2.5, 2, W);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (getA(land, x, y) > 0.5 && getA(im, x, y) > 0.5) {
    const lit = (x - cx) + (y - cy) < -6, dark = (x - cx) + (y - cy) > 10; set(im, x, y, lit ? P.GRASS[4] : dark ? P.GRASS[1] : P.GRASS[3]);
  }
  rect(im, 11, 22, 3, 1, P.WATER[4]); rect(im, 10, 23, 1, 2, P.WATER[4]);
  rect(im, 19, 7, 2, 10, P.LEAF[2]); rect(im, 19, 7, 1, 10, P.LEAF[3]);
  shadedEllipse(im, 12.5, 8.5, 6.5, 3.5, P.LEAF, 2, 4); shadedEllipse(im, 27.5, 5.5, 6.5, 3.5, P.LEAF, 2, 4);
  line(im, 8, 9, 15, 8, P.LEAF[2]); line(im, 23, 6, 31, 5, P.LEAF[2]);
  outline(im, P.INK, true); outline(im, P.INK, false); return im;
}
function logoImage(text) {
  const lines = text.split('\n'), parts = lines.map((l, i) => logoLine(l, i === lines.length - 1 ? 5 : 3, i === lines.length - 1)), em = logoEmblem();
  let w = 0, h = 0; for (const p of parts) { w = Math.max(w, p.w); h += p.h - 2; }
  const im = img(w + em.w + 2, Math.max(h + 2, em.h)); let y = 0;
  for (const p of parts) { paste(im, p, em.w + 2 + Math.floor((w - p.w) / 2), y); y += p.h - 2; }
  paste(im, em, 0, im.h - em.h - 2); return im;
}

// Page ground: a 32x32 meadow tile in the game's GRASS ramp (flat base, scattered tufts and specks).
function grassTile() {
  const w = 32, im = img(w, w); rect(im, 0, 0, w, w, P.GRASS[1]);
  for (let y = 0; y < w; y++) for (let x = 0; x < w; x++) { const r = hash3(x, y, 11) % 100; if (r < 4) set(im, x, y, P.GRASS[2]); else if (r < 6) set(im, x, y, lerp(P.GRASS[1], P.GRASS[0], 0.5)); }
  for (const [x, y] of [[4, 6], [19, 3], [26, 17], [10, 22], [17, 28]]) { set(im, x, y, P.GRASS[3]); set(im, x + 2, y, P.GRASS[3]); set(im, x + 1, y - 1, P.GRASS[3]); set(im, x + 1, y, P.GRASS[2]); set(im, x, y + 1, P.GRASS[0]); set(im, x + 1, y + 1, P.GRASS[0]); set(im, x + 2, y + 1, P.GRASS[0]); }
  return im;
}

// --- PNG ---------------------------------------------------------------------------------------------
const CRC = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
const crc32 = b => { let c = 0xffffffff; for (const x of b) c = CRC[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
function chunk(type, data) { const len = Buffer.alloc(4); len.writeUInt32BE(data.length); const td = Buffer.concat([Buffer.from(type), data]); const c = Buffer.alloc(4); c.writeUInt32BE(crc32(td)); return Buffer.concat([len, td, c]); }
function png(im) {
  const raw = Buffer.alloc((im.w * 4 + 1) * im.h);
  for (let y = 0; y < im.h; y++) { raw[y * (im.w * 4 + 1)] = 0; Buffer.from(im.d.buffer, y * im.w * 4, im.w * 4).copy(raw, y * (im.w * 4 + 1) + 1); }
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(im.w, 0); ihdr.writeUInt32BE(im.h, 4); ihdr[8] = 8; ihdr[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0))]);
}

const out = path.join(__dirname, 'ui');
fs.mkdirSync(out, { recursive: true });
const pieces = {
  'btn-normal': button('normal'), 'btn-hover': button('hover'), 'btn-pressed': button('pressed'), 'btn-disabled': button('disabled'),
  'btn-gold': button('normal', true), 'btn-gold-hover': button('hover', true), 'btn-gold-pressed': button('pressed', true),
  'panel': gamePanel(), 'slot': slot(), 'slot-selected': slotSelected(), 'slot-bar': slotBar(), 'resource-bar': resourceBar(),
  'tooltip': tooltip(), 'row-hover': worldRow('hover'), 'row-selected': worldRow('pressed'), 'console': consoleBox(),
  'logo': logoImage('PROJECT\nCOLONY'), 'emblem': logoEmblem(), 'grass': grassTile(),
};
for (const [name, im] of Object.entries(pieces)) { fs.writeFileSync(path.join(out, name + '.png'), png(im)); console.log(name, im.w + 'x' + im.h); }
