#!/usr/bin/env bash
# Lane cit-perf: Colony._enclosed_calc (byte-grid flood) against its reference on real Sims (tools/enclosed_bench.gd:
# answers + read boxes, every tile round the crate, footprints 1-3, minutes 0/10/30, citizens on and off) and its
# mean cost per call both ways. Judge by "ENCB total same=N/N".
# cloudtest --committed --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_encl.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_encl
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
$G --headless --path . -s tools/enclosed_bench.gd -- --seeds="${SEEDS:-1-3}" --mins="${MINS:-0,10,30}" --r="${R:-12}" >cit_encl/bench.log 2>&1
grep -E "SCRIPT ERROR|^ENCB" cit_encl/bench.log | head -40 | cut -c1-300
echo "CITENCL done"
