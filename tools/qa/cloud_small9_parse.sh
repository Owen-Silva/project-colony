#!/usr/bin/env bash
# Lane small-9, cloud only: import, then the parse check of the scripts this lane touched ("S9 QUICK PARSE ok|BAD").
# (All 1,300 take about 20 minutes: tools/qa/cloud_left_parse.sh all, in cloud_small9.sh.)
G=${G:-$PWD/Godot_v4.7.2-stable_linux.x86_64}
bash tools/godot_import.sh "$G" . import.log || exit 1
bad=0
for f in game/{build_mode,landing_cover,lock_wait,main,me_view,world_lock,prewarm}.gd ui/{army_banner,bldg_crew,colony_hud,hud,inventory,map_overlays,title_menu}.gd \
		tests/test_{army_arrives,coal_way,phone_hud,s3b_hud,small9}.gd tools/qa/{mp_play2,panels1225,small9_shots}.gd; do
	o=$(timeout 120 "$G" --headless --path . --check-only -s "$f" 2>&1)
	grep -qE "SCRIPT ERROR|Parse Error" <<<"$o" && { bad=1; echo "PARSE BAD $f"; grep -A2 -E "SCRIPT ERROR|Parse Error" <<<"$o" | cut -c1-300 | head -20; }
done
[ $bad = 0 ] && echo "S9 QUICK PARSE ok" || { echo "S9 QUICK PARSE BAD"; exit 1; }
