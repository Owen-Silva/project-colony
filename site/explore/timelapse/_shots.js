// Screenshot + contrast check for the timelapse prototype. Run from the repo root:
//   node site/explore/timelapse/_shots.js
// Serves site/ on 127.0.0.1, so the page's ../../assets paths resolve as they will on a static host.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const ROOT = path.resolve(__dirname, '..', '..');
const OUT = path.join(__dirname, '_shots');
fs.mkdirSync(OUT, { recursive: true });
const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.jpg': 'image/jpeg',
  '.webm': 'video/webm', '.mp4': 'video/mp4', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.md': 'text/plain' };

const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split('?')[0]);
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(ROOT, p);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); return res.end('404'); }
  res.writeHead(200, { 'content-type': TYPES[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
});

function lum(hex) {
  const c = hex.map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); });
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
function ratio(a, b) { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }

async function scrollAll(page) {
  const h = await page.evaluate(() => document.documentElement.scrollHeight);
  for (let y = 0; y < h; y += 300) { await page.evaluate(v => window.scrollTo(0, v), y); await page.waitForTimeout(120); }
  await page.waitForTimeout(2500);
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForTimeout(600);
}

(async () => {
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}/explore/timelapse/`;
  // keep scrollbars so the page's custom pixel scrollbar shows in the shots
  const browser = await chromium.launch({ ignoreDefaultArgs: ['--hide-scrollbars'] });
  const report = [];
  const runs = [
    { name: '1280', w: 1280, h: 800 },
    { name: '1440', w: 1440, h: 900 },
    { name: 'zoom200', w: 640, h: 400 },
    { name: '1280-reduced', w: 1280, h: 800, reduced: true },
  ];
  for (const r of runs) {
    const ctx = await browser.newContext({ viewport: { width: r.w, height: r.h }, reducedMotion: r.reduced ? 'reduce' : 'no-preference' });
    const page = await ctx.newPage();
    const missing = [];
    page.on('response', res => { if (res.status() >= 400 && !/\.(webm|mp4)$/.test(res.url())) missing.push(res.status() + ' ' + res.url()); });
    page.on('pageerror', e => missing.push('JS error: ' + e.message));
    await page.goto(base, { waitUntil: 'load' });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(500);
    if (!r.reduced) await page.screenshot({ path: path.join(OUT, `${r.name}-fold.png`) });
    if (r.name === '1280') {
      // catch the growth animation mid-way: jump so stop 03 enters the viewport, shoot during the reveal
      const y = await page.evaluate(() => document.querySelectorAll('.stop')[2].getBoundingClientRect().top + window.scrollY - 420);
      await page.evaluate(v => window.scrollTo(0, v), y);
      await page.waitForTimeout(380);
      await page.screenshot({ path: path.join(OUT, '1280-reveal-a.png') });
      await page.waitForTimeout(900);
      await page.screenshot({ path: path.join(OUT, '1280-reveal-b.png') });
      await page.evaluate(() => window.scrollTo(0, 0));
      await page.waitForTimeout(300);
    }
    await scrollAll(page);
    // full page shot without the fixed bar overlapping
    await page.addStyleTag({ content: '.bar{display:none!important}' });
    await page.screenshot({ path: path.join(OUT, `${r.name}-full.png`), fullPage: true });
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    const fontOk = await page.evaluate(() => document.fonts.check('18px "Colony Pixel"'));
    report.push(`[${r.name}] horizontal overflow: ${overflow}px; pixel font loaded: ${fontOk}; failed requests: ${missing.length ? missing.join(' | ') : 'none'}`);

    if (r.name === '1280') {
      const rows = await page.evaluate(() => {
        const out = [];
        const parse = s => { const m = s.match(/rgba?\(([^)]+)\)/); if (!m) return null; const p = m[1].split(',').map(Number); return { rgb: p.slice(0, 3), a: p.length > 3 ? p[3] : 1 }; };
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        const seen = new Set();
        while (walker.nextNode()) {
          const t = walker.currentNode; if (!t.textContent.trim()) continue;
          const el = t.parentElement; if (seen.has(el)) continue; seen.add(el);
          const cs = getComputedStyle(el); if (cs.visibility === 'hidden' || cs.display === 'none') continue;
          if (el.closest('.skip')) continue;
          let bg = null, n = el;
          while (!bg && n) {
            // text inside the fog sits on its solid parchment sheet (a tiled image, so it has no background-color)
            if (n.classList && n.classList.contains('fog')) { bg = { rgb: [235, 217, 169], a: 1, note: 'fog parchment' }; break; }
            const b = parse(getComputedStyle(n).backgroundColor); if (b && b.a >= 1) { bg = b; break; } n = n.parentElement;
          }
          out.push({ text: t.textContent.trim().slice(0, 40), fg: parse(cs.color).rgb, bg: bg ? bg.rgb : null, size: parseFloat(cs.fontSize), note: bg && bg.note || '' });
        }
        return out;
      });
      let fails = 0, min = 99;
      for (const row of rows) {
        if (!row.bg) { report.push(`  no solid background found: "${row.text}"`); continue; }
        const c = ratio(row.fg, row.bg); min = Math.min(min, c);
        const need = row.size >= 24 ? 3 : 4.5;
        if (c < need) { fails++; report.push(`  CONTRAST FAIL ${c.toFixed(2)} < ${need}: "${row.text}"`); }
      }
      report.push(`[contrast] ${rows.length} text elements checked, ${fails} below AA, lowest ${min.toFixed(2)}:1`);
    }
    await ctx.close();
  }
  await browser.close();
  server.close();
  const txt = report.join('\n');
  fs.writeFileSync(path.join(OUT, 'report.txt'), txt + '\n');
  console.log(txt);
})().catch(e => { console.error(e); process.exit(1); });
