#!/usr/bin/env bash
# Lane gov-phone, cloud (xvfb + llvmpipe): tools/qa/gov_phone_qa.gd at five sizes on this commit, then on the ui folder of
# BASE_SHA (the game before the lane). At 1024 px and wider the panels' pixels must be the same in both.
# cloudtest --committed --timeout 60 --artifacts "shots/*.png,gp_*.log" --setup "<SGL + xvfb>" -- "BASE_SHA=<sha> bash tools/qa/cloud_gov_phone_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
bad=0
go() {
	$G --headless --path . --import >/dev/null 2>&1
	for R in ${GP_RES:-320x568 393x852 1024x768 1280x720 1920x1080}; do
		timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/gov_phone_qa.gd --no-title \
			-- --out=shots --tag=$R --pre=$1 2>&1 | head -c 20000000 > gp_$1_$R.log
		echo "== $1 $R"
		grep -A3 -E "SCRIPT ERROR|Parse Error|Error calling method|GPHONE error" gp_$1_$R.log | cut -c1-300 | head -20
		grep -E "GPHONE (STRIP|CLOSE|note|SUMMARY)" gp_$1_$R.log | cut -c1-900
		[ $1 = new ] && grep "GPHONE SAY" gp_$1_$R.log | cut -c1-330 | head -120
		grep -q "GPHONE SUMMARY res=$R .*errors=0" gp_$1_$R.log || bad=1
	done
}
go new
if [ -n "${BASE_SHA:-}" ]; then
	git fetch -q --depth 1 origin "$BASE_SHA" && rm -rf ui && git checkout -q FETCH_HEAD -- ui game/waypoint_markers.gd game/courier_layer.gd && echo "BEFORE: ui and map names of $BASE_SHA" || { echo "no base"; bad=1; }
	go old
	for R in 1024x768 1280x720 1920x1080; do
		grep -h "GPHONE PIX" gp_new_$R.log > n.txt; grep -h "GPHONE PIX" gp_old_$R.log > o.txt
		echo "PIXELS $R: $(grep -cFxf o.txt n.txt) of $(wc -l < n.txt) panels the same"
		[ -s n.txt ] && diff o.txt n.txt || { echo "PIXELS $R DIFFER"; bad=1; }
	done
fi
[ $bad = 0 ] && echo "GPHONE GATE OK" || echo "GPHONE GATE BAD"
