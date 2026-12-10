#!/usr/bin/env bash
# v0.2.1 integration art check, one cloud run (Linux + xvfb): the in-game army view shots (every scene incl. vehicles and
# modern, 1x and zoomed, at 1280x720 and 1920x1080) then the workshop tests + shots (building/<kind> + flags).
# cloudtest --committed --display --timeout 50 --artifacts "shots/**" --setup "$SGL" -- "bash tools/cloud_v021_art_shots.sh"
set -u
bash tools/cloud_army_view.sh
bash tools/cloud_workshops_v021.sh
