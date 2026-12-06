#!/usr/bin/env bash
# Lane families: headless sim tick cost, lane vs main, on ONE runner (relative numbers only). Fetches main's commit into a
# side worktree, copies tools/families_simbench.gd there, and alternates lane / main runs 3x each. Judge by the FSIM lines.
# cloudtest --timeout 30 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_families_simbench.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-478936d8e06bf5a6ae248c266aacb78f9d78a389}
git fetch -q --depth=1 origin "$BASE" && git worktree add -q ../mainwt FETCH_HEAD || { echo "FSIM could not fetch main"; exit 1; }
cp tools/families_simbench.gd ../mainwt/tools/
$G --headless --path . --import >/dev/null 2>&1
$G --headless --path ../mainwt --import >/dev/null 2>&1
for i in 1 2 3; do
	echo -n "lane: "; $G --headless --path . -s tools/families_simbench.gd 2>&1 | grep -E "FSIM|SCRIPT ERROR" | head -3
	echo -n "main: "; $G --headless --path ../mainwt -s tools/families_simbench.gd 2>&1 | grep -E "FSIM|SCRIPT ERROR" | head -3
done
