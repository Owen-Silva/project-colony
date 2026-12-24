#!/usr/bin/env bash
# Lane left-ui: pictures at the six sizes (tools/qa/left_ui_shots.gd) in shots/after, and of BASE_SHA in shots/before.
# First every script is parsed; one that does not parse ends the run. Judge by "LEFT GATE OK|BAD" and look at the pictures.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
SIZES=${SIZES:-"1920x1080 1280x720 1024x768 393x852 320x568 568x320"}
X=tools/qa/left_ui_shots.gd
run() {
	mkdir -p "$S/$2"
	bash tools/godot_import.sh "$G" "$1" "$S/$2/import.log" || return 1
	capped "$S/$2/parse.log" 200 "$G" --headless --path "$1" --check-only -s $X
	if grep -aqE "Parse Error|Compile Error|Failed to load script" "$S/$2/parse.log" "$S/$2/import.log"; then
		grep -ahE -A2 "Parse Error|Compile Error|Failed to load script" "$S/$2/parse.log" "$S/$2/import.log" | cut -c1-250 | head -20
		echo "== $2: PARSE BAD"
		return 1
	fi
	echo "== $2: PARSE OK"
	for s in $SIZES; do
		capped "$S/$2/$s.log" 420 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
			-s $X --no-title --seed=424242 -- --size=$s --out="$S/$2/$s" --only="${ONLY:-}"
		echo "== $2 $s errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$S/$2/$s.log")"
		grep -aE "^LU |SCRIPT ERROR" "$S/$2/$s.log" | grep -v "LU ROW ok" | cut -c1-300 | sort | uniq -c | sort -rn | head -60
	done
}
if [ -n "${BASE_SHA:-}" ]; then
	rm -rf ../base_tree
	git worktree add -q ../base_tree "$BASE_SHA" || exit 1
	cp $X ../base_tree/tools/qa/
	run "$PWD/../base_tree" before &
fi
run "$PWD" after
wait
n=$(ls "$S"/after/*.log | grep -cE '[0-9]+x[0-9]+\.log')
d=$(cat "$S"/after/*x*.log | grep -acE '^LU DONE')
b=$(cat "$S"/after/*x*.log | grep -acE '^LU ROW BAD|SCRIPT ERROR|Parse Error|Error calling method')
echo "LEFT GATE $([ "$n" -gt 0 ] && [ "$n" = "$d" ] && [ "$b" = 0 ] && echo OK || echo BAD) sizes=$n done=$d bad=$b"
