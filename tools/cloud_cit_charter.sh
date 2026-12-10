#!/usr/bin/env bash
# Lane charter-handover gate on cloud: tests/test_citizens_charter.gd with COLONY_CIT_CHARTER=1 (the 20-family town
# signed on day 8, three days on) plus the file's short tests. Judge by the "N passed, M failed" line and the
# CITCHARTER lines (value, jobs, firms, wages, refusals, visible workers, deaths and hungry samples).
# cloudtest --committed --timeout 40 --setup "<SH recipe>" [--artifacts "cit_out/**"] -- "[GUIDE=1] bash tools/cloud_cit_charter.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_out
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
if [ "${GUIDE:-0}" = "1" ]; then   # regenerate the helper guide (artifacts: cit_out/GUIDE.md, cit_out/guide.js)
	$G --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep -E "^GUIDE|SCRIPT ERROR"
	cp server/helper/guide/GUIDE.md server/helper/src/guide.js cit_out/
	git diff --stat -- server/helper
fi
COLONY_CIT_CHARTER=1 $G --headless --path . -s tools/run_test_file.gd -- tests/test_citizens_charter.gd >cit_out/charter.log 2>&1
grep -E "^(PASS|FAIL|SKIP)|CITCHARTER|SCRIPT ERROR|^  \[|^[0-9]+ passed" cit_out/charter.log | cut -c1-900
$G --headless --path . -s tools/run_test_file.gd -- tests/test_charter.gd >cit_out/test_charter.log 2>&1
echo "== tests/test_charter.gd"
grep -E "^FAIL|SCRIPT ERROR|^  \[|^[0-9]+ passed" cit_out/test_charter.log | cut -c1-600
grep -qE "^[0-9]+ passed, 0 failed" cit_out/charter.log && ! grep -q "SCRIPT ERROR" cit_out/charter.log &&
	grep -qE "^[0-9]+ passed, 0 failed" cit_out/test_charter.log
