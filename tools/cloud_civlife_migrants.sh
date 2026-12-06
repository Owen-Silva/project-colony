#!/usr/bin/env bash
# Lane civlife: migrant groups reaching the player per game year (tools/civlife_migrants.gd), cloud (cloudtest, Linux).
# SEEDS (default 1,2,3), YEARS (default 3), STATES (thriving,struggling,starving), POLICIES (open,limited,closed). One seed per job:
# cloudtest --timeout 40 --setup "<godot download, as cloud_suite.sh>" -- "SEEDS=1 bash tools/cloud_civlife_migrants.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
COLONY_MIG_SEEDS=${SEEDS:-1,2,3} COLONY_MIG_YEARS=${YEARS:-3} COLONY_MIG_STATES=${STATES:-thriving,struggling,starving} \
	COLONY_MIG_POLICIES=${POLICIES:-open,limited,closed} $G --headless --path . -s tools/civlife_migrants.gd 2>&1 \
	| grep --line-buffered -E "^MIG|SCRIPT ERROR|ERROR" | head -400
