// Screenshot + contrast check for the "orbit" landing prototype.
// Run from the repo root:  node site/explore/orbit/_shots.js
// Serves the repo over http on 127.0.0.1, then for each size: above-the-fold shot,
// scroll the whole page (lazy media + observers fire), full-page shot, and a
// pixel-measured contrast check of every text run against what is actually behind it.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const ROOT = process.cwd();
const OUT = path.join(__dirname, '_shots');
const PAGE = '/site/explore/orbit/';
fs.mkdirSync(OUT, { recursive: true });

const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png',
  '.jpg': 'image/jpeg', '.webm': 'video/webm', '.mp4': 'video/mp4', '.woff2': 'font/woff2', '.svg': 'image/svg+xml' };
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split('?')[0]);
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(ROOT, p);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end('404'); return; }
  res.writeHead(200, { 'Content-Type': TYPES[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
});

const SIZES = [
  { name: '1280x800', width: 1280, height: 800, dsf: 1 },
  { name: '1440x900', width: 1440, height: 900, dsf: 1 },
  { name: 'zoom200-1280', width: 640, height: 400, dsf: 2, light: true },
  { name: '393x852', width: 393, height: 852, dsf: 1, phone: true },
  { name: '320x640', width: 320, height: 640, dsf: 1, phone: true },
];


(async () => {
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = `http://127.0.0.1:${server.address().port}`;
  // show real scrollbars (Playwright hides them in headless by default) so the custom one is in the shots
  const browser = await chromium.launch({ ignoreDefaultArgs: ['--hide-scrollbars'] });
  const failures = [];
  const missing = new Set();
  for (const s of SIZES) {
    const ctx = await browser.newContext({ viewport: { width: s.width, height: s.height }, deviceScaleFactor: s.dsf, isMobile: !!s.phone, hasTouch: !!s.phone });
    const page = await ctx.newPage();
    page.on('response', (r) => { if (r.status() >= 400) missing.add(r.url().replace(base, '')); });
    page.on('pageerror', (e) => failures.push(`${s.name} JS error: ${e.message}`));
    await page.goto(base + PAGE, { waitUntil: 'load' });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(600);
    await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, `${s.name}-fold.png`) });
    // scroll the whole page so lazy clips and observers fire
    const h = await page.evaluate(() => document.documentElement.scrollHeight);
    for (let y = 0; y < h; y += Math.floor(s.height * 0.75)) {
      await page.evaluate((yy) => window.scrollTo(0, yy), y);
      await page.waitForTimeout(120);
    }
    // section shots at real size, scrollbar visible
    if (!s.light) {
      for (const id of ['landing', 'surface', 'ahead', 'download']) {
        await page.evaluate((i) => document.getElementById(i).scrollIntoView({ behavior: 'instant' }), id);
        await page.waitForTimeout(400);
        await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, `${s.name}-at-${id}.png`) });
      }
      await page.evaluate(() => window.scrollTo({ top: document.documentElement.scrollHeight, behavior: 'instant' }));
      await page.waitForTimeout(300);
      await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, `${s.name}-end.png`) });
    }
    await page.evaluate(() => window.scrollTo({ top: 0, behavior: 'instant' }));
    await page.waitForTimeout(500);
    const sw = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    if (sw > 0) failures.push(`${s.name}: horizontal scroll of ${sw}px`);
    await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, `${s.name}-full.png`), fullPage: true });
    const lazy = await page.evaluate(() => [...document.querySelectorAll('video')].filter((v) => v.hasAttribute('data-loaded')).length);
    console.log(`SHOT ${s.name} page height ${h}px, horizontal overflow ${sw}px, clips loaded after scroll ${lazy}`);
    if (s.phone) {
      // tap targets, and where the two download buttons land
      const t = await page.evaluate(() => {
        const small = [];
        document.querySelectorAll('a[href], button').forEach((el) => {
          const b = el.getBoundingClientRect(); const cs = getComputedStyle(el);
          if (!b.width || cs.visibility === 'hidden' || el.classList.contains('skip')) return;
          if (b.width < 44 || b.height < 44) small.push(`${el.textContent.trim().slice(0, 24)} ${Math.round(b.width)}x${Math.round(b.height)}`);
        });
        const dl = [...document.querySelectorAll('.hero .btn')].map((b) => Math.round(b.getBoundingClientRect().bottom));
        const v = document.querySelector('.hero__video');
        return { small, dl, ih: innerHeight, hero: { autoplay: v.autoplay, muted: v.muted, playsinline: v.playsInline, loaded: v.hasAttribute('data-loaded') } };
      });
      console.log(`PHONE ${s.name}: download buttons end at ${t.dl.join(', ')}px (screen ${t.ih}px), hero video ${JSON.stringify(t.hero)}`);
      if (t.small.length) failures.push(`${s.name} tap targets under 44px: ${t.small.join('; ')}`);
      if (Math.max(...t.dl) > 2 * t.ih) failures.push(`${s.name}: download buttons more than one scroll down`);
    }
    if (s.light) { await ctx.close(); continue; }

    // ---- contrast: every visible text run, measured against the real pixels behind it ----
    const runs = await page.evaluate(() => {
      const out = [];
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
      let n;
      while ((n = walker.nextNode())) {
        if (!n.nodeValue.trim()) continue;
        const el = n.parentElement;
        if (el.closest('script,style,.sr,.skip,[aria-hidden="true"]')) continue;
        const cs = getComputedStyle(el);
        if (cs.visibility === 'hidden' || cs.display === 'none') continue;
        const r = document.createRange(); r.selectNodeContents(n);
        const b = r.getBoundingClientRect();
        if (b.width < 2 || b.height < 2) continue;
        const m = cs.color.match(/\d+(\.\d+)?/g).map(Number);
        out.push({ text: n.nodeValue.trim().slice(0, 40), x: b.left + scrollX, y: b.top + scrollY, w: b.width, h: b.height,
          color: m.slice(0, 3), size: parseFloat(cs.fontSize), fixed: !!el.closest('.hud') });
      }
      return out;
    });
    // hide all text, capture the page once, and measure every run against the real pixels behind it
    await page.addStyleTag({ content: '*{color:transparent!important;text-shadow:none!important}' });
    await page.waitForTimeout(200);
    const bg = await page.screenshot({ fullPage: true, animations: 'disabled' });
    const results = await page.evaluate(async ({ b64, runs, dsf }) => {
      const img = new Image(); img.src = 'data:image/png;base64,' + b64; await img.decode();
      const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
      const g = c.getContext('2d', { willReadFrequently: true }); g.drawImage(img, 0, 0);
      const lin = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
      const L = (r, gg, b) => 0.2126 * lin(r) + 0.7152 * lin(gg) + 0.0722 * lin(b);
      return runs.map((r) => {
        const x = Math.max(0, Math.floor(r.x * dsf)), y = Math.max(0, Math.floor(r.y * dsf));
        const w = Math.max(1, Math.min(c.width - x, Math.ceil(r.w * dsf))), h = Math.max(1, Math.min(c.height - y, Math.ceil(r.h * dsf)));
        const d = g.getImageData(x, y, w, h).data;
        const lt = L(r.color[0], r.color[1], r.color[2]); const cs = [];
        for (let i = 0; i < d.length; i += 4) { const lb = L(d[i], d[i + 1], d[i + 2]); cs.push((Math.max(lt, lb) + 0.05) / (Math.min(lt, lb) + 0.05)); }
        cs.sort((a, b) => a - b);
        const p5 = cs[Math.floor(cs.length * 0.05)], med = cs[Math.floor(cs.length / 2)];
        return { ...r, p5, med, need: r.size >= 24 ? 3 : 4.5 };
      });
    }, { b64: bg.toString('base64'), runs, dsf: s.dsf });
    results.forEach((r) => { if (r.p5 < r.need) failures.push(`${s.name} contrast ${r.p5.toFixed(2)} (<${r.need}) "${r.text}"`); });
    results.sort((a, b) => a.p5 - b.p5);
    const lines = results.map((r) => `${r.p5.toFixed(2)}\t${r.med.toFixed(2)}\t${r.size}px\t${r.text}`);
    fs.writeFileSync(path.join(OUT, `${s.name}-contrast.tsv`), 'p5\tmedian\tsize\ttext\n' + lines.join('\n') + '\n');
    console.log(`CONTRAST ${s.name}: ${results.length} text runs, lowest p5 ${results[0].p5.toFixed(2)} ("${results[0].text}")`);
    console.log(lines.slice(0, 8).map((l) => '  ' + l).join('\n'));
    await ctx.close();
  }
  // reduced motion: posters only, no clip may load or play
  {
    const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, reducedMotion: 'reduce' });
    const page = await ctx.newPage();
    await page.goto(base + PAGE, { waitUntil: 'load' });
    const h = await page.evaluate(() => document.documentElement.scrollHeight);
    for (let y = 0; y < h; y += 600) { await page.evaluate((yy) => window.scrollTo(0, yy), y); await page.waitForTimeout(80); }
    const st = await page.evaluate(() => [...document.querySelectorAll('video')].map((v) => ({ src: v.currentSrc, paused: v.paused, net: v.networkState })));
    st.forEach((v, i) => { if (v.src || !v.paused) console.log(`  video ${i}: src=${v.src} paused=${v.paused} network=${v.net}`); });
    const bad = st.filter((v) => v.src || !v.paused).length;
    console.log(`REDUCED-MOTION ${st.length} videos, ${bad} loaded or playing`);
    if (bad) failures.push(`reduced motion: ${bad} video(s) loaded or playing`);
    await page.evaluate(() => window.scrollTo(0, 0));
    await page.screenshot({ animations: 'disabled', caret: 'hide', path: path.join(OUT, 'reduced-1280-fold.png') });
    await ctx.close();
  }
  await browser.close();
  server.close();
  const miss = [...missing];
  console.log(`MISSING (http >= 400): ${miss.length ? miss.join(', ') : 'none'}`);
  console.log(failures.length ? `SUMMARY: ${failures.length} problem(s)\n  ` + failures.join('\n  ') : 'SUMMARY: all checks passed');
})().catch((e) => { console.error(e); process.exit(1); });
