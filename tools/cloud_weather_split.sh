#!/usr/bin/env bash
# Lane sun-l3: tools/weather_split.gd in the cloud (what the weather costs: its own calls vs what it makes a town do),
# WXS_REPS runs (default 2) on one runner. Prints the WXSPLIT lines and "WXSPLIT OK|BAD".
# cloudtest --committed --setup "<SH>" -- "bash tools/cloud_weather_split.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
LOG=/tmp/wxsplit.log
: >$LOG
for r in $(seq 1 "${WXS_REPS:-2}"); do
	echo "WXSPLIT rep $r" | tee -a $LOG
	$G --headless --path . -s tools/weather_split.gd 2>&1 | grep -aE "^WXSPLIT|SCRIPT ERROR|Parse Error|^ *at:" | cut -c1-330 | tee -a $LOG
done
E=$(grep -acE "SCRIPT ERROR|Parse Error" $LOG)
D=$(grep -ac "^WXSPLIT DONE same=true" $LOG)
[ "$E" = 0 ] && [ "$D" = "${WXS_REPS:-2}" ] && echo "WXSPLIT OK reps=$D" || echo "WXSPLIT BAD errors=$E same=$D"
