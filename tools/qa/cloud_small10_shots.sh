#!/usr/bin/env bash
# Lane small-10: tools/qa/small10_shots.gd on this commit (shots/after) and on BASE_SHA (shots/before).
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --setup "<SGL>" --artifacts "shots/after/**,shots/before/**" -- "BASE_SHA=<sha> bash tools/qa/cloud_small10_shots.sh"
# Judge by one "S10 DONE" line per part, size and tree, errors 0, no "S10 BAD" in after, and "S10 SAME" for the wide windows.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
SIZES=${SIZES:-320x568 393x852 844x390 1280x720 1920x1080}
PARTS=${PARTS:-title tech}   # wx: tools/qa/small10_wx_shots.gd (the decoration beside live weather)
run() { # <tree> <after|before>
	mkdir -p "$S/$2"
	capped "$S/$2/import.log" 400 "$G" --headless --path "$1" --import
	if grep -qE 'SCRIPT ERROR|Parse Error' "$S/$2/import.log"; then echo "S10 IMPORT BAD $2"; grep -A2 -E 'SCRIPT ERROR|Parse Error' "$S/$2/import.log" | head -12; return; fi
	for s in $SIZES; do for p in $PARTS; do
		F=; [ $p = title ] || F=--no-title
		T=small10_shots.gd; [ $p = wx ] && T=small10_wx_shots.gd
		capped "$S/$2/${p}_$s.log" 300 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
			-s tools/qa/$T $F --seed=424242 -- --part=$p --size=$s --out="$S/$2/${p}_$s"
	done; done
}
if [ -n "${BASE_SHA:-}" ]; then
	rm -rf ../base_tree
	git worktree add -q ../base_tree "$BASE_SHA" || { echo "S10 base checkout failed"; exit 1; }
	cp tools/qa/small10_shots.gd tools/qa/small10_wx_shots.gd tools/qa/nits_3_shots.gd ../base_tree/tools/qa/
	run "$PWD/../base_tree" before &
fi
run "$PWD" after
wait
for t in before after; do for s in $SIZES; do for p in $PARTS; do
	L="$S/$t/${p}_$s.log"
	[ -f "$L" ] || continue
	echo "== $t $p $s errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "$L")"
	grep -A2 -E "SCRIPT ERROR|Parse Error|Error calling method" "$L" | cut -c1-300 | head -12
	awk '/^S10 BAD/ { p = $3; n[p]++; if (n[p] <= 5) print; next } /^S10/ { print } END { for (p in n) print "S10 COUNT " p " " n[p] }' "$L" | cut -c1-260
done; done; done
[ -n "${BASE_SHA:-}" ] || exit 0
for s in 1280x720 1920x1080; do for p in $PARTS; do
	[ -f "$S/after/${p}_$s/rects.txt" ] || continue
	if diff "$S/before/${p}_$s/rects.txt" "$S/after/${p}_$s/rects.txt" > "$S/diff_${p}_$s.txt"; then echo "S10 SAME $p $s"; else
		echo "S10 MOVED $p $s"; head -30 "$S/diff_${p}_$s.txt" | cut -c1-240; fi
done; done
