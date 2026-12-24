#!/usr/bin/env bash
# v0.3.1 away 4a: the named test files, then the pictures of tools/fresh_shots.gd into shots/ (cloudtest --display).
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/cloud_unit_files.sh "$@"
bad=$?
mkdir -p shots
for p in 0 1; do
	timeout --signal=KILL 300 "$G" --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/fresh_shots.gd --no-title -- --out=shots --pid=$p 2>&1 | grep -E "FRESH|AWAY SHOTS error|SCRIPT ERROR|Parse Error"
done
exit $bad
