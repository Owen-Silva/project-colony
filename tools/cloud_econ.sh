#!/usr/bin/env bash
# Economy core on cloud (cloudtest, Linux, headless): the full test suite, the econ CPU profile at 200 firms /
# 50k pop (stub modules), and 100-year harness runs. Judge by the runner's "N passed, M failed" line, the
# "PROFILE" lines and the harness "OK/FAIL N seeds" lines. CSVs land in econ_out/ (artifacts).
# cloudtest --timeout 30 --artifacts "econ_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_econ.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
echo "== suite"
$G --headless --path . -s tests/run_tests.gd 2>&1 | grep -E "^(PASS|FAIL|SKIP).*econ|^FAIL|passed,|SCRIPT ERROR" | tail -40
echo "== profile (stub modules, 200 firms, 50k pop, 4 years = 1152 hours)"
$G --headless --path . -s tools/econ_sim.gd -- --seeds=1 --years=4 --pop=50000 --firms=200 --profile --quiet 2>&1 | grep -E "PROFILE|seed=|OK|FAIL"
echo "== harness 100 years (hourly invariant checks on)"
for P in hands_off taylor hostile_3; do
	$G --headless --path . -s tools/econ_sim.gd -- --seeds=1..3 --years=100 --pop=2000 --firms=50 --policy=$P --quiet --out=econ_out 2>&1 | grep -E "seed=|OK|FAIL"
done
