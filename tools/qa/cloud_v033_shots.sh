#!/usr/bin/env bash
# Lane v033-join: tools/qa/v033_shots.gd on this commit ("new") and on BASE_SHA's whole tree ("old"), three sizes.
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL>" --artifacts "shots/**" -- "BASE_SHA=<full sha> bash tools/qa/cloud_v033_shots.sh"
# Judge by "V33 GATE OK" (six DONE lines; on the new tree no script error, no box over the panel, the reserve help up and inside the window), then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
bad=0
mkdir -p "$S"
run() { # <tree> <new|old>
	timeout 600 "$G" --headless --path "$1" --import >/dev/null 2>&1
	for R in 1280x720 393x852 320x568; do
		L=$S/$2-$R.log
		timeout 600 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path "$1" --resolution $R --rendering-driver opengl3 \
			-s tools/qa/v033_shots.gd --no-title -- --out="$S" --tag=$R --pre=$2 2>&1 | head -c 20000000 >"$L"
		grep -E -A2 "^V33|SCRIPT ERROR|Parse Error" "$L" | cut -c1-330 | head -40
		grep -q "^V33 DONE $R $2" "$L" || bad=1
		[ "$2" = new ] || continue
		grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$L" && bad=1
		grep -q "tip after key 1: panel shown true, box up false" "$L" || { echo "V33 BAD $R: the hover box stands over the build panel"; bad=1; }
		grep -q "reserve help up true .* in the window true" "$L" || { echo "V33 BAD $R: no reserve help in the window"; bad=1; }
	done
}
run "$PWD" new
git worktree add -q ../base_tree "$BASE_SHA" || { echo "V33 no base"; exit 1; }
cp tools/qa/v033_shots.gd ../base_tree/tools/qa/
run "$PWD/../base_tree" old
[ $bad = 0 ] && echo "V33 GATE OK" || echo "V33 GATE BAD"
