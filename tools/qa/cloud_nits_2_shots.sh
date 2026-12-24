#!/usr/bin/env bash
# Lane nits-2: tools/qa/nits_2_shots.gd on this commit (shots/after) and on BASE_SHA (shots/before), four sizes.
# 1024x768 is the smallest computer window: its scale is 2, so Overview and Government take their phone layout there.
# cloudtest --committed --display --fetch-depth 0 --timeout 120 --setup "<SGL>" --artifacts "shots/after/**,shots/before/*/sheet_*.png,shots/before/*.log" -- "BASE_SHA=<sha> bash tools/qa/cloud_nits_2_shots.sh"
# Judge by eight "N2 DONE" lines and no SCRIPT ERROR, then look at the pictures.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S/after" "$S/before"
run() { # <tree> <after|before>
	capped "$S/$2/import.log" 400 "$G" --headless --path "$1" --import
	for s in ${SIZES:-1024x768 1280x720 393x852 1920x1080}; do
		local t=$SECONDS
		capped "$S/$2/$s.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
			-s tools/qa/nits_2_shots.gd --no-title -- --size=$s --out="$S/$2/$s"
		echo "== $2 $s took $((SECONDS - t)) s"
		grep -E -A2 "^N2|SCRIPT ERROR|Parse Error|Error calling method" "$S/$2/$s.log" | cut -c1-330 | head -260
	done
}
run "$PWD" after
[ -n "${BASE_SHA:-}" ] || exit 0      # no BASE_SHA: only this commit
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE_SHA" || { echo "N2 base checkout failed"; exit 1; }
cp tools/qa/nits_2_shots.gd ../base_tree/tools/qa/
run "$PWD/../base_tree" before
