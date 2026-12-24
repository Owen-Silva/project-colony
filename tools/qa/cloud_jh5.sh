#!/usr/bin/env bash
# lane join-hitch, cloud only: the picture repairs, then the same on the older game files (OLD), which must be red.
# Needs the whole history (cloudtest --fetch-depth 0).
set -u
OLD=${OLD:-e9bbc70c2}
G=./Godot_v4.7.2-stable_linux.x86_64
wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
echo "##### NEW tests"
TESTS="${TESTS:-reattach bio_flash biomes_view map mp_view}" bash tools/qa/cloud_jh_tests.sh
echo "##### NEW pictures"
SOLO=1 OUT=qa_out/new bash tools/qa/cloud_mp_blink.sh
git checkout -q "$OLD" -- game || exit 1
echo "##### OLD tests ($OLD game files)"
TESTS="reattach_map bio_flash" bash tools/qa/cloud_jh_tests.sh
echo "##### OLD pictures"
SOLO=1 OUT=qa_out/old bash tools/qa/cloud_mp_blink.sh
echo "##### jh5 DONE"
