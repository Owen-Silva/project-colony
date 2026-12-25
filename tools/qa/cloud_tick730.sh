#!/usr/bin/env bash
# tick-730: the speed test's heaviest tick (step 730 = the game's tick 750, an hour's first), tree by tree on ONE machine.
# 1 the real speed test, v0.3.1 and HEAD in turn; 2 the same town without drawing, every merge since v0.3.1 that touches sim/;
# 3 26 hours of that town and of the big-town test's towns; 4 the functions of the heaviest ticks (timers round all of sim/).
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --setup "<SGL>" -- "bash tools/qa/cloud_tick730.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
Q=$PWD/tools/qa/t730
BASE=${BASE_SHA:-a409cb466}
W=/tmp/t7; mkdir -p $W; ALL=$W/all.log; : >$ALL
say() { echo "== $(date +%T) $*"; }
bash tools/godot_import.sh "$G" . || exit 1
git worktree add -q /tmp/base "$BASE"; bash tools/godot_import.sh "$G" /tmp/base || exit 1
git worktree add -q /tmp/head HEAD; cp -r .godot /tmp/head/
for t in base head; do
	cp tools/bigtown_bench.gd /tmp/$t/tools/bigtown_bench.gd
	cp -r /tmp/$t /tmp/${t}w; rm -f /tmp/${t}w/.git
	python3 $Q/patch.py /tmp/$t plain; python3 $Q/patch.py /tmp/${t}w wrap
	for d in $t ${t}w; do
		for f in sim/t730.gd sim/colony.gd sim/sim.gd sim/sim_clock.gd sim/citizens/host_colony.gd tools/t730_probe.gd; do
			timeout 120 "$G" --headless --path /tmp/$d --check-only -s $f >$W/c.log 2>&1
			grep -qE "Parse Error|SCRIPT ERROR" $W/c.log && { echo "PARSE BAD $d $f"; grep -E -A2 "Parse Error|SCRIPT ERROR" $W/c.log | head -9; [ $d = $t ] && exit 1; }
		done
	done
done
say "parse check done"
run() {   # run <tree> <out file> <last step> [ENV=..]: the town without drawing
	local t=$1 o=$2 n=$3; shift 3
	env T7_OUT=$o T7_LAST=$n "$@" timeout 900 "$G" --headless --path $t -s tools/t730_probe.gd >$W/r.log 2>&1
	cat $W/r.log >>$ALL; grep -aE "^T7|SCRIPT ERROR|Parse Error" $W/r.log | cut -c1-1200 | head -40
}
say "1 the real speed test"
for i in 1 2 3 4; do for t in base head; do
	T7_OUT=$W/real_$t.$i T7_LAST=800 timeout 200 "$G" --path /tmp/$t --seed=77 --bench=40 --resolution 1280x720 --rendering-driver opengl3 >$W/r.log 2>&1
	cat $W/r.log >>$ALL; echo "$t $i $(grep -aE '^T7 end|SCRIPT ERROR' $W/r.log | head -2)"
done; done
python3 $Q/cmp.py steps - base="$W/real_base.*" head="$W/real_head.*"
say "2 every merge that touches sim/"
L=""
for c in $(git rev-list --first-parent --reverse $BASE..HEAD); do
	[ -n "$(git diff --name-only $c^1 $c -- sim)" ] && L="$L $c"
done
N=""
for c in $BASE $L; do
	s=$(git rev-parse --short=9 $c); N="$N $s"
	git worktree add -q /tmp/m_$s $c; rm -rf /tmp/m_$s/.godot; ln -s /tmp/head/.godot /tmp/m_$s/.godot
	cp tools/bigtown_bench.gd /tmp/m_$s/tools/; python3 $Q/patch.py /tmp/m_$s plain
done
say "trees ready:$N"
for i in 1 2 3 4 5; do
	for s in $N; do echo "$s $i $(run /tmp/m_$s $W/m_$s.$i 800)" >>$W/m.txt; done
	N=$(echo $N | awk '{for (i = 4; i <= NF; i++) printf "%s ", $i; print $1, $2, $3}')
done
sort -u -k1,1 $W/m.txt | cut -c1-200
A=""; for c in $BASE $L; do s=$(git rev-parse --short=9 $c); A="$A $s=$W/m_$s.*"; done
set -f; python3 $Q/cmp.py steps - $A; set +f
for c in $L; do git log -1 --format='  %h %s' --abbrev=9 $c | cut -c1-110; done
say "3 and 4: 26 hours, then the functions of the heaviest ticks"
hours() {   # hours <name> <repeats> [ENV=..]
	local nm=$1 k=$2; shift 2
	say "town $nm"
	for i in $(seq $k); do for t in base head; do echo "$t $i $(run /tmp/$t $W/$nm.$t.$i 19500 "$@")"; done; done
	python3 $Q/cmp.py hours $W/$nm.want base="$W/$nm.base.*" head="$W/$nm.head.*"
	for t in base head; do echo "FUNCTIONS $nm $t"; run /tmp/${t}w $W/x 19500 "$@" T7_WANT=$(cat $W/$nm.want); done
}
hours bench 3 T7_TOWN=bench
hours big120 2 T7_TOWN=big T7_POP=120
hours big500 2 T7_TOWN=big T7_POP=500
echo "script errors: $(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' $ALL)"; grep -aE -A2 'SCRIPT ERROR|Parse Error' $ALL | sort | uniq -c | sort -rn | head -6
say "TICK730 ENDED"
