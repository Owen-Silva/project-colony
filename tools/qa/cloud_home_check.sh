#!/usr/bin/env bash
# Lanes home-check and home-keep, cloud only: tools/qa/home_check.gd on this tree ("new") and on the base of lane
# home-keep ("old"). WHAT = play (the play town on SEEDS maps, three public buildings placed after signing), towns
# (bricks_town.gd's towns SEEDS) or both. Parse check first (stops there), then a pair with the probe off and on (the HASH must be the same),
# then every town, four at a time. The logs are in home_out/; the SUM lines and the GATE line end this one.
# cloudtest --committed --fetch-depth 0 --timeout 170 --artifacts "home_out/*.log" --setup "$SH" -- "bash tools/qa/cloud_home_check.sh"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD:-bd015683bab7c3ec5d2c61e90768fa4a5e6cea68}
WALL=${WALL:-5400}
SEEDS=${SEEDS:-1 2 3 4}
WHAT=${WHAT:-play towns}
OUT=$PWD/home_out
mkdir -p "$OUT"
parse() {   # tree
	local o
	o=$(timeout 180 "$G" --headless --path "$1" --check-only -s tools/qa/home_check.gd 2>&1)
	if echo "$o" | grep -qE "SCRIPT ERROR|Parse Error"; then echo "PARSE BAD $1"; echo "$o" | grep -A2 -E "SCRIPT ERROR|Parse Error" | head -12; return 1; fi
	echo "PARSE OK $1"
}
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "HOME GATE BAD import"; exit 1; }
parse . || { echo "HOME GATE BAD parse"; exit 1; }
git worktree add -q /tmp/homeold "$OLD" || { echo "HOME GATE BAD no old tree"; exit 1; }
cp tools/qa/bricks_town.gd tools/qa/home_check.gd /tmp/homeold/tools/qa/
bash tools/godot_import.sh "$G" /tmp/homeold "$OUT/import_old.log" || { echo "HOME GATE BAD import old"; exit 1; }
parse /tmp/homeold || { echo "HOME GATE BAD parse old"; exit 1; }
one() {   # log tree args...
	local log=$1 d=. keep=floor
	[ "$2" = old ] && d=/tmp/homeold keep=state
	shift 2
	capped "$OUT/$log.log" $((WALL + 200)) "$G" --headless --path "$d" -s tools/qa/home_check.gd -- --tag="$log" --wall="$WALL" --keep=$keep "$@"
	echo "--- $log"
	grep -aE "^HC (SIGNED|SUM|SITE|SITES|PLACED|HASH)|SCRIPT ERROR|Parse Error|Error calling" "$OUT/$log.log" | cut -c1-900 | head -40
}
slot() { while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done; }
for p in 0 1; do one "pair_$p" new --town=play --days=6 --probe=$p & done
wait
h() { grep -a "^HC HASH" "$OUT/$1.log" | sed 's/.*tick=/tick=/'; }
bad=0
if [ -n "$(h pair_0)" ] && [ "$(h pair_0)" = "$(h pair_1)" ]; then echo "PROBE HASH SAME"; else echo "PROBE HASH DIFFERENT"; bad=1; fi
if [[ " $WHAT " == *" play "* ]]; then
	for side in new old; do
		slot; one "play_$side" $side --town=play --days=60 &
		slot; one "play_jobs_$side" $side --town=play --jobs=1 --days=60 &
		for sd in $SEEDS; do slot; one "sites${sd}_$side" $side --town=play --seed="$sd" --sites=1 --days=60 & done
	done
fi
if [[ " $WHAT " == *" towns "* ]]; then
	for sd in $SEEDS; do for side in new old; do slot; one "town${sd}_$side" $side --town=bricks --seed="$sd" --days=60 & done; done
fi
wait
n=0
echo "=== SUMS"
for f in "$OUT"/play*.log "$OUT"/sites*.log "$OUT"/town*.log; do
	[ -e "$f" ] || continue
	n=$((n + 1))
	grep -aq "^HC SUM" "$f" || { echo "NO SUM $f"; bad=$((bad + 1)); }
	e=$(grep -aEc "SCRIPT ERROR|Parse Error|Error calling" "$f"); [ "$e" = 0 ] || { echo "ERRORS $e $f"; bad=$((bad + 1)); }
	grep -aE "^HC (SUM|SITES)" "$f" | cut -c1-900
done
echo "HOME GATE $([ $bad = 0 ] && echo OK || echo BAD) towns=$n bad=$bad"
[ $bad = 0 ]
