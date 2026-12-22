#!/usr/bin/env bash
# Army perf A/B on ONE cloud runner (same machine for every build, so the numbers compare): for each commit in
# AB_SHAS (space-separated; needs cloudtest --fetch-depth 0) it checks out that commit's sim/ and runs the hash guard
# (tools/army_hash.gd of the CURRENT tree) and the perf ladder (tools/army_arena.gd) AB_REPS times, then restores.
# Runner speed: tools/army_cal.gd (a fixed workload) runs before and after every commit ("AB CAL ..." lines), so runs
# on different runners compare: scaled ms = ms x (reference CAL best / this runner's CAL best).
# cloudtest --timeout 40 --fetch-depth 0 --artifacts "arena_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "AB_SHAS='a9ea2aa HEAD' bash tools/cloud_army_ab.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p arena_out
bash tools/godot_import.sh "$G" . arena_out/import.log || exit 1
cp -r sim arena_out/sim_head
cal() { echo "AB CAL $1 $(timeout 300 $G --headless --path . -s tools/army_cal.gd 2>&1 | grep -E '^CAL' || echo 'CAL <missing>')"; }
cal start
for sha in ${AB_SHAS:-HEAD}; do
	rm -rf sim && cp -r arena_out/sim_head sim
	if [ "$sha" != "HEAD" ]; then
		git checkout -q "$sha" -- sim 2>arena_out/checkout.err || { echo "AB $sha checkout failed: $(head -2 arena_out/checkout.err)"; continue; }
	fi
	if [ "${AB_HASH:-1}" = "1" ]; then
		timeout 600 $G --headless --path . -s tools/army_hash.gd >arena_out/hash_$sha.log 2>&1
		echo "AB $sha $(grep -E '^HASH ALL' arena_out/hash_$sha.log || echo 'HASH ALL <missing>')"
		grep -E "^HASH" arena_out/hash_$sha.log | grep -v "^HASH ALL" | awk -v s="$sha" '{print "ABH " s " " $2 " " $3 " " $4}' >>arena_out/hash_all.txt
	fi
	for rep in $(seq 1 ${AB_REPS:-2}); do
		timeout 900 $G --headless --path . -s tools/army_arena.gd -- ${ARENA_ARGS:---perf=50,200,400,1000,2000 --giant=1000,2000} >arena_out/perf_${sha}_$rep.log 2>&1
		grep -E "^PERF" arena_out/perf_${sha}_$rep.log | sed -E "s/^PERF /AB $sha r$rep /; s/ budget.*//; s/fighting~[0-9]+ //"
	done
	grep -h -m 5 "SCRIPT ERROR" arena_out/hash_$sha.log arena_out/perf_${sha}_*.log 2>/dev/null
	cal "after-$sha"
done
rm -rf sim && cp -r arena_out/sim_head sim
echo "AB DONE"
