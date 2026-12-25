#!/usr/bin/env bash
# Lane idle-works: why workplaces stand empty while people have no work (tools/qa/idle_works.gd), in the released game
# (BASE, "old") and in this tree ("new"). Measures only.
# A side may end in a number: "old1" is the old game whose scripted player gives the first order after the charter one
# tick late, and nothing else; old against old1 shows how far two equal games drift apart.
# Lane young-towns: a side may end in lN instead ("newl30"): every order after day 1 goes out N ticks later. "auto" is
# this tree with a player who never sets the crew; "joined" is this tree with a player who follows the stone warning.
#   SEEDS="1 2 3 4" MODE=town DAYS=40 bash tools/qa/cloud_idle_works.sh
# Lane rock-path: "oldj" is the released game with that same player ("oldjl30": 30 ticks late). QS lines = each public quarry.
# Lane rock-idle-probe: IDLE=1 prints IDLE (each quarry with crew, every 6 h), IDLEV (new states) and IDLET rows to the log.
# Lane rock-home: HOMES=1 prints HOME (each tile or daily try refused for the way back), HOMESUM and HD (a hash a day).
# First a short pair with the probe off and on: the HASH must be the same, or the probe changes the town.
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "works_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_idle_works.sh"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-v0.3.0}
SIDES=${SIDES:-old new}
MODE=${MODE:-town}
DAYS=${DAYS:-40}
PAIR_DAYS=${PAIR_DAYS:-6}
WALL=${WALL:-4200}
SEEDS=${SEEDS:-1 2 3 4}
OUT=$PWD/works_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "WORKS GATE BAD import"; exit 1; }
case " $SIDES " in *" old"*)
	rm -rf /tmp/worksbase
	git worktree add -q /tmp/worksbase "$BASE" || { echo "WORKS GATE BAD no base"; exit 1; }
	cp tools/qa/bricks_town.gd tools/qa/idle_works.gd /tmp/worksbase/tools/qa/
	bash tools/godot_import.sh "$G" /tmp/worksbase "$OUT/import_old.log" || { echo "WORKS GATE BAD import base"; exit 1; }
esac
# Lane v032-join: "norefill" and "nostore" are this tree with one change of v0.3.2 switched off, to see what it does.
for side in $SIDES; do
	case $side in
	norefill) F=_crew_refill; R= ;;
	nostore) F=_store_sale; R=' ""' ;;
	*) continue ;;
	esac
	git worktree add -q "/tmp/w_$side" HEAD || { echo "WORKS GATE BAD no $side"; exit 1; }
	sed -i "s/^\(func $F(.*:\)\$/\1\n\tif true:\n\t\treturn$R/" "/tmp/w_$side/sim/citizens/citizens.gd"
	git -C "/tmp/w_$side" diff --stat | tail -1
	[ "$(git -C "/tmp/w_$side" diff --numstat | cut -f1)" = 2 ] || { echo "WORKS GATE BAD $side changed nothing"; exit 1; }
	cp tools/qa/bricks_town.gd tools/qa/idle_works.gd "/tmp/w_$side/tools/qa/"
	bash tools/godot_import.sh "$G" "/tmp/w_$side" "$OUT/import_$side.log" || { echo "WORKS GATE BAD import $side"; exit 1; }
done
one() {   # side seed probe days log
	local d=.
	local late=${1#old} by=0 crew=player out=0
	case $1 in oldj*) d=/tmp/worksbase; late=${1#oldj}; out=1 ;; old*) d=/tmp/worksbase ;; no[rs]*) d=/tmp/w_$1; late=0 ;; auto*) late=${1#auto}; crew=auto ;; joined*) late=${1#joined}; out=1 ;; *) late=${1#new} ;; esac
	case $late in l*) by=${late#l}; late=0 ;; esac
	capped "$OUT/$5.log" $((WALL + 200)) "$G" --headless --path "$d" -s tools/qa/idle_works.gd -- --mode="$MODE" --seed="$2" --probe="$3" --days="$4" --wall="$WALL" --neutral="${late:-0}" --late="$by" --crew="$crew" --outpost="$out" --walks="${WALKS:-0}" --idle="${IDLE:-0}" --homes="${HOMES:-0}"
}
errs() { grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$1"; }
bad=0
first=${SEEDS%% *}
PAIRS=""; for side in $SIDES; do case $side in old|new|joined) PAIRS="$PAIRS $side" ;; esac; done
for side in $PAIRS; do for p in 0 1; do one "$side" "$first" $p "$PAIR_DAYS" "pair_${side}_$p" & done; done
wait
for side in $PAIRS; do
	a=$(grep -a "^HASH " "$OUT/pair_${side}_0.log"); b=$(grep -a "^HASH " "$OUT/pair_${side}_1.log")
	echo "PAIR $side off[$a] on[$b] $([ -n "$a" ] && [ "$a" = "$b" ] && echo SAME || echo DIFFERENT) errors=$(errs "$OUT/pair_${side}_0.log")/$(errs "$OUT/pair_${side}_1.log")"
	[ -n "$a" ] && [ "$a" = "$b" ] || bad=1
	for p in 0 1; do grep -aE -A3 -m4 "SCRIPT ERROR|Parse Error|Error calling" "$OUT/pair_${side}_$p.log" && bad=1; done
done
[ $bad = 0 ] || { echo "WORKS GATE BAD pair"; exit 1; }
for s in $SEEDS; do for side in $SIDES; do
	while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
	one "$side" "$s" 1 "$DAYS" "${side}_$s" &
done; done
wait
for s in $SEEDS; do for side in $SIDES; do
	f=$OUT/${side}_$s.log
	echo "$side $(grep -a "^WORKS " "$f") errors=$(errs "$f")"
	grep -aE "^(CHARTER|HD|HOME|HOMESUM|IDLET|WALK|WSUM|YT|YF|YE|YC|YS|TOT|NEUTRAL|VAL|JN|CL|JM|QS|QSUM|RC|ST|HASH) " "$f" | sed "s/^/$side /"
	[ "$(errs "$f")" = 0 ] && grep -aqE "^WORKS .* OK$" "$f" || bad=1
done; done
echo "WORKS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
