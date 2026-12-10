#!/usr/bin/env bash
# Lane cit-warm3: tools/cit_warm_probe.gd on base (a fresh clone of origin/main, or BASE=<sha> of this repo) and lane
# (this tree), both run by this tree's probe (it only uses Sim's and HostColony's prof probes and debug counters, which
# main has). One process at a time (timings stay clean): base then lane per difficulty, seeds SEEDS (1-3), DIFFS (0,1,2),
# MINUTES (30). Prints every CWPSTEP/CWPSIM (spike steps and the first FIRST steps: what they are made of) and the
# totals (CWPSUM). Judge by "CWP hash equal n/N" (end hash per seed x difficulty, base vs lane), the CWPSUM lines per
# side (spikes) and "script errors: 0".
# cloudtest --committed --timeout 60 --artifacts "cit_warm_probe/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_warm_probe.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-3}
DIFFS=${DIFFS:-0,1,2}
MIN=${MINUTES:-30}
SPIKE=${SPIKE:-1500}
FIRST=${FIRST:-4}
OUT=$PWD/cit_warm_probe
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
rm -rf ../base_src
git clone -q https://github.com/Owen-Silva/project-colony.git ../base_src
(cd ../base_src && { [ -n "${BASE:-}" ] && git checkout -q "$BASE"; true; } && git log --oneline -1)
cp tools/cit_warm_probe.gd ../base_src/tools/cit_warm_probe.gd
(cd ../base_src && $G --headless --path . --import >/dev/null 2>&1)
for d in ${DIFFS//,/ }; do
	for side in base lane; do
		dir=.
		[ "$side" = "base" ] && dir=../base_src
		(cd "$dir" && $G --headless --path . -s tools/cit_warm_probe.gd -- --seeds="$SEEDS" --diffs="$d" --minutes="$MIN" \
			--spike="$SPIKE" --first="$FIRST" --tag="$side") >"$OUT/${side}_d$d.log" 2>&1
		grep -h -E "SCRIPT ERROR|^CWP" "$OUT/${side}_d$d.log" | cut -c1-400
	done
done
# Hash equality: the CWPSUM end hashes per seed x difficulty, base vs lane.
key() { grep -h "^CWPSUM" "$OUT"/$1_d*.log | sed -E 's/^CWPSUM [a-z]+ //; s/ spikes=.* end=/ end=/; s/ chunks=.*//' | sort; }
key base >"$OUT/base.keys"
key lane >"$OUT/lane.keys"
N=$(wc -l <"$OUT/base.keys")
EQ=$(comm -12 "$OUT/base.keys" "$OUT/lane.keys" | wc -l)
echo "CWP hash equal $EQ/$N (lane lines $(wc -l <"$OUT/lane.keys"))"
diff "$OUT/base.keys" "$OUT/lane.keys" | head -20
echo "script errors: $(grep -h -c "SCRIPT ERROR" "$OUT"/*.log | paste -sd+ | bc)"
echo "CWP done"
