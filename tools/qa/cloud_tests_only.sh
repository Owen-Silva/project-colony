#!/usr/bin/env bash
# Only the named test files, on a cloud runner: "bash tools/qa/cloud_tests_only.sh test_a test_b" (parts of file names).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p bench_out
bash tools/godot_import.sh "$G" . bench_out/import.log || exit 1
BAD=0
for T in "$@"; do
  L=bench_out/$T.log
  COLONY_TEST_ONLY=$T timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "$L"
  E=$(grep -c "SCRIPT ERROR\|Parse Error\|Error calling method" "$L")
  echo "== $T: $(grep -E "[0-9]+ passed, [0-9]+ failed" "$L" | tail -1) (script errors: $E)"
  grep -E "^ *(FAIL|\[[a-zA-Z])" "$L" | head -40 | cut -c1-600
  # every different script error once, with the line it stopped at and how often it came
  grep -A1 "SCRIPT ERROR\|Parse Error\|Error calling method" "$L" | grep -v "^--" | paste - - | sort | uniq -c | sort -rn | head -40 | cut -c1-400
  grep -qE "[0-9]+ passed, 0 failed" "$L" && [ "$E" = "0" ] || BAD=1
done
exit $BAD
