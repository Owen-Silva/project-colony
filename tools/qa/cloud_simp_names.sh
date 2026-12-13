#!/usr/bin/env bash
# Lane v021-simp-names, cloud (cloudtest --display, Linux + xvfb + llvmpipe): regenerates the helper guide (copies in
# shots/ for the lane to commit), then tools/qa/simp_names_qa.gd presses the real controls at 1280x720.
# Prints SIMPNAMES PASS/FAIL lines, "SIMPNAMES GATE OK|BAD" last.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*" --setup "<SGL>" -- "bash tools/qa/cloud_simp_names.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
$G --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep -E "ERROR|at:|wrote|GUIDE" | head -12
cp server/helper/guide/GUIDE.md shots/GUIDE.md 2>/dev/null
cp server/helper/src/guide.js shots/guide.js 2>/dev/null
git diff --stat -- server/helper | tail -3
bad=0
for R in ${SIMP_RES:-1280x720}; do
	echo "== $R simp_names"
	timeout ${SIMP_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/simp_names_qa.gd --no-title \
		-- --out=shots > simp_$R.log 2>&1
	echo "exit $?"
	grep -E "SIMPNAMES|SCRIPT ERROR|Parse Error|ERROR:" simp_$R.log | grep -v "^SIMPNAMES SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" simp_$R.log | head -40
	if ! grep -q "SIMPNAMES SUMMARY .*fail=0 errors=0" simp_$R.log; then bad=1; fi
done
ls shots | head -100
[ $bad = 0 ] && echo "SIMPNAMES GATE OK" || echo "SIMPNAMES GATE BAD"
