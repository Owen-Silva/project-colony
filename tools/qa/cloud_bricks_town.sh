#!/usr/bin/env bash
# Lane bricks-031: the same scripted town (tools/qa/bricks_town.gd) in the released game (BASE, "old") and in this tree
# ("new"). Judge the new ones by their TOWN3 lines: lv3=.. counts the finished public level 3 buildings.
#   BASE=5e460aafb SEEDS="1 2" ARGS="--days=40 --raise=3" SIDES="old new" bash tools/qa/cloud_bricks_town.sh
# Side old1, old2, old3: the released game with the first order after the charter that many ticks late (chance alone);
# new7: the same in this tree. newkeep, oldkeep: the player also sets a coal reserve of 50 (with --power=1 in ARGS); newbare: without the power count (same HASH?). With --late-from=DAY in ARGS he looks that much later all the time from that day on.
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "town_out/*.log" --setup "$SH" -- "SEEDS='1 2' bash tools/qa/cloud_bricks_town.sh"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-5e460aafb}
SIDES=${SIDES:-old new}
# ROWS="new:1 newkeep:1" names the games one by one; else every seed on every side.
[ -n "${ROWS:-}" ] || ROWS=$(for s in ${SEEDS:-1 2 3 4}; do for side in $SIDES; do echo "$side:$s"; done; done)
OUT=$PWD/town_out
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${PARSE:-all}" || { echo "TOWN GATE BAD parse"; exit 1; }   # imports too
case " $(echo $ROWS) " in *" old"*)
	rm -rf /tmp/townbase
	git worktree add -q /tmp/townbase "$BASE" || { echo "TOWN GATE BAD no base"; exit 1; }
	cp tools/qa/bricks_town.gd tools/qa/power_hours.gd /tmp/townbase/tools/qa/
	bash tools/godot_import.sh "$G" /tmp/townbase "$OUT/import_old.log" || { echo "TOWN GATE BAD import base"; exit 1; }
esac
for row in $ROWS; do s=${row#*:} side=${row%%:*}
	d=. late=0 keep=
	case $side in old*) d=/tmp/townbase; late=${side#old} ;; new*) late=${side#new} ;; esac
	case $late in keep) late=0 keep=--coalkeep=50 ;; bare) late=0 keep=--power=0 ;; esac
	capped "$OUT/${side}_$s.log" 9000 "$G" --headless --path "$d" -s tools/qa/bricks_town.gd -- --seed="$s" --wall=8700 --neutral="${late:-0}" $keep ${ARGS:---days=40} &
done
wait
bad=0
for row in $ROWS; do s=${row#*:} side=${row%%:*}
	f=$OUT/${side}_$s.log
	grep -aE "^(HASH|TOWN3|CLOSED|CLOSEDB|CLOSEDSUM|POWER|KEEP) " "$f" | cut -c1-900 | sed "s/^/$side /"
	grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$f" && bad=1
	case $side in new*) ;; *) continue ;; esac; { grep -aqE "^TOWN3 .* end=days .* OK$" "$f" || bad=1; }
done
echo "TOWN GATE $([ $bad = 0 ] && echo OK || echo BAD)"
