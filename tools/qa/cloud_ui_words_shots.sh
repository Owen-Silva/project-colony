#!/usr/bin/env bash
# Lane ui-words: tools/qa/ui_words_shots.gd on this commit (shots/after) and on BASE_SHA (shots/before), both sizes.
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --setup "<SGL>" --artifacts "shots/**" -- "BASE_SHA=<sha> bash tools/qa/cloud_ui_words_shots.sh"
# Judge by eight "UW DONE" lines and no SCRIPT ERROR, then look at the pictures.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S/after" "$S/before"
run() { # <tree> <after|before>
	timeout 400 "$G" --headless --path "$1" --import >/dev/null 2>&1
	for s in 1280x720 1920x1080; do
		for p in camp town; do
			timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
				-s tools/qa/ui_words_shots.gd -- --size=$s --part=$p --out="$S/$2" >"$S/$2/$p-$s.log" 2>&1
			echo "== $2 $p $s exit $?"
			grep -E -A2 "^UW|SCRIPT ERROR|Parse Error" "$S/$2/$p-$s.log" | cut -c1-330 | head -60
		done
	done
}
run "$PWD" after
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE_SHA" || { echo "UW base checkout failed"; exit 1; }
cp tools/qa/ui_words_shots.gd ../base_tree/tools/qa/
run "$PWD/../base_tree" before
