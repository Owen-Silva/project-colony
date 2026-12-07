// Orbit port check, browser side (run by cloud_orbit.sh on a Linux runner; headless Chromium, WebGL2 on
// SwiftShader). node port_frames.js <siteroot> <refdir> <outdir> <cpu.txt>
//   1. for every ref_<W>x<H>.json the Godot pass wrote: renders the page's port (orbit-hero.js) at the same
//      window size and loop times into <outdir>/port_<W>x<H>_t<t>.png (+ port_<W>x<H>.json: ship state).
//   2. loads the real page at 1440x900 and measures the hero's cost: JS ms per frame (OrbitHero.stats),
//      renderer main-thread busy time (CDP Performance), and CPU time of every Chromium process from /proc.
const http = require('http');
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright-core');

const [ROOT, REF, OUT, CPU] = process.argv.slice(2).map((p) => path.resolve(p));
const TYPES = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.png': 'image/png', '.jpg': 'image/jpeg',
  '.woff2': 'font/woff2', '.svg': 'image/svg+xml' };
const HARNESS = '<!doctype html><meta charset="utf-8"><body style="margin:0;background:#000">' +
  '<script src="/site/explore/orbit/orbit-hero.js"></script>';
const server = http.createServer((req, res) => {
  let p = decodeURIComponent(req.url.split('?')[0]);
  if (p === '/harness.html') { res.writeHead(200, { 'Content-Type': 'text/html' }); res.end(HARNESS); return; }
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(ROOT, p);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end('404'); return; }
  res.writeHead(200, { 'Content-Type': TYPES[path.extname(f)] || 'application/octet-stream' });
  fs.createReadStream(f).pipe(res);
});

function cpuTicks() { // { pid: { type, ticks } } for every chrome process
  const o = {};
  for (const pid of fs.readdirSync('/proc').filter((d) => /^\d+$/.test(d))) {
    try {
      const cmd = fs.readFileSync(`/proc/${pid}/cmdline`, 'utf8');
      if (!/chrom|headless_shell/i.test(cmd)) continue;
      const st = fs.readFileSync(`/proc/${pid}/stat`, 'utf8');
      const f = st.slice(st.lastIndexOf(')') + 2).split(' ');
      const m = cmd.match(/--type=([a-z-]+)/);
      o[pid] = { type: m ? m[1] : 'browser', ticks: +f[11] + +f[12] };
    } catch (e) { /* gone */ }
  }
  return o;
}

let base = '';
(async () => {
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${server.address().port}`;
  // 1. frames at the reference sizes and times: on SwiftShader (Chromium's software GPU, port/) and, when
  //    Chromium can be put on it, Mesa llvmpipe = the same software GPU the Godot references ran on (port_llvm/)
  const SW = ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'];
  const browser = await chromium.launch({ args: SW });
  await frames(browser, OUT, 'swiftshader');
  const tries = [[true, ['--use-angle=gl-egl', '--ignore-gpu-blocklist']], [true, ['--use-angle=gl', '--ignore-gpu-blocklist']],
    [false, ['--use-angle=gl', '--ignore-gpu-blocklist']], [false, ['--use-gl=egl', '--ignore-gpu-blocklist']]];
  for (const [headless, args] of tries) {
    let b2;
    try { b2 = await chromium.launch({ headless, args }); } catch (e) { console.log(`PORT llvmpipe try ${headless} ${args}: launch failed ${e.message.split(String.fromCharCode(10))[0]}`); continue; }
    const ok = await frames(b2, OUT + '_llvm', `try headless=${headless} ${args.join(' ')}`, /llvmpipe/i);
    await b2.close();
    if (ok) break;
  }
  await part2(browser);
})().catch((e) => { console.error('PORT FAIL', e); process.exit(1); });

async function frames(browser, OUTDIR, label, want) {
  const probe = await browser.newPage();
  await probe.goto(base + '/harness.html');
  const renderer = await probe.evaluate(() => {
    const g = document.createElement('canvas').getContext('webgl2');
    if (!g) return 'no webgl2';
    const e = g.getExtension('WEBGL_debug_renderer_info');
    return e ? g.getParameter(e.UNMASKED_RENDERER_WEBGL) : g.getParameter(g.RENDERER);
  });
  await probe.close();
  console.log(`PORT ${label}: WebGL2 renderer = ${renderer}`);
  if (want && !want.test(renderer)) return false;
  fs.mkdirSync(OUTDIR, { recursive: true });
  const refs = fs.readdirSync(REF).filter((f) => /^ref_\d+x\d+\.json$/.test(f));
  for (const rj of refs) {
    const info = JSON.parse(fs.readFileSync(path.join(REF, rj), 'utf8'));
    const [W, H] = info.viewport.map(Math.round);
    const ctx = await browser.newContext({ viewport: { width: 400, height: 300 }, deviceScaleFactor: 1 });
    const page = await ctx.newPage();
    page.on('pageerror', (e) => console.log(`PORT JS error: ${e.message}`));
    await page.goto(base + '/harness.html');
    const states = [];
    for (const fr of info.frames) {
      const r = await page.evaluate(async ({ W, H, t }) => {
        if (!window.__scene) {
          const c = document.createElement('canvas');
          c.width = W; c.height = H;
          document.body.appendChild(c);
          window.__gl = c.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false, preserveDrawingBuffer: true });
          const ims = await OrbitHero.loadImages(location.origin + '/site/explore/orbit/');
          window.__scene = OrbitHero.makeScene(window.__gl, ims);
          window.__c = c;
        }
        const s = window.__scene.draw(W, H, t);
        window.__gl.finish();
        return { png: window.__c.toDataURL('image/png'), ship: s, layout: window.__scene.layout(), buf: [window.__gl.drawingBufferWidth, window.__gl.drawingBufferHeight] };
      }, { W, H, t: fr.t });
      const name = `port_${W}x${H}_t${fr.png.replace(/^ref_\d+x\d+_t/, '').replace(/\.png$/, '')}.png`;
      fs.writeFileSync(path.join(OUTDIR, name), Buffer.from(r.png.split(',')[1], 'base64'));
      states.push({ t: fr.t, png: name, ship: r.ship, ref_ship: { pos: fr.ship_pos, view: fr.ship_view, facing: fr.ship_facing, shade: fr.ship_shade, front: fr.ship_front } });
      const same = r.ship.x === fr.ship_pos[0] && r.ship.y === fr.ship_pos[1] && r.ship.view === fr.ship_view && r.ship.front === fr.ship_front;
      console.log(`PORT ${W}x${H} t=${fr.t} buf=${r.buf.join('x')} k=${r.layout.k} r=${r.layout.r} ship=(${r.ship.x},${r.ship.y}) view=${r.ship.view} front=${r.ship.front} shade=${r.ship.shade.toFixed(3)} | game k=${info.k} r=${info.globe_r} ship=(${fr.ship_pos}) view=${fr.ship_view} front=${fr.ship_front} shade=${(+fr.ship_shade).toFixed(3)} ${same ? 'SAME' : 'DIFFERENT'}`);
    }
    fs.writeFileSync(path.join(OUTDIR, `port_${W}x${H}.json`), JSON.stringify(states, null, 1));
    await ctx.close();
  }
  return true;
}

async function part2(browser) {
  // 2. the real page at 1440x900: is the hero live, is the clip unloaded, and what does it cost
  const lines = [];
  const log = (s) => { console.log(s); lines.push(s); };
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  page.on('pageerror', (e) => log(`PAGE JS error: ${e.message}`));
  const clipReqs = [];
  page.on('request', (r) => { if (/home-from_orbit\.(webm|mp4)/.test(r.url())) clipReqs.push(r.url()); });
  await page.goto(base + '/site/explore/orbit/', { waitUntil: 'load' });
  await page.waitForTimeout(3000);
  const hero = await page.evaluate(() => {
    const c = document.querySelector('.hero__live'), v = document.querySelector('.hero__video');
    const r = c && c.getBoundingClientRect();
    return { canvas: c ? `${c.width}x${c.height} css ${Math.round(r.width)}x${Math.round(r.height)} display=${getComputedStyle(c).display}` : 'none',
      video: `display=${getComputedStyle(v).display} src=${v.currentSrc || '(none)'} loaded=${v.getAttribute('data-loaded')}` };
  });
  log(`PAGE 1440x900 hero canvas ${hero.canvas}; video ${hero.video}; clip requests ${clipReqs.length}`);
  const cdp = await ctx.newCDPSession(page);
  await cdp.send('Performance.enable');
  const tick = 100; // USER_HZ
  async function measure(label, secs) {
    const m0 = Object.fromEntries((await cdp.send('Performance.getMetrics')).metrics.map((m) => [m.name, m.value]));
    const s0 = await page.evaluate(() => ({ ...OrbitHero.stats }));
    const p0 = cpuTicks(), w0 = Date.now();
    await page.waitForTimeout(secs * 1000);
    const p1 = cpuTicks(), w1 = Date.now();
    const s1 = await page.evaluate(() => ({ ...OrbitHero.stats }));
    const m1 = Object.fromEntries((await cdp.send('Performance.getMetrics')).metrics.map((m) => [m.name, m.value]));
    const wall = (w1 - w0) / 1000;
    const byType = {};
    for (const pid of Object.keys(p1)) {
      const d = p1[pid].ticks - (p0[pid] ? p0[pid].ticks : 0);
      byType[p1[pid].type] = (byType[p1[pid].type] || 0) + d / tick;
    }
    const total = Object.values(byType).reduce((a, b) => a + b, 0);
    const frames = s1.frames - s0.frames, ms = s1.ms - s0.ms;
    log(`CPU ${label}: ${frames} frames in ${wall.toFixed(1)} s (${(frames / wall).toFixed(1)} fps); JS draw ${frames ? (ms / frames).toFixed(3) : '-'} ms/frame = ${(ms / 10 / wall).toFixed(2)}% of one core; ` +
      `renderer main thread busy ${(((m1.TaskDuration - m0.TaskDuration) / wall) * 100).toFixed(1)}% (script ${(((m1.ScriptDuration - m0.ScriptDuration) / wall) * 100).toFixed(1)}%); ` +
      `all Chromium processes ${((total / wall) * 100).toFixed(1)}% of one core [${Object.entries(byType).map(([k, v]) => `${k} ${((v / wall) * 100).toFixed(1)}%`).join(', ')}]`);
  }
  await measure('hero live (1440x900, SwiftShader = software GPU)', 10);
  await page.evaluate(() => document.getElementById('motion').click());
  await page.waitForTimeout(500);
  await measure('hero paused (motion button)', 5);
  await page.evaluate(() => document.getElementById('motion').click());
  await page.evaluate(() => window.scrollTo(0, 3000));
  await page.waitForTimeout(500);
  await measure('hero scrolled off screen', 5);
  fs.writeFileSync(CPU, lines.join('\n') + '\n');
  await browser.close();
  server.close();
}
