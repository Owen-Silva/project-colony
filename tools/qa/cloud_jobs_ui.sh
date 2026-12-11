#!/usr/bin/env bash
# Lane v021-J4 (jobs and housing UI) on cloud, one run: tools/qa/jobs_ui_shots.gd under xvfb at 1280x720 and
# 1920x1080 with wage jobs on, then 1280x720 and 1920x1080 with wage jobs off (HUD + building panels as before).
# Judge by the JOBSUI SHOT count, "JOBSUI SHOTS errors: 0" per run, no SCRIPT ERROR.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "qa_out/**" -- "bash tools/qa/cloud_jobs_ui.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p qa_out
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
for run in "1280x720 on" "1920x1080 on" "1280x720 off" "1920x1080 off"; do
	set -- $run
	echo "=== jobs ui shots $1 jobs $2"
	timeout 420 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution $1 -s tools/qa/jobs_ui_shots.gd --no-title --seed=424242 -- --out=qa_out --tag=$1 --jobs=$2 > qa_out/godot_$1_$2.log 2>&1
	echo "exit $?"
	grep -aE "JOBSUI|SCRIPT ERROR|Parse Error|ERROR|at: " qa_out/godot_$1_$2.log | grep -v "JOBSUI SHOT " | head -60
	echo "JOBSUI SHOT lines: $(grep -c 'JOBSUI SHOT ' qa_out/godot_$1_$2.log)"
done
