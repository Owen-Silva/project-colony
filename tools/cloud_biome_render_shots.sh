#!/usr/bin/env bash
# Lane biome-render shots (cloudtest, Linux + xvfb + llvmpipe): tools/biomes_shots.gd at this tree for SEEDS (default
# 11 = no temperate, bamboo in slot 0, with taiga / tundra / savanna; 64 = 13 biomes, no temperate; 1 = 13 biomes with
# temperate, slots 7-12 in use) into shots/, then the same tool at BASE_SHA (default 6c833f56, the slot renderer) for
# BASE_SEEDS (default 11,1) into shots/base/: the before pictures, and each seed's gen 1 landing before / after.
# Compares every gen 1 shot pair pixel by pixel ("BRSHOT gen1 ..."; needs python3-pil, else skipped).
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL> && sudo apt-get install -y -qq python3-pil >/dev/null" --artifacts "shots/**" -- "bash tools/cloud_biome_render_shots.sh"
# Judge by the two "BIOSHOTS shots: N, errors: 0, weather_missing: 0, wrong_biome: 0" lines and "BRSHOT gen1".
set -u
unset COLONY_WORLDGEN
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-6c833f56}
mkdir -p shots/base
echo "BRSHOT head $(git log --oneline -1)"
$G --headless --path . --import >/dev/null 2>&1
timeout 1800 $G --path . --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_shots.gd -- --no-title \
	--out=shots --seeds="${SEEDS:-11,64,1}" 2>&1 | grep -E "BIOSHOT|SCRIPT ERROR|Parse Error" | head -150
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>shots/base/wt.err || { echo "BRSHOT base checkout failed: $(head -2 shots/base/wt.err)"; exit 1; }
echo "BRSHOT base $(git -C ../base_tree log --oneline -1)"
$G --headless --path ../base_tree --import >/dev/null 2>&1
timeout 900 $G --path ../base_tree --resolution 1920x1080 --rendering-driver opengl3 -s tools/biomes_shots.gd -- --no-title \
	--out="$PWD/shots/base" --seeds="${BASE_SEEDS:-11,1}" 2>&1 | grep -E "BIOSHOT|SCRIPT ERROR|Parse Error" | head -80
python3 - <<'EOF'
import glob, os
try:
    from PIL import Image, ImageChops
except ImportError:
    print("BRSHOT gen1 compare skipped: no PIL")
    raise SystemExit
for b in sorted(glob.glob("shots/base/*gen1*.png")):
    h = os.path.join("shots", os.path.basename(b))
    if not os.path.exists(h):
        print("BRSHOT gen1 %s: no head shot" % os.path.basename(b))
        continue
    A = Image.open(b).convert("RGB")
    B = Image.open(h).convert("RGB")
    if A.size != B.size:
        print("BRSHOT gen1 %s: size %s vs %s" % (os.path.basename(b), A.size, B.size))
        continue
    d = ImageChops.difference(A, B)
    px = sum(1 for v in d.convert("L").getdata() if v > 0)
    big = sum(1 for v in d.convert("L").getdata() if v > 24)
    print("BRSHOT gen1 %s: %d of %d px differ (%d by > 24), bbox %s" % (os.path.basename(b), px, A.size[0] * A.size[1], big, d.getbbox()))
    if px:
        d.point(lambda v: min(255, v * 8)).save(h.replace(".png", "_diff.png"))
EOF
ls shots | wc -l
ls shots/base | wc -l
