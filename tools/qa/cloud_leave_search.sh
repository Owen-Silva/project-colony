#!/usr/bin/env bash
# How long leaving a world waits for the landing search: tools/qa/leave_search_probe.gd (headless). LSP lines are the answer.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "LSP GATE BAD (a script does not load)"; exit 1; }
timeout 600 $G --headless --path . -s tools/qa/leave_search_probe.gd 2>&1 | tee ls.log | grep -aE "^LSP|SCRIPT ERROR|Parse Error|Error calling|ERROR:|   at:" | head -120
if grep -q "LSP DONE" ls.log && ! grep -qE "SCRIPT ERROR|Parse Error|Error calling" ls.log; then echo "LSP GATE OK"; else echo "LSP GATE BAD"; exit 1; fi
