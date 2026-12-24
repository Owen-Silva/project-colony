#!/usr/bin/env bash
# Lane orbit-6: the pictures, the box check and the cost of ui/orbit_art.gd (now and as it was at BASE, by turns), with a
# screen; then the unit tests named in $1; with "red" as $2 the red proofs of tests/test_orbit_art.gd at the end.
# Judge by "summary: orbit art shots=N errors=0", "ORBIT ART GATE OK", "TESTS GATE OK" and "RED GATE OK".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=4560da2bce00d05a7f7c332ea1d5d9e8124015a8
git fetch -q --depth 1 origin $BASE && git show $BASE:ui/orbit_art.gd > ui/orbit_art_base.gd || { echo "BASE MISSING"; rm -f ui/orbit_art_base.gd; }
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
[ "${2:-}" = red ] || exit $bad
red=0
grep -aqE "[1-9][0-9]* passed, 0 failed" t_test_orbit_art.log || { echo "RED: the test is not green to begin with"; red=1; }
while read -r CASE WANT; do   # an old piece back: exactly one test must fail, the one named for it
	python3 tools/qa/orbit_art_red.py "$CASE" || red=1
	COLONY_TEST_ONLY=test_orbit_art capped "red_$CASE.log" 900 "$G" --headless --path . -s tests/run_tests.gd </dev/null
	echo "== red $CASE: $(grep -aE '[0-9]+ passed' "red_$CASE.log" | tail -1)"
	grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[" "red_$CASE.log" | cut -c1-220 | head -6
	grep -aE "FAIL" "red_$CASE.log" | grep -aq "$WANT" || { echo "  $WANT is not red"; red=1; }
	grep -aqE "[1-9][0-9]* passed, 1 failed" "red_$CASE.log" || { echo "  not exactly one red test"; red=1; }
	grep -aqE "SCRIPT ERROR|Parse Error" "red_$CASE.log" && red=1
done < <(python3 tools/qa/orbit_art_red.py)
cp ui/orbit_art.gd.new ui/orbit_art.gd
echo "RED GATE $([ $red = 0 ] && echo OK || echo BAD)"
exit $bad
