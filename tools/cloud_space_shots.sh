#!/usr/bin/env bash
# space-art: contact sheets of game/art/space_art.gd into shots/, then the test files named in ONLY.
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_space_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
"$G" --headless --path . --import >/dev/null 2>&1
timeout 1200 "$G" --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/space_shots.gd -- --out="$PWD/shots" ${SHEETS:+--only=$SHEETS} 2>&1 \
	| grep -E "SHOTS (art|FAIL|wrote)|SCRIPT ERROR|Parse Error|ERROR:|at: " | head -60
for t in ${ONLY:-test_space_art}; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$t" timeout --signal=KILL 12m "$G" --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -aE -A3 "[0-9]+ passed, [0-9]+ failed|script errors|FAIL|SCRIPT ERROR|Parse Error" | head -80 | sed "s/^/[$t] /"
done
echo "SPACE SHOTS done"
