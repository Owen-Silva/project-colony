#!/usr/bin/env bash
# Lane play-fix on cloud: tools/qa/play_fix_shots.gd at 1280x720 and 1920x1080 (real keys and clicks), then the goal
# cards' own shots (tools/qa/cloud_goal_shots.sh). Judge by "PF SUMMARY ... fail=0" twice, no SCRIPT ERROR, and the
# goal shots' own lines; then look at the pictures.
# cloudtest --committed --display --timeout 40 --setup "<SGL>" --artifacts "shots/*" -- "bash tools/qa/cloud_play_fix_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 300 $G --headless --path . --import >/dev/null 2>&1
for s in 1280x720 1920x1080; do
	timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" $G --path . --rendering-driver opengl3 --resolution $s \
		-s tools/qa/play_fix_shots.gd -- --size=$s --out=shots >shots/pf_$s.log 2>&1
	echo "exit $?"
	grep -E "^PF|SCRIPT ERROR|Parse Error|   at: " shots/pf_$s.log | cut -c1-260 | head -120
done
[ "${GOALS:-1}" = 1 ] && bash tools/qa/cloud_goal_shots.sh | tail -60
true
