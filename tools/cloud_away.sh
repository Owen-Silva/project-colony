#!/usr/bin/env bash
# v0.3.1 away 5: the named test files, then pictures of the "While you were away" card into shots/ (cloudtest --display).
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/cloud_unit_files.sh "$@"
bad=$?
mkdir -p shots
for r in 1280x720 1920x1080 2560x1440 960x1080 393x852 320x568; do
	timeout --signal=KILL 300 "$G" --path . --resolution $r --rendering-driver opengl3 -s tools/away_shots.gd --no-title --seed=424242 -- --out=shots --tag=$r 2>&1 | grep -E "AWAY|SCRIPT ERROR|Parse Error"
done
exit $bad
