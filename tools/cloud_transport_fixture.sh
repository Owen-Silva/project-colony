#!/usr/bin/env bash
# Lane v023-k: record the transport lockstep fixture on a cloud runner (Linux) and replay it once on the same runner.
#   GUIDE=1 also regenerates the helper guide (tools/gen_helper_guide.gd) and runs its test first.
#   STARTS="town cit_town" records one candidate per start in parallel (tools/transport_xplat_fixture.gd);
#   SEEDS / TICKS / FULL pass through. Outputs in xplat_out/: transport_<start>.json + logs.
# Summary lines: "GEN chosen ...", "XPLAT recorder_match checked=N diff=D" per start, "script errors: N".
# Copy the chosen xplat_out/transport_<start>.json to tools/fixtures/lockstep_xplat_transport.json to commit it;
# tools/cloud_lockstep_xplat.sh FIXTURE=res://tools/fixtures/lockstep_xplat_transport.json replays it (Linux, Windows).
set -u
STARTS=${STARTS:-town cit_town}
SEEDS=${SEEDS:-11,3,14,5,7,21,2,9,13,17,4,8,1,6,10,12,15,16,18,19,20,22,23,24,25,26,27,28,29,30}
TICKS=${TICKS:-72000}
FULL=${FULL:-3}
GUIDE=${GUIDE:-0}
OUT=xplat_out
mkdir -p "$OUT"
GD=../godot_dl
mkdir -p "$GD"
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip \
		|| { echo "godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then unzip -q -o "$GD/g.zip" -d "$GD"; else python3 -m zipfile -e "$GD/g.zip" "$GD"; fi
	chmod +x "$G"
fi
git log --oneline -1 2>/dev/null
GD_MAX_MIN=${GD_MAX_MIN:-60}
gd_run() {   # as tools/cloud_lockstep_xplat.sh: kill Godot at the first parse error or after GD_MAX_MIN minutes
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
ABS=$(pwd)
LOGS=""
if [ "$GUIDE" = "1" ]; then
	gd_run "$OUT/guide_gen.log" --headless --path . -s tools/gen_helper_guide.gd
	grep -h "GUIDE" "$OUT/guide_gen.log" | tail -3
	export COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_helper_guide
	gd_run "$OUT/guide_test.log" --headless --path . -s tests/run_tests.gd
	unset COLONY_TEST_ONLY
	grep -h "passed, \|FAIL\|script errors" "$OUT/guide_test.log" | tail -8
	git status --short server/helper | head
	cp server/helper/guide/GUIDE.md server/helper/src/guide.js "$OUT/"
	LOGS="$LOGS $OUT/guide_gen.log $OUT/guide_test.log"
fi
for st in $STARTS; do
	gd_run "$OUT/record_$st.log" --headless --path . -s tools/transport_xplat_fixture.gd -- --start="$st" \
		--seeds="$SEEDS" --ticks="$TICKS" --full="$FULL" --out="$ABS/$OUT/transport_$st.json" &
done
wait
for st in $STARTS; do
	echo "== record $st"
	grep -h "^GEN" "$OUT/record_$st.log" | grep -v "^GEN tick=" | head -40
	LOGS="$LOGS $OUT/record_$st.log"
	if [ -f "$OUT/transport_$st.json" ]; then
		gd_run "$OUT/replay_$st.log" --headless --path . -s tools/lockstep_replay.gd -- \
			--fixture="$ABS/$OUT/transport_$st.json" --every=1800 --parts=0
		grep -h "^XPLAT end\|^XPLAT recorder_match\|XPLAT rec tick=[0-9]* DIFF" "$OUT/replay_$st.log" | head -5
		LOGS="$LOGS $OUT/replay_$st.log"
	fi
done
ERRS=$(cat $LOGS | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
cat $LOGS | grep -A3 "SCRIPT ERROR" | head -30
exit 0
