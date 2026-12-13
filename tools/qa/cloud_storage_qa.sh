#!/usr/bin/env bash
# Lane v022-storage, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/storage_shots.gd drives the storage rent UI
# (building panel button, sign, Overview, People) through its real controls at 1280x720 and 1920x1080, shots into shots/. Prints the STORAGEQA ROW /
# SUMMARY lines; "STORAGEQA GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_storage_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then   # run 3 lost a run to a launch without --display
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
$G --headless --path . -s tools/qa/load_probe.gd > probe.log 2>&1   # which script in the UI chain fails to load
grep -E "PROBE|SCRIPT ERROR|Parse Error|ERROR:|at: " probe.log | head -80
bad=0
for R in ${STORAGEQA_RES:-1280x720 1920x1080}; do
	echo "== $R storage"
	timeout ${STORAGEQA_TIMEOUT_S:-1500} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/storage_shots.gd --no-title \
		-- --out=shots --tag=$R > storage_$R.log 2>&1
	echo "exit $?"
	grep -E "STORAGEQA|SCRIPT ERROR|Parse Error|ERROR:" storage_$R.log | grep -v "^STORAGEQA SHOT" | head -400
	grep -A3 -E "SCRIPT ERROR|Parse Error" storage_$R.log | head -40
	if ! grep -q "STORAGEQA SUMMARY res=$R .*fail=0 .*errors=0" storage_$R.log; then bad=1; fi
done
ls shots | head -200
[ $bad = 0 ] && echo "STORAGEQA GATE OK" || echo "STORAGEQA GATE BAD"
