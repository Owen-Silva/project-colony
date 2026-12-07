#!/usr/bin/env bash
# Orbit port check on cloud (cloudtest, Linux + Xvfb + llvmpipe). The website draws the From Orbit home
# design LIVE in the browser (site/explore/orbit/orbit-hero.js on lane/site-orbit, a JavaScript + WebGL2
# port of ui/home/designs/from_orbit/). This script:
#   1. bakes the design's static inputs with the real game (orbit_ref.gd --mode=bake) and checks they
#      are byte-identical to the copies the page ships (orbit_out/bake/*),
#   2. renders reference frames of the real design at fixed loop times and window sizes (orbit_out/ref),
#   3. renders the port at the same times and sizes in headless Chromium (orbit_out/port),
#   4. compares them: PSNR + mean abs diff per frame, side-by-side crops (orbit_out/cmp),
#   5. measures the port's CPU in a 1440x900 page (orbit_out/cpu.txt).
# cloudtest --committed --no-display --timeout 60 --artifacts "orbit_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip xvfb python3-pil python3-numpy >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip && npm i --no-save playwright-core >/dev/null && npx playwright-core install --with-deps chromium >/dev/null" -- "bash tools/orbit_port/cloud_orbit.sh"
# Env: PORT=0 skips steps 1-check, 3, 4, 5 (Godot only). SITE_REF = branch holding the page (lane/site-orbit).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/orbit_out
SIZES=${SIZES:-1920x1080 1486x836 1308x736}
TIMES=${TIMES:-0,7.5,48.5,60,108.5,119,180}
SITE_REF=${SITE_REF:-lane/site-orbit}
mkdir -p "$OUT/bake" "$OUT/ref" "$OUT/port" "$OUT/cmp"
gd() { # gd <WxH> <args...>: the game in a real window of exactly that size
	local res=$1; shift
	timeout 900 xvfb-run -a -s "-screen 0 2048x1200x24" "$G" --path . --rendering-driver opengl3 \
		--resolution "$res" "$@" 2>&1 | grep -E "ORBIT|SCRIPT ERROR|ERROR|at: " | head -60
}
echo "ORBIT $(date -u +%T) import"
"$G" --headless --path . --import >/dev/null 2>&1
echo "ORBIT $(date -u +%T) bake"
gd 1920x1080 -s tools/orbit_port/orbit_ref.gd -- --mode=bake "--out=$OUT/bake"
for s in $SIZES; do
	echo "ORBIT $(date -u +%T) ref $s"
	gd "$s" -s tools/orbit_port/orbit_ref.gd -- --mode=ref "--out=$OUT/ref" "--times=$TIMES"
done
ls -la "$OUT/bake" "$OUT/ref" | grep -c png | sed 's/^/ORBIT pngs: /'
[ "${PORT:-1}" = 1 ] || { echo "ORBIT done (Godot only)"; exit 0; }

echo "ORBIT $(date -u +%T) port from $SITE_REF"
git fetch -q --depth=1 origin "$SITE_REF" || { echo "ORBIT FAIL: cannot fetch $SITE_REF"; exit 1; }
mkdir -p "$OUT/site"
git archive FETCH_HEAD site/explore/orbit site/assets/clips/home-from_orbit.jpg | tar -x -C "$OUT/site"
echo "ORBIT page commit $(git rev-parse --short FETCH_HEAD)"
for f in orbit-surface.png orbit-sky.png orbit-ship.png; do
	if cmp -s "$OUT/bake/$f" "$OUT/site/site/explore/orbit/$f"; then echo "ORBIT bake $f IDENTICAL to the page's copy"
	else echo "ORBIT bake $f DIFFERS from the page's copy"; fi
done
xvfb-run -a -s "-screen 0 2048x1200x24" node tools/orbit_port/port_frames.js "$OUT/site" "$OUT/ref" "$OUT/port" "$OUT/cpu.txt" 2>&1 | grep -v "^PORT [0-9]" | tail -40
echo "ORBIT compare: port on SwiftShader (Chromium software GPU) vs the game on llvmpipe"
python3 tools/orbit_port/compare.py "$OUT/ref" "$OUT/port" "$OUT/cmp" 2>&1 | tail -30
if [ -d "$OUT/port_llvm" ]; then
	echo "ORBIT compare: port on llvmpipe (the same software GPU as the game) vs the game"
	python3 tools/orbit_port/compare.py "$OUT/ref" "$OUT/port_llvm" "$OUT/cmp_llvm" 2>&1 | tail -30
fi
rm -rf "$OUT/site"
echo "ORBIT $(date -u +%T) done"
