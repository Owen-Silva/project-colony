#!/usr/bin/env bash
# The open page with its news strip, played with a real mouse and a finger: this tree, then OLD (a full sha) with the same probe.
#   OLD=<full sha> bash tools/qa/cloud_news_sweep.sh        (needs a display, --fetch-depth 0)
# Before that the unit test on this tree, and again with OLD's two files in place (must be red). Pictures and logs in a/.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64; W=$PWD; mkdir -p "$W/a"
bash tools/qa/cloud_space_tests.sh test_news_view,test_phone_hud,test_toast_screens,test_ui_left || exit 1
"$G" --headless --path . --check-only -s tools/qa/news_sweep.gd 2>&1 | grep -E "Parse Error|SCRIPT ERROR" -A3 && { echo "PARSE BAD"; exit 1; }
echo "PARSE OK"
cp ui/news_room.gd ui/tech_screen.gd "$W/a/"
git show "$OLD:ui/news_room.gd" > ui/news_room.gd; git show "$OLD:ui/tech_screen.gd" > ui/tech_screen.gd
echo "RED PROOF (both files as in $OLD): the next gate must be BAD"
bash tools/qa/cloud_space_tests.sh test_news_view
cp "$W/a/news_room.gd" "$W/a/tech_screen.gd" ui/; rm -f "$W"/a/*.gd
echo "TREE BACK $(git status --short ui | wc -l) changed files in ui"
sweep() {
  mkdir -p strip_out
  SP_TAG=$1 timeout 1500 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/news_sweep.gd -- --no-title 2>&1 | head -c 20000000 > "$W/a/$1.log"
  echo "== SWEEP $1"; grep -aE "^SP " "$W/a/$1.log" | cut -c1-900
  grep -aE "SCRIPT ERROR|Parse Error|Error calling|^ +at: " "$W/a/$1.log" | sort | uniq -c | head -8
  echo "$1 script errors $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$W/a/$1.log")"
  cp strip_out/*.png "$W/a/"
}
sweep new
git worktree add -q ../old "$OLD" && cd ../old && cp "$W/tools/qa/news_sweep.gd" "$W/tools/qa/qa_lib.gd" tools/qa/ && cp "$W/tests/test_news_view.gd" tests/ \
  && bash tools/godot_import.sh "$G" . && sweep old
echo "NEWS SWEEP ENDED"
