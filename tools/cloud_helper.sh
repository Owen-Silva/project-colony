#!/usr/bin/env bash
# Lane helper, one cloud run (cloudtest, Linux + xvfb + llvmpipe): the full suite (tools/cloud_suite.sh), screenshots of
# the "?" helper panel at 1280x720 and 1920x1080 into shots/ (tools/helper_shots.gd, fake endpoint, never the real
# host), then the helper proxy's own node tests (server/helper, mocked upstream, no key). HELPER_ONLY=1 runs only the
# helper test files (COLONY_TEST_ONLY=test_helper, then test_world_snapshot) instead of the full suite, for quick iterations.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --artifacts "suite_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_helper.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
if [ "${HELPER_ONLY:-0}" = "1" ]; then
	mkdir -p suite_out
	bash tools/godot_import.sh "$G" . suite_out/import.log || exit 1
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_helper $G --headless --path . -s tests/run_tests.gd >suite_out/suite.log 2>&1
	grep -E "^(PASS|FAIL|SKIP)|SCRIPT ERROR|^  error" suite_out/suite.log | head -60
	grep -E "^[0-9]+ passed, [0-9]+ failed|^script errors" suite_out/suite.log
	# COLONY_TEST_ONLY is a substring of the file name: the world snapshot tests (lane helper-world) need a second run.
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_world_snapshot $G --headless --path . -s tests/run_tests.gd >suite_out/world.log 2>&1
	grep -E "^(PASS|FAIL|SKIP)|SCRIPT ERROR|^  error" suite_out/world.log | head -60
	sed -n '/WORLD SNAPSHOT EXAMPLE BEGIN/,/WORLD SNAPSHOT EXAMPLE END/p' suite_out/world.log
	grep -E "^[0-9]+ passed, [0-9]+ failed|^script errors" suite_out/world.log
else
	bash tools/cloud_suite.sh | tail -12
fi
mkdir -p shots
for r in 1280x720 1920x1080; do
	$G --path . --resolution $r --rendering-driver opengl3 -s tools/helper_shots.gd --no-title --seed=424242 -- --out=shots --tag=$r 2>&1 | grep -E "HELPER SHOT|SCRIPT ERROR"
done
if [ -f server/helper/package.json ]; then
	echo "worker tests:"
	(cd server/helper && npm ci --no-audit --no-fund >/dev/null 2>&1 && npm test 2>&1 | grep -E "(tests|pass|fail) [0-9]+$|^not ok|✖" | head -20)
fi
