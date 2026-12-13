#!/usr/bin/env bash
# Lane v021-simp-build, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/simp_build_qa.gd drives Build
# mode's Defence group, the E picker, the Army "Place arms workshop" button and every Army tab through their real
# controls at 1280x720, shots into shots/. Then the lane's nearest test files alone (army screen, uifix2 picker fit,
# map overlays, build mode). Prints "SIMPBUILD GATE OK|BAD" at the end.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_simp_build.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${SIMPBUILD_RES:-1280x720}; do
	echo "== $R simp_build_qa"
	timeout ${SIMPBUILD_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/simp_build_qa.gd \
		--no-title -- --out=shots > simpbuild_$R.log 2>&1
	echo "exit $?"
	grep -E "SIMPBUILD|SCRIPT ERROR|Parse Error|ERROR:" simpbuild_$R.log | grep -v "^SIMPBUILD SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" simpbuild_$R.log | head -40
	if ! grep -q "SIMPBUILD SUMMARY pass=[0-9]* fail=0 errors=0" simpbuild_$R.log; then bad=1; fi
done
for only in ${SIMPBUILD_TESTS:-test_army_screen test_uifix2 test_map_overlays test_build_mode test_cit_picker test_army_ui_v021}; do
	echo "== tests $only"
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$only" timeout --signal=KILL 12m $G --headless --path . -s tests/run_tests.gd \
		> t_$only.log 2>&1
	grep -E "FAIL|passed|failed|script errors|SCRIPT ERROR|Parse Error" t_$only.log | head -40
	grep -A3 -E "SCRIPT ERROR|Parse Error" t_$only.log | head -20
	if grep -qE "FAIL|SCRIPT ERROR|Parse Error| [1-9][0-9]* failed|script errors: [1-9]" t_$only.log; then bad=1; fi
	if ! grep -qE "passed" t_$only.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "SIMPBUILD GATE OK" || echo "SIMPBUILD GATE BAD"
