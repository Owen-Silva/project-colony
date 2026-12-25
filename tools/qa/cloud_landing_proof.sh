#!/usr/bin/env bash
# The landing window: its tests, the red proof (the window does not wait for the recipes, as before the repair) and the places
# and pictures of one planet with and without the repair. Judge by "PROOF GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bad=0
export LANDO_SEED=4242 LANDO_CASES=--cold
bash tools/qa/cloud_landing_open.sh | tee new.txt
grep -q "LANDO GATE OK" new.txt || bad=1
bash tools/qa/cloud_space_tests.sh "$1" | tee tests.txt
grep -q "TESTS GATE OK" tests.txt || bad=1
FLY_RES="568x320 320x568" bash tools/qa/cloud_landing_open.sh | tee small.txt      # the pictures of the small screens
grep -q "LANDO GATE OK" small.txt || bad=1
red() {     # $1 = the words of the check that must fail
	COLONY_TEST_ONLY=landing_colours timeout 900 $G --headless --path . -s tests/run_tests.gd > red.log 2>&1
	grep -aE "^FAIL|[0-9]+ passed|SCRIPT ERROR|in one frame" red.log | cut -c1-300 | head
	grep -aq "$1" red.log && grep -aqE "[1-9][0-9]* failed" red.log || { echo "no red: $1"; bad=1; }
}
echo "== red: all colours at once"
sed -i 's/if not MapView.palette_ahead(_look):/if false:/' ui/landing_picker.gd
grep -c "if false:" ui/landing_picker.gd
red "colours in one frame"
echo "== the old way back"
sed -i 's/^\tvar ready := .*/\tvar ready := true/' ui/landing_picker.gd
grep -c "var ready := true" ui/landing_picker.gd
bash tools/qa/cloud_landing_open.sh | tee old.txt
red "scripts in one frame"
for k in "known" "HASH"; do
	a=$(grep -a "LANDO nobody there: $k" new.txt); b=$(grep -a "LANDO nobody there: $k" old.txt)
	echo "new $a"; echo "old $b"
	[ -n "$a" ] && [ "$a" = "$b" ] || { echo "$k DIFFERS"; bad=1; }
done
echo "PROOF GATE $([ $bad = 0 ] && echo OK || echo BAD)"
