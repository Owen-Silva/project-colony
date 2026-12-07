// Screenshots index.html at 1440x900 with the video scaled by `image-rendering: pixelated` and by `auto`.
// usage: node shot.cjs OUT_DIR   (page served on 127.0.0.1:8765; playwright installed in /tmp/pw)
const { chromium } = require("/tmp/pw/node_modules/playwright");
(async () => {
  const out = process.argv[2];
  const b = await chromium.launch({ channel: "chromium" });   // new headless = the real Chrome rendering path
  const p = await b.newPage({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  console.log("PIXTEST browser", b.version());
  for (const mode of ["pixelated", "auto"]) {
    await p.goto(`http://127.0.0.1:8765/index.html?mode=${mode}`);
    await p.waitForFunction(() => {
      const v = document.querySelector("video");
      return v && v.readyState >= 2 && v.currentTime > 0.3;
    }, null, { timeout: 30000 });
    await p.evaluate(() => new Promise((r) => { document.querySelector("video").pause(); requestAnimationFrame(() => requestAnimationFrame(r)); }));
    const info = await p.evaluate(() => {
      const v = document.querySelector("video");
      const r = v.getBoundingClientRect();
      return { video: [v.videoWidth, v.videoHeight], box: [r.width, r.height], imageRendering: getComputedStyle(v).imageRendering };
    });
    console.log("PIXTEST", mode, JSON.stringify(info));
    await p.screenshot({ path: `${out}/shot_${mode}.png` });
  }
  await b.close();
})().catch((e) => { console.log("PIXTEST FAIL", e.message); process.exit(1); });
