#!/usr/bin/env bash
# Lane server-prep: tools/qa/backup_bench.gd on the cloud, a village and the biggest city, against OLD's
# game/server_backup.gd (a commit; needs --fetch-depth 0). grep ^BACKUPBENCH
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "<godot>" -- "OLD=<sha> bash tools/qa/cloud_backup_bench.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
A=""
[ -n "${OLD:-}" ] && git show "$OLD:game/server_backup.gd" > game/server_backup_old.gd && A="--old=res://game/server_backup_old.gd"
"$G" --headless --path . --import >/tmp/import.log 2>&1
for F in 12 430; do
	timeout 1000 "$G" --headless --path . -s tools/qa/backup_bench.gd -- --families=$F $A >/tmp/bb.log 2>&1
	echo "families=$F exit $?"
	grep -aE "^BACKUPBENCH|ERROR" /tmp/bb.log | head -20
done
