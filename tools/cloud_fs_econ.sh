#!/usr/bin/env bash
# Lane fs-econ: the post-charter economy diagnostic (tests/test_fs_econ.gd, COLONY_FS_ECON=1) for seeds $SEEDS
# (default "31 23"), $DAYS days after a half-day charter. Judge by the FSECON lines and "N passed, M failed".
# LEVELS=<n>: the town that can grow tall, with n coal plants (test_fs_econ.gd _levels_town).
# cloudtest --committed --timeout 60 --setup "<SH recipe>" --artifacts "fs_out/**" -- "bash tools/cloud_fs_econ.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p fs_out
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
for S in ${SEEDS:-31 23}; do
	echo "== seed $S"
	COLONY_FS_LEVELS=${LEVELS:-} COLONY_FS_ECON=1 COLONY_FS_SEED=$S COLONY_FS_DAYS=${DAYS:-8} $G --headless --path . -s tools/run_test_file.gd -- tests/test_fs_econ.gd >fs_out/s$S.log 2>&1 &
done
wait
for S in ${SEEDS:-31 23}; do
	echo "== seed $S"
	grep -E "^(PASS|FAIL)|FSECON|^  (labour|goods|firms|flows|entry|phys|infl|hands|jobs)|SCRIPT ERROR|^[0-9]+ passed" fs_out/s$S.log | cut -c1-1500
done
