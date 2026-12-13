#!/usr/bin/env bash
# Lane v021-mp-menu click-through QA on cloud: the simpler Multiplayer page, leaving and coming back to my own server
# (a REAL second Godot process), the pause menu per role, the quit questions, the reason banners.
# Judge by "MPMENU SUMMARY pass=N fail=M" and "MPMENU GATE OK".
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "$SGL" -- "bash tools/qa/cloud_mpmenu.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
sudo apt-get install -y -qq openbox x11-utils >/dev/null 2>&1 || echo "openbox install failed"
timeout 300 $G --headless --path . --import >/dev/null 2>&1
Xvfb :77 -screen 0 2560x1600x24 >/dev/null 2>&1 &
XP=$!
sleep 2
export DISPLAY=:77
(openbox >/dev/null 2>&1 &) ; sleep 2
timeout 900 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/mpmenu_qa.gd -- --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -aE "MPMENU|SCRIPT ERROR|at: |Project Colony: (Stop|quit|server)" shots_godot.log | head -300
pkill -f -- "--server" || true
kill $XP 2>/dev/null
ls shots | head -60
