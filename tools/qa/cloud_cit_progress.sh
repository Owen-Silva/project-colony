#!/usr/bin/env bash
# Lane cit-progress: the citizens-ON stage 3 brain (tests/test_cit_progress.gd, COLONY_CIT_PROGRESS=1) headless on
# cloud, seeds 1 Peaceful, 7 Chill, 11 Hard to MIN game minutes (180) plus the QA F3 sandbox staffing trace, each in
# its own Godot process in parallel. Judge by the CITPROG END lines, the FAIL lines and each part's "N passed, M failed".
# cloudtest --committed --timeout 60 --artifacts "citprog_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/qa/cloud_cit_progress.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
MIN=${MIN:-180}
mkdir -p citprog_out
bash tools/godot_import.sh "$G" . citprog_out/import.log || exit 1
for part in ${PARTS:-1 7 11 sbx}; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_cit_progress COLONY_CIT_PROGRESS=1 COLONY_CIT_PROGRESS_MIN=$MIN \
		COLONY_CIT_PROGRESS_SEED=$part $G --headless --path . -s tests/run_tests.gd >"citprog_out/part_$part.log" 2>&1 &
done
wait
for part in ${PARTS:-1 7 11 sbx}; do
	L="citprog_out/part_$part.log"
	echo "== part $part"
	grep -E "^CITPROG|^CITSBX|^(FAIL|PASS)|\[FAIL\]|SCRIPT ERROR|^[0-9]+ passed, [0-9]+ failed" "$L" | cut -c1-900 | head -40
	echo "script errors: $(grep -c "SCRIPT ERROR" "$L")"
	grep -A3 "SCRIPT ERROR" "$L" | head -12
done
