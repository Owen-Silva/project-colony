#!/usr/bin/env bash
# Lane rock-home: the search work of each tick, old game (BASE) beside this one, the way-home part apart (home_split.py).
# Two copies of each side at the same time on one machine.
#   BASE=9dbdd22d4 SEED=37 DAYS=10 END=163968 bash tools/qa/cloud_home_split.sh
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/works_out
SEED=${SEED:-37} DAYS=${DAYS:-10} END=${END:-163968} WALL=${WALL:-3000}
mkdir -p "$OUT"
git worktree add -q /tmp/hs_old "$BASE" && git worktree add -q /tmp/hs_new HEAD || { echo "SPLIT GATE BAD no tree"; exit 1; }
cp tools/qa/bricks_town.gd tools/qa/idle_works.gd /tmp/hs_old/tools/qa/
python3 tools/qa/home_split.py patch /tmp/hs_new || { echo "SPLIT GATE BAD patch"; exit 1; }
git -C /tmp/hs_new diff --stat | tail -3
for d in old new; do bash tools/godot_import.sh "$G" /tmp/hs_$d "$OUT/import_$d.log" || { echo "SPLIT GATE BAD import $d"; exit 1; }; done
for d in old new; do for i in 1 2; do
	capped "$OUT/split_$d$i.log" $((WALL + 200)) "$G" --headless --path /tmp/hs_$d -s tools/qa/idle_works.gd -- --mode=town --seed="$SEED" --probe=1 --days="$DAYS" --wall="$WALL" --neutral=0 --late="${LATE:-0}" --crew=player --outpost=1 --homes=1 --ticks=1 &
done; done
wait
bad=0
for d in old1 old2 new1 new2; do
	f=$OUT/split_$d.log
	e=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f")
	grep -aE "^(HOME|HOMESUM|HD|QSUM|HASH|WORKS) " "$f" | sed "s/^/$d /"
	echo "$d errors=$e"
	[ "$e" = 0 ] && grep -aqE "^WORKS .* OK$" "$f" || { bad=1; grep -aE -A3 -m4 "SCRIPT ERROR|Parse Error|Error calling" "$f"; }
done
python3 tools/qa/home_split.py table "$END" "$OUT"/split_{old1,old2,new1,new2}.log || bad=1
echo "SPLIT GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
