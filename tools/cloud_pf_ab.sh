#!/usr/bin/env bash
# Lane perf5-pf: tools/pf_ab.gd (lane vs main Pathfind, same calls, answers + counters + usec) and the simfix
# test files, on cloud. Needs tools/_perf5_base/sim/pathfind.gd (uncommitted copy of main's). Env: ASKS, SEEDS.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path . -s tools/pf_ab.gd -- --seeds="${SEEDS:-3,7,11,1,2}" --asks="${ASKS:-400}" 2>&1 \
	| grep -E "^PFAB|SCRIPT ERROR|Parse Error|ERROR:|at: " | head -80
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=simfix $G --headless --path . -s tests/run_tests.gd >simfix.log 2>&1
grep -E "^(FAIL|PASS)|SCRIPT ERROR|Parse Error|simfix4-spikes A\*|passed, " simfix.log | head -60
