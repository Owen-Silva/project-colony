#!/usr/bin/env bash
# Army beasts sprites on cloud (cloudtest, Linux): checks + sheets for game/art/recipes/army_beasts.gd.
# Prints every BEASTS line and "script errors: N"; exits non-zero on errors or a missing final line.
# Sheets: shots/beasts/<kind>_t<team>_1x.png, _3x.png, all_2x.png. Full log: shots/beasts/beasts.log.
# cloudtest --display --timeout 30 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_army_beasts.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/beasts
LOG=shots/beasts/beasts.log
bash tools/godot_import.sh "$G" . shots/beasts/import.log || exit 1
timeout 600 $G --headless --path . -s tools/army_beasts_shots.gd -- --out=shots/beasts >"$LOG" 2>&1
echo "tool exit: $?"
grep -E "BEASTS|SCRIPT ERROR|^ERROR|Parse Error|^ +at:" "$LOG" | head -80
ERRS=$(grep -c "SCRIPT ERROR" "$LOG")
echo "script errors: $ERRS"
FINAL=$(grep -E "^BEASTS shots:" "$LOG" | tail -1)
echo "final: ${FINAL:-<missing>}"
case "${FINAL:-}" in
	*"errors: 0") [ "$ERRS" = "0" ] && { echo "BEASTS OK"; exit 0; } ;;
esac
echo "BEASTS BAD"
exit 1
