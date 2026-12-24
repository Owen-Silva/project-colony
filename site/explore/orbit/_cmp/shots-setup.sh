#!/usr/bin/env bash
# Cloud setup for shots-cmp.js (Linux runner), run from the repo root. Clones the live site (BEFORE) into ./_live and finds a
# Chromium that really starts. GitHub's runner moved to Ubuntu 26.04 (2026-12), where Playwright 1.56.1 refuses to install one
# (run 20261223-220039-b353d6), so: the runner's own Chrome first, then newer Playwright, then the Ubuntu 24.04 build.
# The path that worked is written to ./.shots-browser (empty = Playwright's own).
set -u
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony-site _live || exit 1
probe() {
  node -e '
    const { chromium } = require("playwright-core"); const p = process.argv[1];
    chromium.launch({ ...(p ? { executablePath: p } : {}), args: ["--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"] })
      .then(async (b) => { const g = await b.newPage(); await g.setContent("<p>hi"); await g.screenshot(); console.log("BROWSER OK " + b.version() + " " + (p || "playwright")); await b.close(); })
      .catch((e) => { console.log("browser no: " + (p || "playwright") + " " + String(e.message).split("\n")[0]); process.exit(1); });' "$1" && printf '%s' "$1" > .shots-browser
}
npm i --no-save --no-package-lock --silent playwright-core@1.66.1 || exit 1
for c in google-chrome google-chrome-stable chromium chromium-browser; do
  p=$(command -v "$c") && probe "$p" && exit 0
done
npx playwright-core install --with-deps chromium && probe "" && exit 0
export PLAYWRIGHT_HOST_PLATFORM_OVERRIDE=ubuntu24.04-x64
npx playwright-core install chromium && p=$(find ~/.cache/ms-playwright -type f -name chrome | head -1) && [ -n "$p" ] && probe "$p" && exit 0
echo "SETUP FAIL: no browser starts"; exit 1
