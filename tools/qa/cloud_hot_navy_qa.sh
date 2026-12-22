#!/usr/bin/env bash
# Lane hot-navy (v0.2.10), cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/hot_navy_qa.gd at 1280x720 and
# 1920x1080: the three navy cards on the Research screen, researched by real clicks, then a warship, a warplane and the
# coast / air defences ordered through the real controls. Judge by "HOTNAVY SUMMARY" per size and "HOTNAVY GATE OK|BAD".
# cloudtest --committed --display --timeout 50 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_hot_navy_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in ${HOTNAVY_RES:-1280x720 1920x1080}; do
	echo "== $R hot navy"
	timeout ${HOTNAVY_TIMEOUT_S:-1200} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/hot_navy_qa.gd --no-title \
		-- --out=shots --tag=$R ${HOTNAVY_ARGS:-} > hotnavy_$R.log 2>&1
	echo "exit $?"
	grep -aE "HOTNAVY|SCRIPT ERROR|Parse Error|ERROR:" hotnavy_$R.log | cut -c1-400 | head -140
	grep -a -A3 -E "SCRIPT ERROR|Parse Error" hotnavy_$R.log | head -40
	grep -q "HOTNAVY SUMMARY res=$R .*fail=0 .*errors=0" hotnavy_$R.log || bad=1
done
[ $bad = 0 ] && echo "HOTNAVY GATE OK" || echo "HOTNAVY GATE BAD"
