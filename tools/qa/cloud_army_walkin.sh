#!/usr/bin/env bash
# Lane v021-armyview, one cloud run (cloudtest, Linux + xvfb): walk-in frames of a battle opening, base view vs this
# tree's view, same job. tools/army_view_tool.gd --walkin at --fixed-fps 60 (2 frames a sim tick): every frame for
# 1 s once the front rows close in, PNGs into shots/wf/, logs shots/wf_log_<tag>.txt. The sim is the same in both
# runs (only game/army_view.gd is swapped for the base's copy). Judge by the "AVT WALKIN" lines.
# cloudtest --committed --display --timeout 30 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_army_walkin.sh [BASE]"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${1:-70364768}
mkdir -p shots/wf
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
run() {
	$G --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 60 -s tools/army_view_tool.gd --no-title -- \
		--walkin --out=shots/wf --tag=$1 > shots/wf_log_$1.txt 2>&1
	grep -E "AVT WALKIN|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/wf_log_$1.txt | head -40
}
cp game/army_view.gd /tmp/av_tree.gd
git cat-file -e "$BASE^{commit}" 2>/dev/null || git fetch -q --deepen=30 origin 2>/dev/null || git fetch -q origin "$BASE"
if git show "$BASE:game/army_view.gd" > /tmp/av_base.gd; then
	cp /tmp/av_base.gd game/army_view.gd
	echo "== before (army_view.gd at $BASE)"
	run before
else
	echo "AVT WALKIN base $BASE not found: no before run"
fi
cp /tmp/av_tree.gd game/army_view.gd
echo "== after (this tree)"
run after
ls shots/wf | wc -l
