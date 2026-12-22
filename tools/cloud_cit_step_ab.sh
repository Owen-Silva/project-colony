#!/usr/bin/env bash
# Lane cit-perf: same-runner before/after of the real Sim's per-tick cost, citizens on (CIT=1) or off: base = a fresh
# clone of origin/main, lane = this tree, both timed by this tree's tools/cit_step_ab.gd (it only reads Sim.prof,
# which main has). Runs one at a time, ROUNDS rounds alternating base/lane (timings stay clean), seeds SEEDS, MINUTES
# game minutes. Judge by the "CSAB" lines: Sim.step and slot 5 (colony.step + citizens) mean / p99 / p999 / worst usec
# and the 5 worst slot-5 ticks per seed and side. MID=<sha> adds a third side "mid" (that commit of this repo, e.g. an
# earlier lane head) timed in the same rounds.
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_step_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS:-1-3}
MIN=${MINUTES:-30}
CIT=${CIT:-1}
ROUNDS=${ROUNDS:-2}
OUT=$PWD/cit_step_ab
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
git log --oneline -1
rm -rf ../main_src
git clone -q --depth 1 https://github.com/Owen-Silva/project-colony.git ../main_src
cp tools/cit_step_ab.gd ../main_src/tools/cit_step_ab.gd
(cd ../main_src && git log --oneline -1) && bash tools/godot_import.sh "$G" ../main_src || exit 1
SIDES="base lane"
if [ -n "${MID:-}" ]; then
	rm -rf ../mid_src
	git clone -q https://github.com/Owen-Silva/project-colony.git ../mid_src
	(cd ../mid_src && git checkout -q "$MID" && git log --oneline -1) && bash tools/godot_import.sh "$G" ../mid_src || exit 1
	cp tools/cit_step_ab.gd ../mid_src/tools/cit_step_ab.gd
	SIDES="base mid lane"
fi
RSIDES=$(echo "$SIDES" | tr ' ' '\n' | tac | tr '\n' ' ')
for r in $(seq 1 "$ROUNDS"); do
	order=$SIDES
	[ $((r % 2)) = 0 ] && order=$RSIDES   # even rounds run the sides in reverse: no side is always last on the runner
	for side in $order; do
		dir=.
		[ "$side" = "base" ] && dir=../main_src
		[ "$side" = "mid" ] && dir=../mid_src
		t0=$(date +%s)
		(cd "$dir" && timeout "${SIDE_MIN:-15}m" $G --headless --path . -s tools/cit_step_ab.gd -- --seeds="$SEEDS" --minutes="$MIN" \
			--cit="$CIT" --jobs="${JOBS:-0}" --tag="$side$r") >"$OUT/$side$r.log" 2>&1
		rc=$?
		grep -h -E "SCRIPT ERROR|^CSAB" "$OUT/$side$r.log" | cut -c1-400
		echo "CSAB-SIDE $side$r rc=$rc wall=$(( $(date +%s) - t0 ))s"
		[ "$rc" = 124 ] && { echo "CSAB-SIDE $side$r TIMED OUT after ${SIDE_MIN:-15} min; last log lines:"; tail -5 "$OUT/$side$r.log" | cut -c1-300; }
	done
done
echo "CSAB done"
