#!/usr/bin/env bash
# Lane orbit-6: the pictures, the box check and the cost of ui/orbit_art.gd, with a screen; then the unit tests named in $1.
# Judge by "summary: orbit art shots=N errors=0", "ORBIT ART GATE OK" and "TESTS GATE OK".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots/orbit
RUN=()
[ -n "${DISPLAY:-}" ] || RUN=(xvfb-run -a -s "-screen 0 1920x1080x24")
capped shots/orbit/run.log 600 "${RUN[@]}" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/orbit_art_shots.gd -- --out=shots/orbit
grep -aE "ORBITART|summary:|SCRIPT ERROR|Parse Error|Error calling|^ERROR|  at: " shots/orbit/run.log | cut -c1-300 | head -80
bad=0
grep -aqE "summary: orbit art shots=[1-9][0-9]* errors=0" shots/orbit/run.log || bad=1
grep -aqE "SCRIPT ERROR|Parse Error|Error calling" shots/orbit/run.log && bad=1
echo "ORBIT ART GATE $([ $bad = 0 ] && echo OK || echo BAD)"
[ -n "${1:-}" ] || exit $bad
bash tools/qa/cloud_space_tests.sh "$1"
exit $bad
