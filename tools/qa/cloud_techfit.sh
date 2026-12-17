#!/usr/bin/env bash
# Lane fs-tech, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/techfit_qa.gd opens the Research screen
# with 12 queued in a running game at 1280x720 and 1920x1080, checks the fit, shots into shots/<res>/.
# Judge by "TECHQA GATE OK|BAD" per size and the closing "TECHFIT GATE OK|BAD".
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/qa/cloud_techfit.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
$G --headless --path . --import >/dev/null 2>&1
bad=0
for R in ${TECHFIT_RES:-1280x720 1920x1080}; do
	mkdir -p shots/$R
	echo "== $R techfit_qa"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/techfit_qa.gd \
		--no-title -- --out=shots/$R > techfit_$R.log 2>&1
	echo "exit $?"
	grep -aE "TECHQA|SCRIPT ERROR|Parse Error|ERROR:" techfit_$R.log | head -60
	grep -q "TECHQA GATE OK" techfit_$R.log || bad=1
	grep -q "SCRIPT ERROR" techfit_$R.log && bad=1
done
echo "TECHFIT GATE $([ $bad = 0 ] && echo OK || echo BAD)"
