#!/usr/bin/env bash
# Runs the named test files one after the other on cloud, one summary line each and a total:
#   cloudtest --committed --timeout 60 --artifacts "unit_out/**" --setup "<Godot 4.7.2, as gates.sh>" -- bash tools/cloud_unit_files.sh test_a test_b ...
# A name is a substring of the file name, as COLONY_TEST_ONLY takes it. The verdict is the UNIT TOTAL line.
# G: another Godot binary (tools/cloud_net_left.sh sets it on Windows). UNIT_ARGS: more engine arguments (--verbose).
G=${G:-./Godot_v4.7.2-stable_linux.x86_64}
mkdir -p unit_out
bash tools/godot_import.sh "$G" . unit_out/import.log || { echo "UNIT TOTAL: the import failed"; exit 1; }
p=0; bad=0
for f in "$@"; do
	l=unit_out/$f.log
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$f timeout --signal=KILL 1800 "$G" --headless ${UNIT_ARGS:-} --path . -s tests/run_tests.gd > "$l" 2>&1
	s=$(grep -E '^[0-9]+ passed' "$l" | tail -1)
	e=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling method' "$l")
	echo "== $f: ${s:-NO SUMMARY}, script, parse and call errors $e"
	grep -E '^ *FAIL|SCRIPT ERROR|Parse Error|Error calling method' "$l" | cut -c1-300 | head -20
	n=${s%% passed*}; p=$((p + ${n:-0}))
	case "$s" in *", 0 failed"*) [ "$e" = 0 ] || bad=$((bad + 1)) ;; *) bad=$((bad + 1)) ;; esac
done
echo "UNIT TOTAL: $# files, $p passed, $bad files bad, import parse errors $(grep -c 'Parse Error' unit_out/import.log)"
[ "$bad" = 0 ]
