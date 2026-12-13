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
for R in ${SIMPECON_RES:-1280x720}; do
	echo "== $R simp_econ"
	timeout ${SIMPECON_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/simp_econ_qa.gd \
		--no-title -- --out=shots --tag=$R > simpecon_$R.log 2>&1
	echo "exit $?"
	grep -E "SIMPECON|SCRIPT ERROR|Parse Error|ERROR:" simpecon_$R.log | grep -v "^SIMPECON SHOT" | head -200
	grep -A3 -E "SCRIPT ERROR|Parse Error" simpecon_$R.log | head -40
	if ! grep -q "SIMPECON SUMMARY res=$R .*fail=0 .*errors=0" simpecon_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "SIMPECON GATE OK" || echo "SIMPECON GATE BAD"
