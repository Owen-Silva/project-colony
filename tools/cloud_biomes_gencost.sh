#!/usr/bin/env bash
# Lane biomes-plan (research): today's terrain chunk-gen cost + the prototype integer biome layer
# (tools/biomes_gencost.gd), headless. Runs on Linux and Windows (the digest line must match across OSes).
# Linux:   cloudtest --committed --timeout 20 -- "bash tools/cloud_biomes_gencost.sh"
# Windows: cloudtest --committed --os windows --timeout 25 -- "bash tools/cloud_biomes_gencost.sh"
# Judge by "BIOGEN SUMMARY" (costs) and "BIOGEN digest" (compare across OSes).
set -u
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "unknown OS $(uname -s)"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
echo "os=$OSN arch=$(uname -m) cpu=$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2)"
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >/dev/null 2>&1
"$G" --headless --path . -s tools/biomes_gencost.gd 2>&1 | grep -E "BIOGEN|SCRIPT ERROR|Parse Error"
