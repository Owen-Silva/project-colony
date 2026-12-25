#!/usr/bin/env bash
# Lane play-1224: the same first hour (same seed, same script) on this tree and on an older tag, one after the other on
# one machine, so the frame times may be compared. OLD=v0.3.1 SEED=.. RES=.. MINUTES=..
set -u
OLD=${OLD:-v0.3.1}
export SEED=${SEED:-5150} RES=${RES:-1366x768} MINUTES=${MINUTES:-62} REAL=${REAL:-60} EXTRA=${EXTRA:---snap=1}
nproc; grep -m1 "model name" /proc/cpuinfo
echo "##### NEW"
bash tools/qa/cloud_play.sh
mkdir -p qa_out/new && mv qa_out/play_s* qa_out/new/
echo "##### OLD $OLD"
git clone -q --depth 1 --branch "$OLD" https://github.com/Owen-Silva/project-colony.git ../old_tree || exit 1
for f in play_driver play_v1222 play_v02x qa_lib title_more frame_watch; do cp tools/qa/$f.gd ../old_tree/tools/qa/; done
cp tools/qa/cloud_play.sh ../old_tree/tools/qa/
cp Godot_v4.7.2-stable_linux.x86_64 ../old_tree/
(cd ../old_tree && grep -m1 config/version project.godot; EXTRA="--snap=5" bash tools/qa/cloud_play.sh)
mkdir -p qa_out/old && cp -r ../old_tree/qa_out/play_s* qa_out/old/
echo "##### SIDE BY SIDE"
for t in new old; do echo "$t"; grep -h "^FRAMES" qa_out/$t/*/godot.log | cut -c1-260; done
