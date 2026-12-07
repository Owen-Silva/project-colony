// Screenshot + contrast check for the nightcamp prototype. Run from the repo root:
//   node site/explore/nightcamp/_shots.js
// Serves site/ on 127.0.0.1, shoots 1280x800 and 1440x900 (fold + full page, after scrolling
// the whole page), a 200% zoom pass (640x400 @2x) and a reduced-motion pass, then measures
// text contrast against the pixels actually rendered behind each line of text.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const SITE = path.resolve(__dirname, '..', '..');
const OUT = path.join(__dirname, '_shots');
fs.mkdirSync(OUT, { recursive: true });

const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png',
  '.jpg': 'image/jpeg', '.webm': 'video/webm', '.mp4': 'video/mp4', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.md': 'text/plain' };

const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split('?')[0]);
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(SITE, p);
  if (!f.startsWith(SITE) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); return res.end('404'); }
  res.writeHead(200, { 'Content-Type': TYPES[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
});

async function scrollThrough(page) {
  const h = await page.evaluate(() => document.documentElement.scrollHeight);
  for (let y = 0; y < h; y += 300) { await page.evaluate((yy) => window.scrollTo(0, yy), y); await page.waitForTimeout(120); }
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await page.waitForTimeout(600);
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForTimeout(600);
}

async function contrast(page) {
  // 1. every visible run of text: its rects (page coords), colour, size
  const runs = await page.evaluate(() => {
    const out = [];
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    let n;
    while ((n = walker.nextNode())) {
      if (!n.nodeValue.trim()) continue;
      const el = n.parentElement;
      if (!el || el.closest('script,style,.visually-hidden,[hidden]')) continue;
      const cs = getComputedStyle(el);
      if (cs.visibility === 'hidden' || cs.display === 'none' || +cs.opacity === 0) continue;
      const r = document.createRange(); r.selectNodeContents(n);
      for (const b of r.getClientRects()) {
        if (b.width < 2 || b.height < 2 || b.bottom + scrollY < 0) continue;   // skip off-screen (the skip link until focused)
        out.push({ text: n.nodeValue.trim().slice(0, 40), color: cs.color, size: parseFloat(cs.fontSize),
          x: b.left + scrollX, y: b.top + scrollY, w: b.width, h: b.height });
      }
    }
    return out;
  });
  // 2. hide text, screenshot what's behind it
  await page.addStyleTag({ content: '*{color:transparent!important;text-decoration-color:transparent!important;caret-color:transparent!important}' });
  await page.waitForTimeout(200);
  const png = await page.screenshot({ fullPage: true });
  // 3. sample in the browser via canvas; worst-case contrast per run (5th percentile of pixels)
  return page.evaluate(async ({ b64, runs }) => {
    const img = new Image(); img.src = 'data:image/png;base64,' + b64; await img.decode();
    const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
    const g = c.getContext('2d'); g.drawImage(img, 0, 0);
    const lin = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
    const lum = (r, gg, b) => 0.2126 * lin(r) + 0.7152 * lin(gg) + 0.0722 * lin(b);
    const res = [];
    for (const run of runs) {
      const m = run.color.match(/[\d.]+/g).map(Number);
      const lt = lum(m[0], m[1], m[2]);
      const x = Math.max(0, Math.round(run.x)), y = Math.max(0, Math.round(run.y));
      const w = Math.min(c.width - x, Math.round(run.w)), h = Math.min(c.height - y, Math.round(run.h));
      if (w <= 0 || h <= 0) continue;
      const d = g.getImageData(x, y, w, h).data;
      const ratios = [];
      for (let i = 0; i < d.length; i += 4 * 3) {
        const lb = lum(d[i], d[i + 1], d[i + 2]);
        ratios.push((Math.max(lt, lb) + 0.05) / (Math.min(lt, lb) + 0.05));
      }
      ratios.sort((a, b) => a - b);
      const p5 = ratios[Math.floor(ratios.length * 0.05)], min = ratios[0];
      const need = run.size >= 24 ? 3 : 4.5;
      res.push({ text: run.text, size: run.size, y: Math.round(run.y), p5: +p5.toFixed(2), min: +min.toFixed(2), need, ok: p5 >= need });
    }
    return res;
  }, { b64: png.toString('base64'), runs });
}

(async () => {
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}/explore/nightcamp/`;
  // keep scrollbars visible (Playwright hides them by default) so the pixel scrollbar shows in the shots
  const browser = await chromium.launch({ ignoreDefaultArgs: ['--hide-scrollbars'] });
  const report = [];
  let failures = 0;

  const passes = [
    { name: '1280', viewport: { width: 1280, height: 800 }, dpr: 1, contrast: true },
    { name: '1440', viewport: { width: 1440, height: 900 }, dpr: 1, contrast: true },
    { name: 'zoom200', viewport: { width: 640, height: 400 }, dpr: 2, contrast: false },
    { name: '1280-reduced', viewport: { width: 1280, height: 800 }, dpr: 1, contrast: false, reduced: true },
  ];
  for (const p of passes) {
    const ctx = await browser.newContext({ viewport: p.viewport, deviceScaleFactor: p.dpr, reducedMotion: p.reduced ? 'reduce' : 'no-preference' });
    const page = await ctx.newPage();
    const external = [], errors = [], missing = [];
    page.on('request', (r) => { const u = r.url(); if (!u.startsWith(base.split('/explore')[0]) && !u.startsWith('data:')) external.push(u); });
    page.on('response', (r) => { if (r.status() >= 400) missing.push(r.status() + ' ' + r.url().replace(base, '')); });
    page.on('pageerror', (e) => errors.push(String(e)));
    page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
    await page.goto(base, { waitUntil: 'load' });
    await page.evaluate(() => document.fonts.ready);
    // a full-page screenshot grows the viewport, which would stretch the 100dvh hero; pin it to what a visitor sees
    await page.evaluate(() => { const h = document.querySelector('.hero'); const px = h.getBoundingClientRect().height;
      h.style.height = px + 'px'; h.style.minHeight = '0'; h.style.maxHeight = 'none'; });
    await page.waitForTimeout(800);
    await page.screenshot({ path: path.join(OUT, `${p.name}-fold-first.png`) });
    await scrollThrough(page);
    await page.screenshot({ path: path.join(OUT, `${p.name}-fold.png`) });
    await page.screenshot({ path: path.join(OUT, `${p.name}-full.png`), fullPage: true });
    const info = await page.evaluate(() => ({
      font: document.fonts.check('18px "Colony Pixel"'),
      hscroll: document.documentElement.scrollWidth > document.documentElement.clientWidth,
      height: document.documentElement.scrollHeight,
      videos: [...document.querySelectorAll('video')].map((v) => ({ src: v.currentSrc.split('/').pop() || '(none)', paused: v.paused })),
      h: [...document.querySelectorAll('h1,h2,h3,h4')].map((e) => e.tagName),
    }));
    report.push(`[${p.name}] font=${info.font} hscroll=${info.hscroll} height=${info.height}px headings=${info.h.join(',')}`);
    report.push(`[${p.name}] videos=${JSON.stringify(info.videos)}`);
    report.push(`[${p.name}] external requests=${external.length}${external.length ? ' ' + external.join(' ') : ''}`);
    if (missing.length) report.push(`[${p.name}] 4xx/5xx (videos are gitignored, expected in cloud): ${[...new Set(missing)].join(' | ')}`);
    if (errors.length) report.push(`[${p.name}] console/page errors: ${errors.join(' | ')}`);
    if (external.length) failures++;
    if (p.contrast) {
      const res = await contrast(page);
      const bad = res.filter((r) => !r.ok);
      failures += bad.length;
      const worst = [...res].sort((a, b) => a.p5 / a.need - b.p5 / b.need).slice(0, 8);
      report.push(`[${p.name}] CONTRAST: ${res.length} text runs, ${bad.length} below AA`);
      worst.forEach((r) => report.push(`   ${r.ok ? 'ok  ' : 'FAIL'} p5=${r.p5} min=${r.min} need=${r.need} ${r.size}px y=${r.y} "${r.text}"`));
    }
    await ctx.close();
  }
  await browser.close();
  server.close();
  const txt = report.join('\n');
  fs.writeFileSync(path.join(OUT, 'report.txt'), txt + '\n');
  console.log(txt);
  console.log(`SUMMARY: ${failures === 0 ? 'PASS' : 'FAIL'} (${failures} problems; shots in site/explore/nightcamp/_shots)`);
})().catch((e) => { console.error(e); process.exit(1); });
