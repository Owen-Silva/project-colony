#!/usr/bin/env bash
# Lane v023-art-tr, one cloud run (cloudtest, Linux + xvfb + llvmpipe). Everything lands in shots/transport_art/:
#  1. tests/test_transport_art.gd alone (COLONY_TEST_ONLY=test_transport_art)            -> tests.txt
#  2. tools/transport_art_sheet.gd: contact sheets, every vessel at 8 facings and every port, 1x + 3x, day + night,
#     two family colours                                                                  -> *.png, sheet.txt
#  3. tools/transport_port_shots.gd: in-game 1280x720 harbour + ship and runway + plane, day + night -> ingame_*.png
#  4. A/B bench vs the base (BASE, default 3cca22b7): game/ swapped to the base tree and back (tools/ kept), the same
#     tool with --port-bench (ports + 40 vessels on screen, sim running), base head x REPS. Prints "AB <tree> r<n> PORT
#     BENCH .." per run and "AB RESULT mode=<day|night> base_med_us=.. head_med_us=.. delta_pct=.." (mean of the
#     per-run medians). llvmpipe frame times: relative only.
#  5. SUITE=1: then the full suite, COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh (suite_out/).
# cloudtest --committed --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_transport_art.sh"
# (final run: --timeout 80 --artifacts "shots/**,suite_out/**" -- "SUITE=1 bash tools/cloud_transport_art.sh")
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
O=shots/transport_art
BASE=${BASE:-3cca22b7}
REPS=${REPS:-3}
mkdir -p $O
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
$G --headless --path . --import >/dev/null 2>&1

echo "== tests (COLONY_TEST_ONLY=test_transport_art)"
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_transport_art timeout 600 $G --headless --path . -s tests/run_tests.gd > $O/tests.txt 2>&1
grep -E "FAIL|SKIP|SCRIPT ERROR|Parse Error|passed|failed|at: " $O/tests.txt | head -60

echo "== contact sheets"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/transport_art_sheet.gd -- \
	--out=$O > $O/sheet.txt 2>&1
grep -E "TRANSPORT ART|summary:|SCRIPT ERROR|Parse Error|ERROR|at: " $O/sheet.txt | head -60

echo "== in-game shots"
timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/transport_port_shots.gd -- \
	--no-title --mp-players=2 --seed=${SEED:-11} --out=$O > $O/ingame.txt 2>&1
grep -E "PORT |SCRIPT ERROR|Parse Error|ERROR|at: " $O/ingame.txt | head -60

echo "== A/B bench vs $BASE (head $(git rev-parse --short HEAD))"
use_tree() {
	rm -rf game
	if [ "$1" = base ]; then git checkout -q "$BASE" -- game; else git checkout -q HEAD -- game; fi
	$G --headless --path . --import >/dev/null 2>&1
}
: > $O/ab.txt
for rep in $(seq 1 $REPS); do
	for tree in base head; do
		use_tree $tree
		timeout 600 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/transport_port_shots.gd -- \
			--no-title --mp-players=2 --seed=${SEED:-11} --out=/tmp/ab_shots --port-bench > $O/bench_${tree}_$rep.txt 2>&1
		grep -E "^PORT (BENCH|FAIL|SITE|SCENE|DONE)" $O/bench_${tree}_$rep.txt | sed -E "s/^/AB $tree r$rep /" | tee -a $O/ab.txt
		echo "AB $tree r$rep script errors: $(grep -c 'SCRIPT ERROR' $O/bench_${tree}_$rep.txt)"
	done
done
use_tree head
git status --short -- game | head -5
awk '/^AB (base|head) r[0-9]+ PORT BENCH/ { t = $2; m = ""; v = -1
	for (i = 1; i <= NF; i++) { if ($i ~ /^mode=/) m = substr($i, 6); if ($i ~ /^med_us=/) v = substr($i, 8) + 0 }
	if (m != "" && v > 0) { s[t "," m] += v; n[t "," m]++ } }
END { split("day night", ms, " ")
	for (k = 1; k <= 2; k++) { m = ms[k]
		if (n["base," m] > 0 && n["head," m] > 0) { b = s["base," m] / n["base," m]; h = s["head," m] / n["head," m]
			printf "AB RESULT mode=%s base_med_us=%.0f head_med_us=%.0f delta_pct=%.2f runs=%d/%d\n", m, b, h, (h / b - 1) * 100, n["base," m], n["head," m] }
		else printf "AB RESULT mode=%s missing (base %d runs, head %d runs)\n", m, n["base," m], n["head," m] } }' $O/ab.txt

if [ "${SUITE:-0}" = 1 ]; then
	echo "== full suite"
	COLONY_SUITE_WATCHDOG_MIN=30 bash tools/cloud_suite.sh
fi
ls -la $O | head -60
