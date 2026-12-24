// Before/after shots of the public Colony page (lanes site-v024, site-030). Run on cloudtest from the repo root:
//   node site/explore/orbit/_cmp/shots-cmp.js
// First: bash site/explore/orbit/_cmp/shots-setup.sh (live clone + a browser that starts).
// Needs ./_live = a clone of the public project-colony-site repo (the deployed build = BEFORE).
// AFTER = the same tree with every file in ./after (next to this file) swapped in or added: the new build's index.html, orbit.css and new pictures.
// Not part of the site build (build.mjs copies only files the page references).
const http = require('http'); const fs = require('fs'); const path = require('path');
const { chromium } = require('playwright-core');
const LIVE = path.resolve('_live'); const AFTER_FILES = path.join(__dirname, 'after');
const OUT = path.resolve('cmpshots'); fs.mkdirSync(OUT, { recursive: true });
const TYPES = { '.html':'text/html','.css':'text/css','.js':'text/javascript','.png':'image/png','.jpg':'image/jpeg','.webp':'image/webp','.webm':'video/webm','.mp4':'video/mp4','.woff2':'font/woff2','.svg':'image/svg+xml','.json':'application/json' };
function serve(variant) {
  return http.createServer((req, res) => {
    let p = decodeURIComponent(req.url.split('?')[0]); if (p.endsWith('/')) p += 'index.html';
    let f = path.join(LIVE, p);
    if (variant === 'after') { const a = path.join(AFTER_FILES, p.slice(1)); if (fs.existsSync(a) && !fs.statSync(a).isDirectory()) f = a; }
    if (!(f.startsWith(LIVE) || f.startsWith(AFTER_FILES)) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end('404'); return; }
    res.writeHead(200, { 'Content-Type': TYPES[path.extname(f)] || 'application/octet-stream' }); fs.createReadStream(f).pipe(res);
  });
}
const SIZES = [ { n:'1920', w:1920, h:1080 }, { n:'1280', w:1280, h:720 }, { n:'393', w:393, h:852, m:true }, { n:'320', w:320, h:640, m:true } ];
const PARTS = [
  ['industry', '.row:has(video[poster*="play-day"])'],
  ['grow', '.row:has(img[src*="grow-v030"])'],
  ['explore', '.row:has(video[poster*="play-map"])'],
  ['diplomacy', '.row:has(img[src*="diplomacy-v030"])'],
  ['defend', '.row:has(img[src*="army"])'],
  ['today', '.today'],
  ['road', '.path'],
  ['also', '.also'],
  ['download', '.launch__panel'],
];
const fails = []; const boxes = {};
// Parts this refresh must not move: same x, width and height before and after.
const SAME = { night: '.row:has(video[poster*="play-night"])', build: '.row:has(video[poster*="play-build"])', explore: '.row:has(video[poster*="play-map"])', chains: '.chains', head: '.surface__head', panel: '.launch__panel h2' };
(async () => {
  const servers = {}; const bases = {};
  for (const v of ['before', 'after']) { servers[v] = serve(v); await new Promise((r) => servers[v].listen(0, '127.0.0.1', r)); bases[v] = 'http://127.0.0.1:' + servers[v].address().port; }
  const exe = fs.existsSync('.shots-browser') ? fs.readFileSync('.shots-browser', 'utf8').trim() : '';
  const browser = await chromium.launch({ ...(exe ? { executablePath: exe } : {}), args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  for (const v of ['before', 'after']) for (const s of SIZES) {
    const base = bases[v]; const tag = v + '-' + s.n;
    const ctx = await browser.newContext({ viewport: { width: s.w, height: s.h }, deviceScaleFactor: 1, isMobile: !!s.m, hasTouch: !!s.m });
    const page = await ctx.newPage(); const ext = []; const bad = [];
    page.on('request', (r) => { const u = r.url(); if (!u.startsWith(base) && !/^(data|blob):/.test(u)) ext.push(u); });
    page.on('response', (r) => { if (r.status() >= 400) bad.push(r.status() + ' ' + r.url()); });
    page.on('pageerror', (e) => fails.push(tag + ' pageerror ' + e.message));
    await page.goto(base + '/', { waitUntil: 'load' });
    await page.waitForTimeout(800);
    await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, tag + '-fold.png') });
    const H = await page.evaluate(() => document.documentElement.scrollHeight);
    for (let y = 0; y < H; y += Math.floor(s.h * 0.8)) { await page.evaluate((yy) => scrollTo(0, yy), y); await page.waitForTimeout(120); }
    await page.evaluate(() => scrollTo(0, 0)); await page.waitForTimeout(500);
    const info = await page.evaluate((parts) => {
      const de = document.documentElement; const W = de.clientWidth; const wide = [];
      for (const e of document.querySelectorAll('body *')) { const r = e.getBoundingClientRect(); if (r.width && (r.right > W + 1 || r.left < -1) && getComputedStyle(e).position !== 'fixed') { const cs = getComputedStyle(e.parentElement || e); if (cs.overflowX !== 'hidden' && cs.overflow !== 'hidden') wide.push((e.className || e.tagName) + ' ' + Math.round(r.left) + '..' + Math.round(r.right)); } }
      const clipped = [];
      for (const [, sel] of parts) { const el = document.querySelector(sel); if (!el) { clipped.push('missing ' + sel); continue; } for (const t of el.querySelectorAll('p,li,h3,figcaption,span')) { if (t.scrollWidth > t.clientWidth + 1 && getComputedStyle(t).overflow !== 'visible') clipped.push(sel + ' ' + t.textContent.slice(0, 40)); } }
      // Road-ahead labels: how far each label's right edge sits past its card's inner (content) edge.
      const labels = [];
      for (const st of document.querySelectorAll('.stage')) { const cs = getComputedStyle(st); const inner = st.getBoundingClientRect().right - parseFloat(cs.paddingRight) - parseFloat(cs.borderRightWidth); const card = st.getBoundingClientRect().right - parseFloat(cs.borderRightWidth); const n = st.querySelector('.stage__n'); if (!n) continue; const r = n.getBoundingClientRect(); labels.push(n.textContent + ':' + Math.round(r.right - inner) + '/' + Math.round(r.right - card)); }
      const today = document.querySelectorAll('.today li').length;
      const broken = [...document.querySelectorAll('.row img, .panel img')].filter((i) => !i.complete || !i.naturalWidth).map((i) => i.getAttribute('src'));
      return { broken, scrollW: de.scrollWidth, W, H: de.scrollHeight, wide: wide.slice(0, 15), clipped, labels, today };
    }, PARTS);
    console.log('SIZE ' + tag + ' scrollW=' + info.scrollW + ' clientW=' + info.W + ' H=' + info.H + ' today=' + info.today + ' labels(pastPad/pastBorder)=' + info.labels.join(',') + ' wide=' + JSON.stringify(info.wide) + ' clipped=' + JSON.stringify(info.clipped) + ' ext=' + ext.length + ' bad=' + JSON.stringify(bad));
    if (info.scrollW > info.W) fails.push(tag + ' horizontal overflow ' + info.scrollW + '>' + info.W);
    if (ext.length) fails.push(tag + ' external ' + ext.join(' '));
    if (bad.length) fails.push(tag + ' bad responses ' + bad.join(' '));
    if (v === 'before') info.clipped = info.clipped.filter((c) => !/missing .*(grow|diplomacy)-v030/.test(c));
    if (info.broken.length) fails.push(tag + ' pictures not loaded ' + info.broken.join(' '));
    if (info.clipped.length) fails.push(tag + ' clipped ' + info.clipped.join(' | '));
    if (v === 'after' && info.labels.some((l) => +l.split(':')[1].split('/')[1] > 0)) fails.push(tag + ' stage label past card border ' + info.labels.join(','));
    boxes[tag] = await page.evaluate((same) => { const o = {}; for (const k in same) { const e = document.querySelector(same[k]); const b = e && e.getBoundingClientRect(); o[k] = b ? [b.left, b.width, b.height].map((n) => Math.round(n * 10) / 10).join('/') : 'missing'; } return o; }, SAME);
    if (v === 'after') for (const k in SAME) { const was = boxes['before-' + s.n][k]; const now = boxes[tag][k]; console.log('SAME ' + s.n + ' ' + k + ' ' + was + ' -> ' + now); if (was !== now) fails.push(tag + ' moved ' + k + ' ' + was + ' -> ' + now); }
    await page.screenshot({ fullPage: true, animations: 'disabled', caret: 'hide', path: path.join(OUT, tag + '-full.png') });
    const hid = await page.evaluate(() => { if (document.activeElement) document.activeElement.blur(); let n = 0; for (const e of document.querySelectorAll('body *')) { const p = getComputedStyle(e).position; if (p === 'fixed' || p === 'sticky') { e.style.visibility = 'hidden'; n++; } } return n; });
    for (const [name, sel] of PARTS) { const l = page.locator(sel).first(); if (await l.count()) { await l.scrollIntoViewIfNeeded(); await page.waitForTimeout(250); await l.screenshot({ animations: 'disabled', path: path.join(OUT, tag + '-' + name + '.png') }); } }
    const texts = await page.evaluate((parts) => parts.map(([n, sel]) => { const el = document.querySelector(sel); return n + '=' + (el ? el.innerText.replace(/\s+/g, ' ').trim().length : -1); }), PARTS);
    console.log('PARTS ' + tag + ' hid=' + hid + ' textLen ' + texts.join(' '));
    await ctx.close();
    // Mobile full-page captures came out broken in site-v022 (page repeats). Second try without mobile emulation, same width.
    if (s.m) {
      const c2 = await browser.newContext({ viewport: { width: s.w, height: s.h }, deviceScaleFactor: 1 });
      const p2 = await c2.newPage(); await p2.goto(base + '/', { waitUntil: 'load' }); await p2.waitForTimeout(600);
      const H2 = await p2.evaluate(() => document.documentElement.scrollHeight);
      for (let y = 0; y < H2; y += Math.floor(s.h * 0.8)) { await p2.evaluate((yy) => scrollTo(0, yy), y); await p2.waitForTimeout(100); }
      await p2.evaluate(() => { scrollTo(0, 0); for (const e of document.querySelectorAll('body *')) { const p = getComputedStyle(e).position; if (p === 'fixed' || p === 'sticky') e.style.visibility = 'hidden'; } }); await p2.waitForTimeout(400);
      const H3 = await p2.evaluate(() => document.documentElement.scrollHeight);
      await p2.screenshot({ fullPage: true, animations: 'disabled', caret: 'hide', path: path.join(OUT, tag + '-full-desktopmode.png') });
      console.log('FULL2 ' + tag + ' scrollH=' + H3 + ' scrollW=' + (await p2.evaluate(() => document.documentElement.scrollWidth)));
      await c2.close();
    }
  }
  await browser.close(); for (const v in servers) servers[v].close();
  console.log(fails.length ? 'SHOTS FAIL (' + fails.length + '):\n  ' + fails.join('\n  ') : 'SHOTS OK: before+after x 4 sizes, no overflow, no bad responses, no external requests, no clipped text, stage labels inside their cards');
})().catch((e) => { console.error(e); console.log('SHOTS FAIL: crash'); process.exit(1); });
