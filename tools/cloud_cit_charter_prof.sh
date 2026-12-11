#!/usr/bin/env bash
# Lane charter-perf: attribution of a signed citizens town's tick cost (tools/cit_charter_prof.gd), REPS runs.
# cloudtest --committed --timeout 30 --setup "<SH>" -- "bash tools/cloud_cit_charter_prof.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p suite_out
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
for r in $(seq 1 "${REPS:-2}"); do
	echo "== rep $r"
	$G --headless --path . -s tools/cit_charter_prof.gd >suite_out/prof$r.log 2>&1
	grep -E "SCRIPT ERROR|CITPROF" suite_out/prof$r.log | cut -c1-200
done
echo "script errors: $(cat suite_out/prof*.log | grep -c 'SCRIPT ERROR')"
