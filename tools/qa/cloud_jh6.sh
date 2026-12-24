#!/usr/bin/env bash
# lane join-hitch, cloud only: the silence rule after a join, then test_mp_drop on the older session.gd (must be red).
# Needs the whole history (cloudtest --fetch-depth 0).
set -u
OLD=${OLD:-dc4479a6a}
G=./Godot_v4.7.2-stable_linux.x86_64
wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
echo "##### NEW tests"
TESTS="mp_drop mp_quiet test_net_ server_mode join_spread mp_link mp_claim" bash tools/qa/cloud_jh_tests.sh
git checkout -q "$OLD" -- net/session.gd || exit 1
echo "##### OLD tests ($OLD session.gd)"
TESTS="mp_drop" bash tools/qa/cloud_jh_tests.sh
echo "##### jh6 DONE"
