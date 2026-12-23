#!/usr/bin/env bash
# Lane site-030, cloud: the page's stills from the v0.3.0 candidate (REF), checked out beside this branch.
# PARTS: street city civdesk warview (default all). Pictures in shots/. Judge by the END / SUMMARY / GATE lines, then LOOK.
set -u
W=$PWD; G=$W/Godot_v4.7.2-stable_linux.x86_64
git fetch -q --depth 1 origin "${REF:-lane/join-5b}" && git worktree add -q --detach /tmp/game FETCH_HEAD || exit 1
cp site/explore/orbit/_cmp/gameshots.gd /tmp/game/tools/
cd /tmp/game && ln -s "$G" . && echo "game at $(git rev-parse --short HEAD)"
bash tools/godot_import.sh "$G" . >/dev/null || exit 1
mkdir -p "$W/shots"
for P in ${PARTS:-street city civdesk warview}; do
	echo "== $P"
	case $P in
	street|city)
		T=""; [ $P = street ] && T="--no-title --seed=77"
		timeout 900 "$G" --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/gameshots.gd -- \
			--mode=$P --out="$W/shots" $T 2>&1 | grep -aE "SITESHOT|SCRIPT ERROR|Parse Error|at: " | cut -c1-500 | head -40;;
	civdesk) CIVDESK_RES=1280x720 bash tools/cloud_civdesk_qa.sh 2>&1 | tail -30; cp shots/*.png "$W/shots/";;
	warview) bash tools/cloud_warview_qa.sh 2>&1 | tail -12; cp shots/war_*1280* "$W/shots/" 2>/dev/null || cp shots/war_*.png "$W/shots/";;
	esac
done
ls "$W/shots"
