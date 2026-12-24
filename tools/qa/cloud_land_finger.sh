#!/usr/bin/env bash
# Cold lookup table for LANDP CACHE, on the same renderer as cloud_mp_space.sh.
set -eu
if [ -z "${DISPLAY:-}" ]; then
	exec xvfb-run -a -s "-screen 0 2560x1600x24" bash "$0" "$@"
fi
G=./Godot_v4.7.2-stable_linux.x86_64
O=shots/land_finger
mkdir -p "$O"
if [ "${1:-}" != imported ]; then
	bash tools/godot_import.sh "$G" . "$O/import.log"
fi
D=$(mktemp -d "$PWD/.godot/land_finger.XXXXXXXX")
export XDG_DATA_HOME="$D/data" XDG_CACHE_HOME="$D/cache" XDG_CONFIG_HOME="$D/config"
export MESA_DISK_CACHE_MULTI_FILE=true MESA_SHADER_CACHE_DIR="$D/mesa"
mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$MESA_SHADER_CACHE_DIR"
log=$O/log.txt
if ! timeout 600 "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/land_finger.gd >"$log" 2>&1 || ! grep -aq '^FINGER-END ' "$log" ||
	grep -aqE 'SCRIPT ERROR|Parse Error|SHADER ERROR|FINGER-ERROR' "$log"; then
	tail -50 "$log"
	echo "FINGER GATE BAD"
	exit 1
fi
grep -aE '^FINGER( |-(CODE|GREW|END))' "$log"
echo "FINGER GATE OK"
