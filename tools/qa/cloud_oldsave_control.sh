#!/usr/bin/env bash
# The control for cloud_births_oldsave.sh: is a town that shows no wedding in 4 days after loading like that in its own build too?
# Towns of OLD (a tag or commit), one for each of SEEDS, are played on for DAYS2 days in OLD itself, in each of MID and here.
# Then what loading changes in the save here (oldsave_same.gd). It judges nothing but script errors: read the rows.
#   OLD=v0.3.2 MID="dba1722cb" SEEDS="1 2 3" bash tools/qa/cloud_oldsave_control.sh     (needs --fetch-depth 0)
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/town_out
OLD=${OLD:-v0.3.2}
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "CONTROL BAD import"; exit 1; }
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head
grep -q "PARSE GATE OK" parse.log || { echo "CONTROL BAD (a script does not load)"; exit 1; }
git fetch -q --tags origin
for t in $OLD ${MID:-}; do
	git worktree add -q --detach "/tmp/c_$t" "$t" || { echo "CONTROL BAD no $t"; exit 1; }
	cp tools/qa/bricks_town.gd tools/qa/births_oldsave.gd tools/qa/oldsave_same.gd "/tmp/c_$t/tools/qa/"
	bash tools/godot_import.sh "$G" "/tmp/c_$t" "$OUT/import_$t.log" || { echo "CONTROL BAD import $t"; exit 1; }
done
ln -sfn "$PWD" /tmp/c_here
for s in ${SEEDS:-1 2}; do
	(
		capped "$OUT/make_$s.log" 5000 "$G" --headless --path "/tmp/c_$OLD" -s tools/qa/bricks_town.gd -- --seed=$s --wall=4800 --days="${DAYS:-30}" --save="/tmp/c_$s.json"
		for t in $OLD ${MID:-} here; do
			capped "$OUT/play_${s}_$t.log" 3000 "$G" --headless --path "/tmp/c_$t" -s tools/qa/births_oldsave.gd -- --file="/tmp/c_$s.json" --days="${DAYS2:-8}"
			capped "$OUT/same_${s}_$t.log" 600 "$G" --headless --path "/tmp/c_$t" -s tools/qa/oldsave_same.gd -- --file="/tmp/c_$s.json"
		done
	) &
done
wait
bad=0
for s in ${SEEDS:-1 2}; do
	grep -ah "^HASH " "$OUT/make_$s.log" | sed "s/^/seed $s /"
	for t in $OLD ${MID:-} here; do
		grep -ahE "^(OLDSAVE|SAMESAVE) " "$OUT/play_${s}_$t.log" "$OUT/same_${s}_$t.log" | cut -c1-260 | sed "s/^/seed $s $t: /"
		grep -ahm 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT/play_${s}_$t.log" "$OUT/same_${s}_$t.log" && bad=1
		grep -aq "^SAMESAVE end [0-9]" "$OUT/same_${s}_$t.log" || bad=1
	done
done
echo "CONTROL $([ $bad = 0 ] && echo DONE || echo BAD)"
