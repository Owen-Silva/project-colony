#!/usr/bin/env bash
# Lane civlife: player_trade hash proof (tools/civlife_trade_hash.gd) on cloud; run on the old and the new tree, compare.
# cloudtest --timeout 10 --setup "<godot download, as cloud_suite.sh>" -- "bash tools/cloud_civlife_hash.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
COLONY_HASH_SEEDS=${SEEDS:-77,4242,9001} COLONY_HASH_TICKS=${TICKS:-40000} $G --headless --path . -s tools/civlife_trade_hash.gd 2>&1 \
	| grep --line-buffered -E "^HASH|SCRIPT ERROR|ERROR" | head -100
