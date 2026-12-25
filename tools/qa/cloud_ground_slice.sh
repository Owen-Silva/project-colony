#!/usr/bin/env bash
# No long frame of ground after a landing (game/chunk_renderer.gd): the tests named in $1 (commas), then the red proof:
# test_planet_kept with that file as it was at commit $2, and the tests named in $3 (commas) on that whole commit.
# Needs --fetch-depth 0. Judge by "SLICE GATE OK|BAD"; a test that fails on the old commit too stands in its "base" lines.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bad=0
bash tools/qa/cloud_space_tests.sh "$1" | tee tests.txt
grep -q "TESTS GATE OK" tests.txt || bad=1
grep -q "PARSE GATE OK" parse.log || { echo "SLICE GATE BAD (a script does not load)"; exit 1; }
grep -ah "after the turn:\|under a cover:" t_test_planet_kept.log
echo "== red: the renderer of $2"
git show "$2:game/chunk_renderer.gd" > game/chunk_renderer.gd || bad=1
COLONY_TEST_ONLY=test_planet_kept timeout 900 "$G" --headless --path . -s tests/run_tests.gd > red.log 2>&1
grep -aE "^FAIL|^  \\[|after the turn:|under a cover:|[0-9]+ passed|SCRIPT ERROR|Parse Error" red.log | cut -c1-300 | head -40
grep -aqE "SCRIPT ERROR|Parse Error" red.log && { echo "red for the wrong reason"; bad=1; }
grep -aqE "^FAIL.*no_long_frame_after_the_turn" red.log || { echo "no red"; bad=1; }
grep -aqE "[^0-9]1 failed" red.log || { echo "not one test red"; bad=1; }
git checkout -q -- game/chunk_renderer.gd
if [ -n "${3:-}" ]; then
	git checkout -q "$2" -- game ui sim net tests || bad=1
	for f in ${3//,/ }; do
		COLONY_TEST_ONLY=$f timeout 900 "$G" --headless --path . -s tests/run_tests.gd > base.log 2>&1
		grep -aE "^FAIL|^  \\[|[0-9]+ passed" base.log | cut -c1-200 | head -14 | sed "s/^/base $f: /"
	done
fi
echo "SLICE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
