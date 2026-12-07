// Animated-sprite check for the "orbit" landing prototype (the shots harness freezes animation; this doesn't).
// Run from the repo root:  node site/explore/orbit/_anim_check.js
// At 1280x800: for each animated sprite (.fx), reads its running animation (duration, steps, playback rate),
// takes screenshot pairs 50 ms apart of the horizon and the Build row, and checks every sprite's shown frame
// advances. Also checks reduced motion leaves every sprite on frame 0 with no animation running.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const ROOT = process.cwd();
const OUT = path.join(__dirname, '_anim');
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

// what each sprite's frame is, from its background-position and frame width
const STATE = () => Array.from(document.querySelectorAll('.fx')).filter((e) => e.offsetParent).map((e) => {
  const cs = getComputedStyle(e);
  const w = parseFloat(cs.width);
  const a = e.getAnimations()[0];
  return { cls: e.className.replace(/\bfx\b ?/, ''), frame: Math.round(Math.abs(parseFloat((cs.backgroundPositionX.match(/[\d.]+px/) || ['0'])[0])) / w),
    pos: cs.backgroundPositionX,
    dur: a ? a.effect.getComputedTiming().duration : 0, rate: a ? a.playbackRate : 0, n: cs.getPropertyValue('--n').trim(),
    timing: cs.animationTimingFunction };
});

(async () => {
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const url = `http://127.0.0.1:${server.address().port}/site/explore/orbit/`;
  const browser = await chromium.launch();
  const fails = [];
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 } });
  const page = await ctx.newPage();
  await page.goto(url, { waitUntil: 'load' });
  for (const [sel, name] of [['.horizon', 'horizon'], ['.row__sprites', 'build-row']]) {
    await page.locator(sel).scrollIntoViewIfNeeded();
    await page.waitForTimeout(700);
    const box = await page.locator(sel).boundingBox();
    const clip = { x: 0, y: Math.max(0, box.y - 80), width: 1280, height: Math.min(800 - Math.max(0, box.y - 80), box.height + 120) };
    const seen = {};
    for (let i = 0; i < 4; i++) {
      const a = await page.evaluate(STATE);
      await page.screenshot({ clip, path: path.join(OUT, `${name}-${i}-a.png`) });
      const t0 = Date.now();
      await page.waitForTimeout(50);
      const b = await page.evaluate(STATE);
      await page.screenshot({ clip, path: path.join(OUT, `${name}-${i}-b.png`) });
      console.log(`${name} pair ${i} (${Date.now() - t0} ms apart): ` + a.map((s, k) => `${s.cls} ${s.frame}->${b[k].frame}`).join(', '));
      if (i === 0) console.log('  computed background-position-x: ' + a.map((s) => s.pos).join(' | '));
      a.forEach((s, k) => { if (s.frame !== b[k].frame) seen[s.cls] = true; });
      await page.waitForTimeout(37 * (i + 1));   // change phase between pairs
    }
    const st = await page.evaluate(STATE);
    for (const s of st) {
      console.log(`  ${s.cls}: ${s.n} frames over ${s.dur} ms at rate ${s.rate.toFixed(3)} = ${(s.n * 1000 / s.dur * s.rate).toFixed(2)} FPS, ${s.timing}`);
      if (!seen[s.cls]) fails.push(`${name}: ${s.cls} never advanced`);
    }
  }
  await ctx.close();

  const rctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, reducedMotion: 'reduce' });
  const rp = await rctx.newPage();
  await rp.goto(url, { waitUntil: 'load' });
  await rp.locator('.horizon').scrollIntoViewIfNeeded();
  await rp.waitForTimeout(400);
  const r = await rp.evaluate(STATE);
  const moving = r.filter((s) => s.frame !== 0 || s.dur);
  console.log(`reduced motion: ${r.length} sprites, ${moving.length} not still on frame 0`);
  if (moving.length) fails.push(`reduced motion: ${moving.map((s) => s.cls).join(', ')} moving`);
  await rctx.close();

  await browser.close();
  server.close();
  console.log(fails.length ? `FAIL anim check: ${fails.join('; ')}` : 'PASS anim check: every animated sprite advances; reduced motion holds frame 0');
  process.exit(fails.length ? 1 : 0);
})();
