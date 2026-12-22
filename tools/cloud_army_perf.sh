#!/usr/bin/env bash
# Army perf lane on cloud (cloudtest, Linux): the bit-exact hash guard (tools/army_hash.gd), the per-method profile
# (tools/army_prof.gd) and the perf ladder (tools/army_arena.gd). PERF_STEPS picks the parts (default "hash perf");
# PROF_ARGS / ARENA_ARGS override their arguments. Prints HASH / PROF / PERF lines; logs in arena_out/.
# cloudtest --timeout 30 --artifacts "arena_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "PERF_STEPS='hash prof perf' bash tools/cloud_army_perf.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p arena_out
bash tools/godot_import.sh "$G" . arena_out/import.log || exit 1
STEPS=${PERF_STEPS:-hash perf}
for s in $STEPS; do
	case $s in
	hash)
		timeout 600 $G --headless --path . -s tools/army_hash.gd >arena_out/hash.log 2>&1
		echo "hash exit: $?"
		grep -E "^HASH" arena_out/hash.log ;;
	prof)
		timeout 900 $G --headless --path . -s tools/army_prof.gd -- ${PROF_ARGS:---perf=400,2000 --giant=1000,2000} >arena_out/prof.log 2>&1
		echo "prof exit: $?"
		grep -E "^PROF" arena_out/prof.log ;;
	perf)
		for rep in 1 2; do
			timeout 900 $G --headless --path . -s tools/army_arena.gd -- ${ARENA_ARGS:---perf=50,200,400,1000,2000 --giant=1000,2000} >arena_out/perf$rep.log 2>&1
			echo "perf run $rep exit: $?"
			grep -E "^PERF" arena_out/perf$rep.log
		done ;;
	esac
done
grep -h -m 10 "SCRIPT ERROR" arena_out/*.log
echo "script errors: $(cat arena_out/*.log | grep -c 'SCRIPT ERROR')"
