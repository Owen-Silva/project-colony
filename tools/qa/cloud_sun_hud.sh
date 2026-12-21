#!/usr/bin/env bash
# Lane sun-l6, cloud (cloudtest --display): the sun + weather HUD in the running game at 1280x720 and 1920x1080, shots
# into shots/. "SUNHUD GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
mkdir -p shots
bad=0
for R in 1280x720 1920x1080; do
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/sun_hud_shots.gd --no-title --seed=424242 \
		-- --out=shots --tag=$R > sunhud_$R.log 2>&1
	echo "== $R exit $?"
	grep -A3 -E "SUNHUD|SCRIPT ERROR|Parse Error" sunhud_$R.log | head -150
	grep -q "SUNHUD SUMMARY res=$R fail=0 errors=0" sunhud_$R.log || bad=1
done
[ $bad = 0 ] && echo "SUNHUD GATE OK" || echo "SUNHUD GATE BAD"
