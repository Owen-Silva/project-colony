#!/usr/bin/env bash
# Lane nits-3: tools/qa/nits_3_shots.gd on this commit (shots/after) and on BASE_SHA (shots/before), side by side.
# cloudtest --committed --display --fetch-depth 0 --timeout 120 --setup "<SGL>" --artifacts "shots/after/**,shots/before/**" -- "BASE_SHA=<sha> bash tools/qa/cloud_nits_3_shots.sh"
# Judge by one "N3 DONE" line per size and tree and no SCRIPT ERROR: before shows the faults, after none. "N3 SAME" says
# whether every word and button stands where it stood in the two desktop windows.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
SIZES=${SIZES:-1024x768 960x540 1280x720 1920x1080 393x852 960x1080}
run() { # <tree> <after|before>
	mkdir -p "$S/$2"
	capped "$S/$2/import.log" 400 "$G" --headless --path "$1" --import
	for s in $SIZES; do
		capped "$S/$2/$s.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
			-s tools/qa/nits_3_shots.gd --no-title --seed=424242 -- --size=$s --out="$S/$2/$s"
	done
}
if [ -n "${BASE_SHA:-}" ]; then
	rm -rf ../base_tree
	git worktree add -q ../base_tree "$BASE_SHA" || { echo "N3 base checkout failed"; exit 1; }
	cp tools/qa/nits_3_shots.gd ../base_tree/tools/qa/
	run "$PWD/../base_tree" before &
fi
run "$PWD" after
wait
for t in before after; do
	for s in $SIZES; do
		[ -f "$S/$t/$s.log" ] || continue
		echo "== $t $s"
		echo "errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "$S/$t/$s.log")"
		grep -A2 "SCRIPT ERROR\|Parse Error\|Error calling method" "$S/$t/$s.log" | cut -c1-300 | head -12
		# every line but the faults, the first 4 faults of each page, and how many each page has
		awk '/^N3 FAULT/ { p = $3; n[p]++; if (n[p] <= 4) print; next } /^N3/ { print } END { for (p in n) print "N3 COUNT " p " " n[p] }' "$S/$t/$s.log" | cut -c1-260
	done
done
[ -n "${BASE_SHA:-}" ] || exit 0
for s in 1280x720 1920x1080; do
	[ -f "$S/after/$s/rects.txt" ] || continue
	if diff "$S/before/$s/rects.txt" "$S/after/$s/rects.txt" > "$S/diff_$s.txt"; then echo "N3 SAME $s"; else
		echo "N3 MOVED $s"; head -60 "$S/diff_$s.txt" | cut -c1-240; fi
done
