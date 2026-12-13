#!/usr/bin/env bash
# Lane v021-simp-title click-through QA on cloud: Display setting (title + in-game Options), F11 / Alt+Enter, settings.cfg,
# the one-button Create New World page. Judge by "SIMPTITLE GATE OK" and the "SIMPTITLE summary:" line.
# A real X server with a window manager (openbox) so fullscreen fills the 2560x1600 screen like a desktop would.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "$SGL" -- "bash tools/qa/cloud_simp_title.sh"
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
xdpyinfo 2>/dev/null | grep -m1 dimensions
timeout 900 $G --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/simp_title_qa.gd -- --window-mode-test --out=shots > shots_godot.log 2>&1
echo "exit $?"
grep -aE "SIMPTITLE|SCRIPT ERROR|at: " shots_godot.log | head -200
kill $XP 2>/dev/null
ls shots | head -40
