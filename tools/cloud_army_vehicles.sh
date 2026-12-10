#!/usr/bin/env bash
# Cloud proof shots for the army vehicles recipe (lane v021-art-L14). Run from the repo root on a runner with
# Godot 4.7.2 unzipped in $PWD and an X display (cloudtest --display).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots/vehicles
$G --headless --path . --import >/dev/null 2>&1
$G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/army_vehicles_shots.gd -- --out=shots/vehicles > shots/vehicles_log.txt 2>&1
grep -E "ARMY VEHICLES|SCRIPT ERROR|^ERROR|Parse Error|^ +at: |WARNING: .*army_vehicles" shots/vehicles_log.txt | head -80
