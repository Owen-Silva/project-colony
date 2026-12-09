#!/usr/bin/env bash
# Lane cit-perf: same-runner before/after of the real Sim's per-tick cost, citizens on (CIT=1) or off: base = a fresh
# clone of origin/main, lane = this tree, both timed by this tree's tools/cit_step_ab.gd (it only reads Sim.prof,
# which main has). Runs one at a time, ROUNDS rounds alternating base/lane (timings stay clean), seeds SEEDS, MINUTES
# game minutes. Judge by the "CSAB" lines: Sim.step and slot 5 (colony.step + citizens) mean / p99 / p999 / worst usec
# and the 5 worst slot-5 ticks per seed and side.
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_step_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-3}
MIN=${MINUTES:-30}
CIT=${CIT:-1}
ROUNDS=${ROUNDS:-2}
OUT=$PWD/cit_step_ab
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
cp tools/cit_step_ab.gd ../main_src/tools/cit_step_ab.gd
(cd ../main_src && git log --oneline -1 && $G --headless --path . --import >/dev/null 2>&1)
for r in $(seq 1 "$ROUNDS"); do
	for side in base lane; do
		dir=.
		[ "$side" = "base" ] && dir=../main_src
		(cd "$dir" && $G --headless --path . -s tools/cit_step_ab.gd -- --seeds="$SEEDS" --minutes="$MIN" --cit="$CIT" \
			--tag="$side$r") >"$OUT/$side$r.log" 2>&1
		grep -h -E "SCRIPT ERROR|^CSAB" "$OUT/$side$r.log" | cut -c1-400
	done
done
echo "CSAB done"
