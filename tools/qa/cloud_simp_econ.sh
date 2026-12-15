#!/usr/bin/env bash
# Lane v021-simp-econ, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/simp_econ_qa.gd drives the
# Economy window through its real controls (G, Government's Economy tab, Open, the Economy tabs) at 1280x720 (and
# any SIMPECON_RES), shots into shots/. Prints the SIMPECON ROW / SUMMARY lines; "SIMPECON GATE OK|BAD" at the end.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_simp_econ.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
# One wage-jobs town (cases a + b). A jobs-off town was tried and dropped: the charter founds companies from the family
# workplaces either way, so it showed nothing new (the hidden Businesses tab is covered by tests/test_econ_ui.gd).
for R in ${SIMPECON_RES:-1280x720}; do
	for J in ${SIMPECON_JOBS:-1}; do
		T=$R; [ $J = 0 ] && T=${R}_nojobs
		echo "== $T simp_econ"
		timeout ${SIMPECON_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/simp_econ_qa.gd \
			--no-title -- --out=shots --tag=$T --jobs=$J > simpecon_$T.log 2>&1
		echo "exit $?"
		grep -E "SIMPECON|SCRIPT ERROR|Parse Error|ERROR:" simpecon_$T.log | grep -v "^SIMPECON SHOT" | head -200
		grep -A3 -E "SCRIPT ERROR|Parse Error" simpecon_$T.log | head -40
		if ! grep -q "SIMPECON SUMMARY res=$T .*fail=0 .*errors=0" simpecon_$T.log; then bad=1; fi
	done
done
# Lane v023-econphone: tools/qa/econphone_qa.gd, every Economy tab at phone sizes (393x852, 320x568: fit, tap size,
# reachable, shots incl. the bottom of a scrolling page) and at 1280x720 (desktop); with ECONPHONE_BASE (a commit with
# history: cloudtest --fetch-depth 0) the 1280 run first shoots the base commit's ui/econ and compares panel pixels.
for R in ${ECONPHONE_RES:-393x852 320x568 1280x720}; do
	T=${R%%x*}
	C=""
	if [ -n "${ECONPHONE_BASE:-}" ] && [ "$T" = 1280 ] && git cat-file -e "$ECONPHONE_BASE^{commit}" 2>/dev/null; then
		echo "== $T econphone before ($ECONPHONE_BASE ui/econ)"
		git checkout "$ECONPHONE_BASE" -- ui/econ
		timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/econphone_qa.gd --no-title -- \
			--out=shots --tag=${T}before > econphone_${T}before.log 2>&1
		grep -E "ECONPHONE (SUMMARY|FAIL|TABS)|SCRIPT ERROR|Parse Error" econphone_${T}before.log | head -40
		git checkout HEAD -- ui/econ
		C="--compare"
	fi
	echo "== $T econphone"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/econphone_qa.gd --no-title -- \
		--out=shots --tag=$T $C > econphone_$T.log 2>&1
	echo "exit $?"
	grep -E "ECONPHONE|SCRIPT ERROR|Parse Error|ERROR:" econphone_$T.log | grep -v "^ECONPHONESHOT" | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" econphone_$T.log | head -40
	if ! grep -q "ECONPHONE SUMMARY pass=[0-9]* fail=0 .*errors=0 res=$T" econphone_$T.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "SIMPECON GATE OK" || echo "SIMPECON GATE BAD"
