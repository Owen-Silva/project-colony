#!/usr/bin/env bash
# lane join-hitch, cloud only: a program that saves without end is killed (-9) at a random moment, ROUNDS times; each time
# the world it leaves must load and be no older than the last save it said had landed.
# usage: kill_save.sh <godot> <world.json> [rounds]
set -u
G=$1 W=$2 N=${3:-20}
bad=0 tmp=0 min=0
D=user://jk/
for i in $(seq 1 "$N"); do
	$G --headless --path . -s res://tools/qa/join_hitch.gd -- mode=killee save="$W" dir=$D > jk.log 2>&1 &
	p=$!
	for k in $(seq 1 300); do grep -q "JK landed" jk.log && break; sleep 0.1; done
	sleep "$((RANDOM % 2)).$(printf %03d $((RANDOM % 1000)))"
	kill -9 $p; wait $p 2>/dev/null
	grep -aE "SCRIPT ERROR|JK .*error" jk.log && bad=$((bad + 1))
	l=$(grep -a "JK landed" jk.log | tail -1 | awk '{print $3}')
	[ -n "$l" ] && min=$l || { echo "round $i: nothing landed"; bad=$((bad + 1)); }
	ls ~/.local/share/godot/app_userdata/*/jk/*/world.tmp.json >/dev/null 2>&1 && tmp=$((tmp + 1))
	$G --headless --path . -s res://tools/qa/join_hitch.gd -- mode=killcheck save="$W" dir=$D min=$min 2>&1 | grep -aE "^JK|SCRIPT ERROR" | tee jk2.log
	grep -q "JK check ok" jk2.log || bad=$((bad + 1))
done
echo "kill_save: $N kills, $tmp in the middle of a write, $bad bad"
