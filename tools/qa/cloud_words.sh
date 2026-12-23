#!/usr/bin/env bash
# Lane words-1222, cloud (cloudtest --committed --display --timeout 30 --setup "<SGL>" --artifacts "shots/**"): the
# pictures of tools/qa/words_shots.gd. "WORDS OK" at the end when all passed; then LOOK at shots/.
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
timeout 600 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/words_shots.gd -- --no-title --seed=${SEED:-612} --out=shots >shots/words.log 2>&1
grep -E "^WD|SCRIPT ERROR|Parse Error|^ +at: " shots/words.log | head -80
if grep -qE "^WD SUMMARY pass=[1-9][0-9]* fail=0" shots/words.log && ! grep -q "SCRIPT ERROR" shots/words.log; then
	echo "WORDS OK"
else
	echo "WORDS BAD"
	exit 1
fi
