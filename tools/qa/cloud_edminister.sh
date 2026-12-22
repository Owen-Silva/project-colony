#!/usr/bin/env bash
# Lane v021-edminister, one cloud run: the before/after probe (tools/qa/edminister_probe.gd: the same chartered town
# WITHOUT and WITH an Education minister, DAYS game days at the real build speed), the lane's tests
# (COLONY_TEST_ONLY=test_edminister), then the shots (tools/qa/edminister_shots.gd under xvfb at 1280x720 and 1920x1080).
# Judge by the EDPROBE SUMMARY lines, the tests' summary line, "EDSHOTS errors: 0" per size, no SCRIPT ERROR.
# cloudtest --committed --display --timeout 50 --setup "<SGL>" --artifacts "qa_out/**" -- "bash tools/qa/cloud_edminister.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
DAYS=${DAYS:-8}
mkdir -p qa_out
echo "tree: $(git log --oneline -1 | cut -c1-100)"
bash tools/godot_import.sh "$G" . qa_out/import.log || exit 1
(timeout 1500 $G --headless --path . -s tools/qa/edminister_probe.gd -- --days=$DAYS) >qa_out/probe.log 2>&1 &
(COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_edminister timeout 1500 $G --headless --path . -s tests/run_tests.gd) >qa_out/tests.log 2>&1 &
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
for res in 1280x720 1920x1080; do
	echo "=== edminister shots $res"
	timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution $res -s tools/qa/edminister_shots.gd --no-title -- --out=qa_out --tag=$res > qa_out/shots_$res.log 2>&1
	echo "exit $?"
	grep -aE "EDSHOT|SCRIPT ERROR|Parse Error|at: " qa_out/shots_$res.log | head -40
done
wait
echo "=== probe"
grep -aE "^EDPROBE" qa_out/probe.log | cut -c1-400
echo "probe script errors: $(grep -c 'SCRIPT ERROR' qa_out/probe.log)"
grep -aA3 "SCRIPT ERROR\|Parse Error" qa_out/probe.log | head -12
echo "=== tests"
grep -aE "^(PASS|FAIL)|^  |EDMIN|passed, .* failed|script errors|SCRIPT ERROR|Parse Error" qa_out/tests.log | cut -c1-500 | head -60
grep -aA3 "SCRIPT ERROR\|Parse Error" qa_out/tests.log | head -16
