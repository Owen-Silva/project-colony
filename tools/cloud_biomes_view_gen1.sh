#!/usr/bin/env bash
# BIO-VIEW: gen 1 pixels frozen vs main. Runs tools/biomes_view_gen1_pixels.gd (real ChunkRenderer + ObjectLayer,
# shader TIME pinned to 0) on this tree and on a fresh main checkout (the same tool copied in), then diffs the PIX
# lines. Linux + xvfb + llvmpipe (--display), both trees in the same job on the same GL.
#   cloudtest --committed --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null" -- "bash tools/cloud_biomes_view_gen1.sh"
# MAIN_REF overrides the main ref (default main). Judge by "GEN1 PIXELS: IDENTICAL (n lines)" or "GEN1 PIXELS: DIFFERENT".
set -u
unset COLONY_WORLDGEN
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
MAIN=../mainsrc_pix
mkdir -p "$GD" "$MAIN"
ZIP=Godot_v4.7.2-stable_linux.x86_64.zip
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then unzip -q -o "$GD/g.zip" -d "$GD"; else python3 -m zipfile -e "$GD/g.zip" "$GD"; fi
	chmod +x "$G"
fi
G=$(cd "$(dirname "$G")" && pwd)/$(basename "$G")
REF=${MAIN_REF:-main}
echo "branch: $(git log --oneline -1 2>/dev/null)"
git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$REF" || { echo "GEN1 PIXELS: main fetch failed"; exit 1; }
echo "main:   $(git log --oneline -1 FETCH_HEAD)"
git archive FETCH_HEAD | tar -x -C "$MAIN"
cp tools/biomes_view_gen1_pixels.gd "$MAIN/tools/biomes_view_gen1_pixels.gd"
RUN=(--path . --resolution 960x540 --rendering-driver opengl3 -s tools/biomes_view_gen1_pixels.gd --no-title)
PAT="^PIX|SCRIPT ERROR|Parse Error"
"$G" --headless --path . --import >/dev/null 2>&1
T0=$(date +%s)
"$G" "${RUN[@]}" 2>&1 | grep -E "$PAT" > ../pix_branch.txt
T1=$(date +%s)
(cd "$MAIN" && "$G" --headless --path . --import >/dev/null 2>&1 && "$G" "${RUN[@]}" 2>&1) | grep -E "$PAT" > ../pix_main.txt
echo "--- branch ($((T1 - T0)) s)"; cat ../pix_branch.txt
echo "--- main"; cat ../pix_main.txt
N=$(grep -c "^PIX seed" ../pix_branch.txt)
if [ "$N" -gt 0 ] && ! grep -q "ERROR\|Error" ../pix_branch.txt ../pix_main.txt && grep -q "^PIXSTABLE: YES" ../pix_branch.txt \
		&& grep -q "^PIXSTABLE: YES" ../pix_main.txt && diff -q ../pix_branch.txt ../pix_main.txt >/dev/null; then
	echo "GEN1 PIXELS: IDENTICAL ($N lines)"
else
	diff ../pix_branch.txt ../pix_main.txt
	echo "GEN1 PIXELS: DIFFERENT ($N branch lines, $(grep -c '^PIX seed' ../pix_main.txt) main lines)"
fi
