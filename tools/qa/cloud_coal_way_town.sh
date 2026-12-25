#!/usr/bin/env bash
# Lane coal-way: tools/qa/coal_way_town.gd in the tree before the lane (BASE) and in this one. Every DAYH line must be the
# same in both: telling the player changes nothing in his town. Judge by "WAYTOWN GATE OK|BAD".
#   SEEDS="1 2 3 4" ARGS="--days=60 --raise=4 --rock=1" bash tools/qa/cloud_coal_way_town.sh   (--fetch-depth 0)
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-3b9dde85d}
OUT=$PWD/town_out
mkdir -p "$OUT"
rm -rf /tmp/townbase
git worktree add -q /tmp/townbase "$BASE" || { echo "WAYTOWN GATE BAD no base"; exit 1; }
cp tools/qa/coal_way_town.gd /tmp/townbase/tools/qa/
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "WAYTOWN GATE BAD import"; exit 1; }
bash tools/godot_import.sh "$G" /tmp/townbase "$OUT/import_old.log" || { echo "WAYTOWN GATE BAD import base"; exit 1; }
for s in ${SEEDS:-1 2 3 4}; do for side in old new; do
	d=.
	[ "$side" = old ] && d=/tmp/townbase
	capped "$OUT/${side}_$s.log" 9600 "$G" --headless --path "$d" -s tools/qa/coal_way_town.gd -- --seed="$s" --wall=9300 ${ARGS:---days=60 --raise=4 --rock=1} &
done; done
wait
bad=0
for s in ${SEEDS:-1 2 3 4}; do
	for side in old new; do
		f=$OUT/${side}_$s.log
		grep -aE "^(SAID|HASH|TOWN3) " "$f" | cut -c1-500 | sed "s/^/$side $s /"
		grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$f" && bad=1
		grep -aqE "^TOWN3 .*OK$" "$f" || { echo "seed $s $side did not finish"; bad=1; }
		grep -aE "^DAYH " "$f" >"$OUT/${side}_$s.dayh"
	done
	echo "seed $s: notes $(grep -ac '^NOTE ' "$OUT/new_$s.log")"
	if [ -s "$OUT/new_$s.dayh" ] && cmp -s "$OUT/old_$s.dayh" "$OUT/new_$s.dayh"; then echo "seed $s: $(wc -l <"$OUT/new_$s.dayh") half days, all the same"
	else echo "seed $s DIFFERS"; diff "$OUT/old_$s.dayh" "$OUT/new_$s.dayh" | head -6; bad=1; fi
done
echo "WAYTOWN GATE $([ $bad = 0 ] && echo OK || echo BAD)"
