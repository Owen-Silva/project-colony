#!/usr/bin/env bash
# Lane v020-qa: the v0.2.0 release QA playthrough (tools/qa/v020_play.gd) on cloud (Linux + llvmpipe, opengl3, 1920x1080).
# Runs both parts in turn: city (charter by input, Businesses, Exchange before/after, army, raid, marketing frames)
# then world (title version label, goal cards, biomes, fog zooms, map, swimming + breath, coast frame).
# Shots, bugs.json and godot.log land in qa_out/v020/<part>/.
# Params (env): PARTS ("city world"), SEED_CITY (4242), SEED_WORLD (777), REAL_CITY (40), REAL_WORLD (12) real-minute caps.
# Re-run unchanged (from the repo root, after pushing the branch; the repo is public so --committed runs are free):
#   CLOUDTEST_POLL_MS=60000 cloudtest --committed --display --timeout 70 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "bash tools/qa/cloud_v020_play.sh"
# Judge by the "V020 END" lines (pass / fail / bugs per part), the FAIL and BUG lines, and the SCRIPT ERROR count.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
PARTS=${PARTS:-city world}
SEED_CITY=${SEED_CITY:-4242}
SEED_WORLD=${SEED_WORLD:-777}
REAL_CITY=${REAL_CITY:-40}
REAL_WORLD=${REAL_WORLD:-12}
mkdir -p qa_out/v020
echo "== import"
bash tools/godot_import.sh "$G" . qa_out/v020/import.log || exit 1
for P in $PARTS; do
	if [ "$P" = city ]; then SEED=$SEED_CITY; REAL=$REAL_CITY; else SEED=$SEED_WORLD; REAL=$REAL_WORLD; fi
	OUT="qa_out/v020/$P"
	mkdir -p "$OUT"
	echo "== part $P seed=$SEED real=$REAL"
	timeout $(( (REAL + 4) * 60 )) $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/qa/v020_play.gd -- \
		--part="$P" --seed="$SEED" --real="$REAL" --out=qa_out/v020 >"$OUT/godot.log" 2>&1
	echo "exit $? (part $P)"
	grep -E "^(V020|BUG|ASSIST|SHOT)" "$OUT/godot.log" | cut -c1-400
	echo "SCRIPT ERROR lines: $(grep -c 'SCRIPT ERROR' "$OUT/godot.log")"
	grep -A3 "SCRIPT ERROR" "$OUT/godot.log" | head -40
	grep -q "^V020 END" "$OUT/godot.log" || { echo "V020 END part=$P MISSING (crash or timeout)"; tail -30 "$OUT/godot.log"; }
done
SUITE=${SUITE:-test_goals test_letters_ui test_wall_target}
for f in $SUITE; do
	echo "== suite $f"
	COLONY_TEST_ONLY=$f timeout 600 $G --headless --path . -s tests/run_tests.gd >"qa_out/v020/suite_$f.log" 2>&1
	grep -E "^FAIL|passed,|script errors|SCRIPT ERROR" "qa_out/v020/suite_$f.log" | head -20
done
echo "== summary"
grep -h "^V020 END" qa_out/v020/*/godot.log
for f in $SUITE; do echo "SUITE $f: $(grep -E 'passed,' qa_out/v020/suite_$f.log | tail -1)"; done
ls -la qa_out/v020/*/ | head -120
