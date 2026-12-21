#!/usr/bin/env bash
# The host kit (tools/host/) on a real Windows: start, crash, stop, restore, a taken port, start with Windows
# (tools/host_kit_test.ps1). Judge by "HOST KIT OK pass=N fail=0".
# cloudtest --committed --os windows --timeout 30 --artifacts "hostkit/logs/**" -- "bash tools/cloud_host_kit_win.sh"
set -u
mkdir -p ../gd
curl -sSL -o ../gd/g.zip "https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip" || { echo "HOST KIT BAD download"; exit 1; }
7z x -y -o../gd ../gd/g.zip >/dev/null
cp ../gd/Godot_v4.7.2-stable_win64.exe ProjectColony.exe
G=../gd/Godot_v4.7.2-stable_win64_console.exe
"$G" --headless --path . --import >import.log 2>&1
timeout 150 "$G" --headless --path . -s tools/server_join_check.gd -- --create="Host Kit" >create.log 2>&1
ID=$(grep -a "^CHECK WORLD " create.log | tr -d '\r' | awk '{print $3}')
[ -n "$ID" ] || { tail -10 create.log; echo "HOST KIT BAD no world"; exit 1; }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/host_kit_test.ps1 -Repo "$(pwd -W)" -World "$ID"
