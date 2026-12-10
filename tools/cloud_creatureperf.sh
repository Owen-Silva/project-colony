#!/usr/bin/env bash
# Lane creature-perf (grazer herd-spawn tick spikes), one cloud run (cloudtest, Linux, headless): the soak with a
# creature-step probe (tools/qa/creature_prof.gd --mode=sim --prof=1) on this branch and on BASE (a main commit), both
# sides at once per seed (A/B on the same runner, sharing its load). The base tree gets this branch's
# tools/qa/creature_prof.gd. Prints per side and seed the "CPROF" lines (worst / p99 / mean tick, end hash, creature-step
# ticks over 1 ms, herd spawn ticks and their worst), the "CSPAWN" rows (spawn ticks whose creature step > 0.5 ms) and
# "CSLOW" rows (ticks > 5 ms), then "CREATURE AB" (per seed: worst lane / base, hash equal) and a hash tally.
# Env: SEEDS (default 1,2,3,4,11), DAYS (10), BASE (main commit, default 6d22ed7 = this lane's branch point),
# SIDES (default "lane base"), PAR (1 = sides in parallel), SUITE (1 = also the full suite first),
# PROBE (default tools/qa/creature_prof.gd; lane mp-creatures4: tools/qa/creature_fnprof.gd with SIDES=lane prints the
# per-function "FNPROF" rows too). Also prints "CREATURE CR" (per seed: mean creature step + refresh, lane / base).
# cloudtest --committed --timeout 120 --artifacts "cprof_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_creatureperf.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1,2,3,4,11}
DAYS=${DAYS:-10}
BASE=${BASE:-6d22ed7}
SIDES=${SIDES:-lane base}
PAR=${PAR:-1}
PROBE=${PROBE:-tools/qa/creature_prof.gd}
OUT=$PWD/cprof_out
mkdir -p "$OUT"
nproc
if [ "${SUITE:-0}" = "1" ]; then
	bash tools/cloud_suite.sh | tail -8
fi
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
if [[ "$SIDES" == *base* ]]; then
	rm -rf ../main_src
	git clone -q https://github.com/Owen-Silva/project-colony.git ../main_src
	(cd ../main_src && git checkout -q "$BASE" && git log --oneline -1)
	cp tools/qa/creature_prof.gd ../main_src/tools/qa/creature_prof.gd
	(cd ../main_src && $G --headless --path . --import >/dev/null 2>&1)
fi
run_side() {
	local side=$1 sd=$2 dir=.
	[ "$side" = "base" ] && dir=../main_src
	mkdir -p "$OUT/$side"
	(cd "$dir" && $G --headless --path . -s "$PROBE" -- --mode=sim --seed="$sd" --days="$DAYS" --prof=1 \
		--real=80 --side="$side" --out="$OUT/$side") >"$OUT/$side/s${sd}.log" 2>&1
}
for sd in ${SEEDS//,/ }; do
	pids=""
	for side in $SIDES; do
		if [ "$PAR" = "1" ]; then
			run_side "$side" "$sd" &
			pids="$pids $!"
		else
			run_side "$side" "$sd"
		fi
	done
	[ -n "$pids" ] && wait $pids
	for side in $SIDES; do
		L=$OUT/$side/s${sd}.log
		echo "script errors side=$side seed=$sd: $(grep -c 'SCRIPT ERROR' "$L")"
		grep -E "SCRIPT ERROR|SOAK stop" "$L" | head -5
		grep -E "^CPROF" "$L"
		grep -E "^FNPROF" "$L"
		grep -E "^CSPAWN" "$L" | sort -t= -k5 -g -r | head -12
		grep -E "^COTHER" "$L" | head -6
		grep -E "^CSLOW" "$L" | head -20
	done
done
echo "=== summary"
eq=0; tot=0
for sd in ${SEEDS//,/ }; do
	a=$(grep -h "^CPROF side=lane seed=$sd " "$OUT/lane/s${sd}.log" 2>/dev/null)
	b=$(grep -h "^CPROF side=base seed=$sd " "$OUT/base/s${sd}.log" 2>/dev/null)
	ha=$(echo "$a" | sed -nE 's/.*hash=([0-9-]+).*/\1/p'); hb=$(echo "$b" | sed -nE 's/.*hash=([0-9-]+).*/\1/p')
	wa=$(echo "$a" | sed -nE 's/.*worst_ms=([0-9.]+).*/\1/p'); wb=$(echo "$b" | sed -nE 's/.*worst_ms=([0-9.]+).*/\1/p')
	pa=$(echo "$a" | sed -nE 's/.*p99_ms=([0-9.]+).*/\1/p'); pb=$(echo "$b" | sed -nE 's/.*p99_ms=([0-9.]+).*/\1/p')
	ma=$(echo "$a" | sed -nE 's/.*mean_ms=([0-9.]+).*/\1/p'); mb=$(echo "$b" | sed -nE 's/.*mean_ms=([0-9.]+).*/\1/p')
	oa=$(grep -h "^CPROF over1 side=lane seed=$sd " "$OUT/lane/s${sd}.log" 2>/dev/null | sed -nE 's/.*herd_worst_ms=([0-9.]+) herd_over1=([0-9]+).*/\1 (\2 over 1 ms)/p')
	ob=$(grep -h "^CPROF over1 side=base seed=$sd " "$OUT/base/s${sd}.log" 2>/dev/null | sed -nE 's/.*herd_worst_ms=([0-9.]+) herd_over1=([0-9]+).*/\1 (\2 over 1 ms)/p')
	same=no
	[ -n "$ha" ] && [ "$ha" = "$hb" ] && same=yes && eq=$((eq + 1))
	tot=$((tot + 1))
	echo "CREATURE AB seed=$sd worst lane/base ${wa:-?}/${wb:-?} ms p99 ${pa:-?}/${pb:-?} mean ${ma:-?}/${mb:-?} herd-step worst lane ${oa:-?} base ${ob:-?} hash ${ha:-?}/${hb:-?} equal=$same"
done
echo "CREATURE AB hashes equal $eq/$tot"
for sd in ${SEEDS//,/ }; do
	a=$(grep -h "^CPROF crmean side=lane seed=$sd " "$OUT/lane/s${sd}.log" 2>/dev/null)
	b=$(grep -h "^CPROF crmean side=base seed=$sd " "$OUT/base/s${sd}.log" 2>/dev/null)
	ca=$(echo "$a" | sed -nE 's/.*cr_mean_us=([0-9.]+).*/\1/p'); cb=$(echo "$b" | sed -nE 's/.*cr_mean_us=([0-9.]+).*/\1/p')
	ra=$(echo "$a" | sed -nE 's/.*refresh_mean_us=([0-9.]+).*/\1/p'); rb=$(echo "$b" | sed -nE 's/.*refresh_mean_us=([0-9.]+).*/\1/p')
	echo "CREATURE CR seed=$sd creature-step mean lane/base ${ca:-?}/${cb:-?} us refresh ${ra:-?}/${rb:-?} us"
done
echo "CREATURE job done"
