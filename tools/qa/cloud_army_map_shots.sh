#!/usr/bin/env bash
# Army UI on the map (lane army-ui): tools/qa/army_map_shots.gd under xvfb in the real game: the Army screen with
# recruited squads, squad chips + order paths (world view and map), a formation drag line, the palisade placement
# preview (green run near home; red tiles + reason across the colony's edge), at 1280x720 and 1920x1080.
# Judge by "AMAP SHOT lines: 14", "AMAP DONE", "SCRIPT ERROR lines: 0".
# cloudtest --committed --display --timeout 20 --setup "<SGL>" --artifacts "shots/*.png" -- "bash tools/qa/cloud_army_map_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
[ -d .godot/imported ] || timeout 300 $G --headless --path . --import >/dev/null 2>&1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/army_map_shots.gd -- --no-title --seed=${SEED:-11} --out=shots > amap_godot.log 2>&1
echo "exit $?"
grep -E "AMAP|SCRIPT ERROR|ERROR|at: " amap_godot.log | grep -v "AMAP CMD" | head -120
echo "AMAP CMD lines: $(grep -c 'AMAP CMD' amap_godot.log)"
grep -m 6 "AMAP CMD" amap_godot.log | cut -c1-240
echo "AMAP SHOT lines: $(grep -c 'AMAP SHOT ' amap_godot.log)"
echo "AMAP OFFSCREEN lines: $(grep 'AMAP SHOT ' amap_godot.log | grep -c 'OFFSCREEN')"
echo "AMAP OVERLAP lines: $(grep -c 'AMAP OVERLAP' amap_godot.log)"; grep 'AMAP OVERLAP' amap_godot.log | head -20
echo "SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' amap_godot.log)"
ls shots | grep amap | head -20
