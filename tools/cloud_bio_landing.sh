#!/usr/bin/env bash
# Lane bio-landing: tools/bio_landing_probe.gd (gen 2 landings, the nearest land tile of every other biome of the
# set from each home, landing time); headless, Linux. Env BL_SEEDS / BL_MP / BL_MAX pass through.
# cloudtest --committed --timeout 60 -- "bash tools/cloud_bio_landing.sh"
# Judge by "BIOLAND SUMMARY".
set -u
unset COLONY_WORLDGEN
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
ZIP=Godot_v4.7.2-stable_linux.x86_64.zip
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; exit 1; }
	unzip -q -o "$GD/g.zip" -d "$GD" || python3 -m zipfile -e "$GD/g.zip" "$GD"
	chmod +x "$G"
fi
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >/dev/null 2>&1
"$G" --headless --path . -s tools/bio_landing_probe.gd 2>&1 | grep -E "BIOLAND|SCRIPT ERROR|ERROR|Error"
