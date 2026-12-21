#!/usr/bin/env bash
# Lane notable, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/notables_qa.gd at 1280x720 and 1920x1080,
# shots into shots/. "NOTQA GATE OK|BAD" at the end.
# cloudtest --committed --display --timeout 50 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_notables_qa.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in 1280x720 1920x1080; do
	timeout 1300 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/notables_qa.gd --no-title -- --out=shots --tag=$R > notqa_$R.log 2>&1
	echo "== $R exit $?"
	grep -A3 -E "NOTQA|SCRIPT ERROR|Parse Error" notqa_$R.log | head -120
	grep -q "NOTQA SUMMARY res=$R .*fail=0 errors=0" notqa_$R.log || bad=1
done
[ $bad = 0 ] && echo "NOTQA GATE OK" || echo "NOTQA GATE BAD"
