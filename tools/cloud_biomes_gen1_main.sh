#!/usr/bin/env bash
# BIO-GEN: gen 1 frozen vs main. Runs tools/biomes_gen1_digest.gd on this tree and on a fresh main checkout (the
# same tool copied in), then diffs the GEN1 lines. Headless, Linux.
#   cloudtest --committed --timeout 25 -- "bash tools/cloud_biomes_gen1_main.sh"
# Judge by "GEN1 FROZEN: IDENTICAL (n lines)" or "GEN1 FROZEN: DIFFERENT".
set -u
unset COLONY_WORLDGEN
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
MAIN=../mainsrc
mkdir -p "$GD" "$MAIN"
ZIP=Godot_v4.7.2-stable_linux.x86_64.zip
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then unzip -q -o "$GD/g.zip" -d "$GD"; else python3 -m zipfile -e "$GD/g.zip" "$GD"; fi
	chmod +x "$G"
fi
G=$(cd "$(dirname "$G")" && pwd)/$(basename "$G")
echo "branch: $(git log --oneline -1 2>/dev/null)"
git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git main || { echo "GEN1 FROZEN: main fetch failed"; exit 1; }
echo "main:   $(git log --oneline -1 FETCH_HEAD)"
git archive FETCH_HEAD | tar -x -C "$MAIN"
cp tools/biomes_gen1_digest.gd "$MAIN/tools/biomes_gen1_digest.gd"
"$G" --headless --path . --import >/dev/null 2>&1
"$G" --headless --path . -s tools/biomes_gen1_digest.gd 2>&1 | grep -E "^GEN1|SCRIPT ERROR|Parse Error" > ../gen1_branch.txt
(cd "$MAIN" && "$G" --headless --path . --import >/dev/null 2>&1 && "$G" --headless --path . -s tools/biomes_gen1_digest.gd 2>&1) | grep -E "^GEN1|SCRIPT ERROR|Parse Error" > ../gen1_main.txt
echo "--- branch"; cat ../gen1_branch.txt
echo "--- main"; cat ../gen1_main.txt
N=$(grep -c "^GEN1" ../gen1_branch.txt)
if [ "$N" -gt 0 ] && ! grep -q "ERROR\|Error" ../gen1_branch.txt ../gen1_main.txt && diff -q ../gen1_branch.txt ../gen1_main.txt >/dev/null; then
	echo "GEN1 FROZEN: IDENTICAL ($N lines)"
else
	diff ../gen1_branch.txt ../gen1_main.txt
	echo "GEN1 FROZEN: DIFFERENT ($N branch lines, $(grep -c '^GEN1' ../gen1_main.txt) main lines)"
fi
