#!/usr/bin/env bash
# Lane join4-fin, cloud: tools/qa/dock_rows_qa.gd at 1280x720 and 1920x1080. "DOCKROWS GATE OK" = both clean; look at the pictures.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_dock_rows.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
timeout 400 "$G" --headless --path . --import >/dev/null 2>&1
bad=""
for R in 1280x720 1920x1080; do
	timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution $R \
		-s tools/qa/dock_rows_qa.gd -- --out="$PWD/shots" --size=$R > dr_$R.log 2>&1
	grep -E -A2 "^DOCKROWS|SCRIPT ERROR|Parse Error" dr_$R.log | cut -c1-300 | head -80
	grep -qE "^DOCKROWS SUMMARY .* fail=0 errors=0" dr_$R.log || bad="$bad $R"
done
[ -z "$bad" ] && echo "DOCKROWS GATE OK" || echo "DOCKROWS GATE BAD$bad"
