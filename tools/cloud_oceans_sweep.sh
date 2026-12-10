#!/usr/bin/env bash
# Lane oceans: tools/oceans_sweep.gd over seeds 1-24 (land share, landing coast distance, 6-player landmass and
# path checks for landings, camps and AI settlements); headless, Linux.
# cloudtest --committed --timeout 60 -- "bash tools/cloud_oceans_sweep.sh"
# Judge by "OCEANS SWEEP SUMMARY".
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
"$G" --headless --path . -s tools/oceans_sweep.gd 2>&1 | grep -E "OCEANS|SCRIPT ERROR|ERROR|Error"
