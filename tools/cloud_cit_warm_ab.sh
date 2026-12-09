#!/usr/bin/env bash
# Lane cit-warm3 (tools from lanes cit-warm, cit-warm2): citizens-on hash equality and citizens-step spikes, base (a fresh clone of origin/main, or BASE=<sha>
# of this repo) vs lane (this tree), both run by this tree's tools/cit_warm_ab.gd (it only uses Sim and HostColony's
# prof probe, which main has). One process at a time (timings stay clean): base then lane per difficulty, seeds SEEDS
# (1-3), DIFFS (0,1,2), MINUTES (30). Judge by "CWAB hash equal n/N" (quarter + end hashes, every seed x difficulty)
# and the CWSPIKE lines (every citizens step over SPIKE usec, default 1500) per side.
# cloudtest --committed --timeout 60 --artifacts "cit_warm_ab/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_warm_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-3}
DIFFS=${DIFFS:-0,1,2}
MIN=${MINUTES:-30}
SPIKE=${SPIKE:-1500}
OUT=$PWD/cit_warm_ab
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
rm -rf ../base_src
git clone -q https://github.com/Owen-Silva/project-colony.git ../base_src
(cd ../base_src && { [ -n "${BASE:-}" ] && git checkout -q "$BASE"; true; } && git log --oneline -1)
cp tools/cit_warm_ab.gd ../base_src/tools/cit_warm_ab.gd
(cd ../base_src && $G --headless --path . --import >/dev/null 2>&1)
for d in ${DIFFS//,/ }; do
	for side in base lane; do
		dir=.
		[ "$side" = "base" ] && dir=../base_src
		(cd "$dir" && $G --headless --path . -s tools/cit_warm_ab.gd -- --seeds="$SEEDS" --diffs="$d" --minutes="$MIN" \
			--spike="$SPIKE" --tag="$side") >"$OUT/${side}_d$d.log" 2>&1
		grep -h -E "SCRIPT ERROR|^CWAB|^CWSPIKE" "$OUT/${side}_d$d.log" | cut -c1-300
	done
done
# Hash equality: the CWAB lines without tag / pop / cit_worst, base vs lane.
key() { grep -h "^CWAB" "$OUT"/$1_d*.log | sed -E 's/tag=[a-z]+ //; s/ pop=.*//' | sort; }
key base >"$OUT/base.keys"
key lane >"$OUT/lane.keys"
N=$(wc -l <"$OUT/base.keys")
EQ=$(comm -12 "$OUT/base.keys" "$OUT/lane.keys" | wc -l)
echo "CWAB hash equal $EQ/$N (lane lines $(wc -l <"$OUT/lane.keys"))"
diff "$OUT/base.keys" "$OUT/lane.keys" | head -20
echo "script errors: $(grep -h -c "SCRIPT ERROR" "$OUT"/*.log | paste -sd+ | bc)"
echo "CWAB done"
