// Cloud screenshot + contrast check for the landing prototype. Run from the repo root:
//   node site/explore/landing/_shots.js   (needs playwright-core + its chromium)
'use strict';
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright-core');
const ROOT = path.resolve(__dirname, '..', '..');          // site/
const OUT = path.join(__dirname, '_shots');
const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.jpg': 'image/jpeg', '.webm': 'video/webm', '.mp4': 'video/mp4', '.woff2': 'font/woff2' };
fs.mkdirSync(OUT, { recursive: true });

const server = http.createServer((req, res) => {
  const p = path.join(ROOT, decodeURIComponent(req.url.split('?')[0]));
  if (!p.startsWith(ROOT) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) {
    const idx = path.join(p, 'index.html');
    if (fs.existsSync(idx)) { res.writeHead(200, { 'content-type': 'text/html' }); return fs.createReadStream(idx).pipe(res); }
    res.writeHead(404); return res.end('404');
  }
  res.writeHead(200, { 'content-type': TYPES[path.extname(p)] || 'application/octet-stream' });
  fs.createReadStream(p).pipe(res);
});

function lum([r, g, b]) { const f = c => { c /= 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); }
function ratio(a, b) { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }

(async () => {
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port + '/explore/landing/';
  const browser = await chromium.launch({ ignoreDefaultArgs: ['--hide-scrollbars'] });   // show the custom scrollbar
  const report = [];
  for (const [w, h] of [[1280, 800], [1440, 900], [640, 400]]) {
    const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: w === 640 ? 2 : 1 });
    const external = [], missing = [], errors = [];
    page.on('request', r => { if (!r.url().startsWith('http://127.0.0.1')) external.push(r.url()); });
    page.on('response', r => { if (r.status() >= 400) missing.push(r.status() + ' ' + r.url().replace(base, '')); });
    page.on('pageerror', e => errors.push(String(e)));
    page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
    await page.goto(base, { waitUntil: 'load' });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(1500);
    const tag = w + 'x' + h + (w === 640 ? '-zoom200' : '');
    await page.screenshot({ path: path.join(OUT, tag + '-fold.png') });
    await page.evaluate(() => window.scrollTo(0, 2400)); await page.waitForTimeout(600);
    await page.screenshot({ path: path.join(OUT, tag + '-mid-scrollbar.png') });
    await page.evaluate(() => window.scrollTo(0, 0)); await page.waitForTimeout(200);
    // scroll the whole page so lazy media and reveals trigger
    const total = await page.evaluate(() => document.documentElement.scrollHeight);
    for (let y = 0; y < total; y += Math.floor(h * 0.6)) { await page.evaluate(yy => window.scrollTo(0, yy), y); await page.waitForTimeout(250); }
    await page.waitForTimeout(800);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.waitForTimeout(400);
    await page.screenshot({ path: path.join(OUT, tag + '-full.png'), fullPage: true });
    if (w === 1280) {
      // interaction states: pick hotbar slot 6, hover a tech, filter the news, focus ring on download
      await page.click('.slot[data-b="smelter"]');
      await page.locator('#build').screenshot({ path: path.join(OUT, tag + '-build-smelter.png') });
      await page.hover('.tech:nth-of-type(8)');
      await page.locator('#research').screenshot({ path: path.join(OUT, tag + '-research-hover.png') });
      await page.click('.filters [data-g="space"]');
      await page.locator('#road').screenshot({ path: path.join(OUT, tag + '-road-space.png') });
      for (const [sel, name] of [['#town', 'town'], ['#survive', 'survive'], ['#world', 'world'], ['#install', 'install'], ['.foot', 'footer']]) await page.locator(sel).screenshot({ path: path.join(OUT, tag + '-' + name + '.png') });
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.keyboard.press('Tab'); await page.keyboard.press('Tab');
      await page.screenshot({ path: path.join(OUT, tag + '-focus.png') });
    }
    const info = await page.evaluate(() => {
      const parse = c => { const m = c.match(/[\d.]+/g); return m ? m.map(Number) : [0, 0, 0, 0]; };
      const out = [];
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      const seen = new Set();
      while (walker.nextNode()) {
        const n = walker.currentNode; if (!n.textContent.trim()) continue;
        const el = n.parentElement; if (seen.has(el)) continue; seen.add(el);
        const cs = getComputedStyle(el); if (cs.visibility === 'hidden' || cs.display === 'none' || el.closest('[hidden],.sr-only,.skip')) continue;
        const r = el.getBoundingClientRect(); if (!r.width || !r.height) continue;
        let bg = null, e = el;
        while (e) { const c = parse(getComputedStyle(e).backgroundColor); if (c.length === 3 || c[3] >= 0.99) { bg = c.slice(0, 3); break; } e = e.parentElement; }
        const shadowInk = /rgb\(29, 23, 40\)/.test(cs.textShadow);
        out.push({ text: n.textContent.trim().slice(0, 40), fg: parse(cs.color).slice(0, 3), bg, bgFrom: e ? (e.className || e.tagName) : 'none', shadowInk });
      }
      const wide = [...document.querySelectorAll('body *')].filter(e => { const r = e.getBoundingClientRect(); return r.right > innerWidth + 1 && r.width > 0 && !e.closest('.tree-wrap'); }).slice(0, 6).map(e => (e.className || e.tagName) + ':' + Math.round(e.getBoundingClientRect().right));
      return { wide, out, font: document.fonts.check('18px "PC Pixel"'), scrollW: document.documentElement.scrollWidth, vw: innerWidth };
    });
    const rows = info.out.map(o => ({ ...o, ratio: o.bg ? ratio(o.fg, o.bg) : null, vsOutline: o.shadowInk ? ratio(o.fg, [29, 23, 40]) : null }));
    const low = rows.filter(r => r.ratio !== null && r.ratio < 4.5 && !(r.vsOutline >= 4.5));
    report.push(`== ${tag}: font loaded=${info.font} scrollWidth=${info.scrollW} viewport=${info.vw} overflowing=${info.wide.join(', ')}`);
    report.push(`text nodes checked=${rows.length} min ratio=${Math.min(...rows.filter(r => r.ratio).map(r => r.ratio)).toFixed(2)} below 4.5 (no ink outline)=${low.length}`);
    low.slice(0, 15).forEach(r => report.push(`  LOW ${r.ratio.toFixed(2)} "${r.text}" fg=${r.fg} bg=${r.bg} from=${r.bgFrom}`));
    rows.filter(r => r.vsOutline).slice(0, 4).forEach(r => report.push(`  outlined "${r.text}" vs fill ${r.ratio && r.ratio.toFixed(2)} vs ink outline ${r.vsOutline.toFixed(2)}`));
    rows.filter(r => /Land on a frontier|Free early|Expect bugs|Download for/.test(r.text)).forEach(r => report.push(`  hero "${r.text}" ${r.ratio && r.ratio.toFixed(2)} over ${r.bgFrom}`));
    report.push(`external requests=${external.length} ${external.slice(0, 5).join(' ')}`);
    report.push(`missing (4xx)=${missing.length} ${[...new Set(missing)].join(' | ')}`);
    report.push(`page errors=${errors.length} ${errors.slice(0, 5).join(' | ')}`);
    await page.close();
  }
  await browser.close(); server.close();
  fs.writeFileSync(path.join(OUT, 'report.txt'), report.join('\n') + '\n');
  console.log(report.join('\n'));
  console.log('SHOTS DONE');
})().catch(e => { console.error(e); process.exit(1); });
