#!/usr/bin/env bash
# Citizens phase 1 (lane cit1) gate on cloud: tests/test_citizens_integ.gd with COLONY_CIT_INTEG=1 (seeds 1-3, a Normal
# landing of 20 in 6 families, 30 game minutes, no input) plus the file's short tests. Judge by the "N passed, M failed"
# line and the CITINTEG lines (pop, fed, housed, deaths per seed).
# cloudtest --committed --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_integ.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_out
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
COLONY_CIT_INTEG=1 $G --headless --path . -s tools/run_test_file.gd -- tests/test_citizens_integ.gd >cit_out/integ.log 2>&1
grep -E "^(PASS|FAIL|SKIP)|CITINTEG|SCRIPT ERROR|^[0-9]+ passed" cit_out/integ.log | cut -c1-600
grep -qE "^[0-9]+ passed, 0 failed" cit_out/integ.log && ! grep -q "SCRIPT ERROR" cit_out/integ.log
