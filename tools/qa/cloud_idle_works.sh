#!/usr/bin/env bash
# Lane idle-works: why workplaces stand empty while people have no work (tools/qa/idle_works.gd), in the released game
# (BASE, "old") and in this tree ("new"). Measures only.
# A side may end in a number: "old1" is the old game whose scripted player gives every order after the charter one
# tick late, and nothing else; old against old1 shows how far two equal games drift apart.
# REFS="joined=034ecf136 a=<commit>" names more sides, each the game of that commit ("joined", "joined1", "a7"). Only the
# scripted player and the probe come from this tree.
#   SEEDS="1 2 3 4" MODE=town DAYS=40 bash tools/qa/cloud_idle_works.sh
# REFS="b=<commit>+<commit2>+<commit3>:<file>" is <commit> with the change of <commit2> and one file of <commit3> put on
# it in the runner; TREE=<git tree id> stops the run if that is not exactly the tree meant.
# TESTS="b:test_late_firm" runs unit tests in that side's tree before the games; a red one stops the run.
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
declare -A REF
for row in ${REFS:-}; do REF[${row%%=*}]=${row#*=}; done
for name in "${!REF[@]}"; do
	case " $SIDES" in *" $name"*) ;; *) continue ;; esac
	IFS=+ read -ra parts <<<"${REF[$name]}"
	git worktree add -q "/tmp/r_$name" "${parts[0]}" || { echo "WORKS GATE BAD no $name"; exit 1; }
	for x in "${parts[@]:1}"; do
		case $x in
		*:*) git -C "/tmp/r_$name" checkout "${x%%:*}" -- "${x#*:}" ;;
		*) git -C "/tmp/r_$name" cherry-pick -n "$x" ;;
		esac || { echo "WORKS GATE BAD $name does not take $x"; exit 1; }
	done
	tree=$(git -C "/tmp/r_$name" write-tree)
	echo "REF $name $(git -C "/tmp/r_$name" rev-parse --short=9 HEAD) tree=$tree"
	[ -z "${TREE:-}" ] || [ "${#parts[@]}" = 1 ] || [ "$tree" = "$TREE" ] || { echo "WORKS GATE BAD $name is not the tree $TREE"; exit 1; }
	cp tools/qa/bricks_town.gd tools/qa/idle_works.gd "/tmp/r_$name/tools/qa/"
	bash tools/godot_import.sh "$G" "/tmp/r_$name" "$OUT/import_$name.log" || { echo "WORKS GATE BAD import $name"; exit 1; }
done
for row in ${TESTS:-}; do
	f=$OUT/${row#*:}.log
	COLONY_TEST_ONLY=${row#*:} capped "$f" 900 "$G" --headless --path "/tmp/r_${row%%:*}" -s tests/run_tests.gd
	echo "TEST $row $(grep -aE '[0-9]+ passed' "$f" | tail -1) errors=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f")"
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$f" && ! grep -aqE "SCRIPT ERROR|Parse Error|Error calling" "$f" || { echo "WORKS GATE BAD test $row"; exit 1; }
done
one() {   # side seed probe days log
	local d=.
	local late=${1#old}
	case $1 in old*) d=/tmp/worksbase ;; no[rs]*) d=/tmp/w_$1; late=0 ;; *) late=${1#new} ;; esac
	local name=${1%%[0-9]*}
	[ -n "${REF[$name]:-}" ] && { d=/tmp/r_$name; late=${1#"$name"}; }
	capped "$OUT/$5.log" $((WALL + 200)) "$G" --headless --path "$d" -s tools/qa/idle_works.gd -- --mode="$MODE" --seed="$2" --probe="$3" --days="$4" --wall="$WALL" --neutral="${late:-0}"
}
errs() { grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$1"; }
bad=0
first=${SEEDS%% *}
PAIRS=""; for side in $SIDES; do case $side in old|new) PAIRS="$PAIRS $side" ;; esac; done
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
	grep -aE "^(CHARTER|SG|TOT|NEUTRAL|VAL|JN|TR|CL|JM|HASH) " "$f" | sed "s/^/$side /"
	[ "$(errs "$f")" = 0 ] && grep -aqE "^WORKS .* OK$" "$f" || bad=1
done; done
echo "WORKS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
