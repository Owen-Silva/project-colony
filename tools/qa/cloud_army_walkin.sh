#!/usr/bin/env bash
# Lane v021-armyview(2), one cloud run (cloudtest, Linux + xvfb): walk-in frames of a battle opening, base view vs this
# tree's view, same job. tools/army_view_tool.gd --walkin at --fixed-fps 60 (2 frames a sim tick): every frame once
# the front rows close in (or around the order, --stand), PNGs into shots/wf/, logs shots/wf_log_<tag>.txt. The sim
# is the same in every run (only game/army_view.gd is swapped for the base's / mid's copy). Judge by "AVT WALKIN" lines.
# cloudtest --committed --display --timeout 40 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_army_walkin.sh [BASE [MID]]"
# Configs (WF_CONFIGS, space separated name:flags with commas for spaces): plain = two warm lines closing in (lane
# v021-armyview); hotplain = every squad HOT, recording once 12 hot rows walk in on ladder3's 3-tick cadence
# (class hfight); hotstand = every squad HOT, standing 40 ticks then marching; warmstand = the same with warm rows.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${1:-70364768}
MID=${2:-}
CONFIGS=${WF_CONFIGS:-"plain: hotplain:--hot hotstand:--hot,--stand=40 warmstand:--stand=40"}
mkdir -p shots/wf
git log --oneline -1
$G --headless --path . --import >/dev/null 2>&1
run() {   # tag flags...
	local t=$1; shift
	$G --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 60 -s tools/army_view_tool.gd --no-title -- \
		--walkin --out=shots/wf --tag=$t "$@" > shots/wf_log_$t.txt 2>&1
	grep -E "AVT WALKIN|SCRIPT ERROR|Parse Error|^ERROR|^ +at: " shots/wf_log_$t.txt | head -40
}
cp game/army_view.gd /tmp/av_tree.gd
for c in $BASE $MID; do
	git cat-file -e "$c^{commit}" 2>/dev/null || git fetch -q --deepen=30 origin 2>/dev/null || git fetch -q origin "$c"
done
for cfg in $CONFIGS; do
	name=${cfg%%:*}
	flags=$(echo "${cfg#*:}" | tr ',' ' ')
	if git show "$BASE:game/army_view.gd" > /tmp/av_base.gd; then
		cp /tmp/av_base.gd game/army_view.gd
		echo "== $name before (army_view.gd at $BASE) $flags"
		run ${name}_before $flags
	else
		echo "AVT WALKIN base $BASE not found: no before run"
	fi
	if [ -n "$MID" ] && git show "$MID:game/army_view.gd" > /tmp/av_mid.gd; then
		cp /tmp/av_mid.gd game/army_view.gd
		echo "== $name mid (army_view.gd at $MID) $flags"
		run ${name}_mid $flags
	fi
	cp /tmp/av_tree.gd game/army_view.gd
	echo "== $name after (this tree) $flags"
	run ${name}_after $flags
done
ls shots/wf | wc -l
