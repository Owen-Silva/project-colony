#!/usr/bin/env bash
# Lane v021-qol2: a night's sleep, before (SLEEP_BASE, default the lane's base ce58794e) vs after (this tree), in the
# real game on cloud (Linux + xvfb + llvmpipe, opengl3). Software GL makes drawing far dearer than on a real GPU: read
# tick_us (sim cost) and other_ms (everything else a frame) separately, not just night_s.
#   cloudtest --committed --display --setup "<SGL>" --artifacts "qa_out/**" -- "bash tools/qa/cloud_sleep_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${SLEEP_BASE:-ce58794e769968e52390f12020d618a44a00fc8b}
WORLDS=${SLEEP_WORLDS:-early mid}
CAP=${SLEEP_CAP:-240}
SEED=1044246578
OUT=$PWD/qa_out/sleep
mkdir -p "$OUT"
$G --headless --path . --import >/dev/null 2>&1
B=$PWD/../sleep_base
if ! git clone -q --filter=blob:none https://github.com/Owen-Silva/project-colony.git "$B" 2>/dev/null || ! (cd "$B" && git checkout -q "$BASE"); then
	echo "SLEEPBENCH base checkout FAILED ($BASE)"
fi
(cd "$B" && git log --oneline -1)
cp tools/qa/sleep_bench.gd "$B/tools/qa/"
(cd "$B" && $G --headless --path . --import >/dev/null 2>&1)
for W in $WORLDS; do
	EX=""
	[ "$W" = "early" ] && EX="--no-title --seed=$SEED"
	for SIDE in base new; do
		D=$PWD; SH=""
		[ "$SIDE" = "base" ] && D=$B
		[ "$SIDE" = "new" ] && SH="--shots=$OUT"
		(cd "$D" && timeout $(( ${CAP%.*} + 180 )) $G --path . --rendering-driver opengl3 --resolution 1280x720 \
			-s tools/qa/sleep_bench.gd $EX -- --world=$W --side=$SIDE --seed=$SEED --cap=$CAP $SH >"$OUT/godot_${W}_$SIDE.log" 2>&1)
		echo "godot $W $SIDE exit: $?"
		grep -E "^SLEEPBENCH|SCRIPT ERROR" "$OUT/godot_${W}_$SIDE.log" | cut -c1-400 | head -20
	done
done
echo "SLEEPBENCH RESULT: $(grep -h 'night_s=' $OUT/godot_*.log | wc -l) runs finished"
