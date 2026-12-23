#!/usr/bin/env bash
# Lane nits-1223, cloud (Linux + xvfb + llvmpipe): tools/nits_shots.gd on this branch (after_*) and on BASE_SHA
# (before_*) at 1280x720 and 1920x1080 into shots/. Judge by the "NITS GATE" lines, then look at the pictures.
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "BASE_SHA=<sha> bash tools/cloud_nits_shots.sh"
set -u
H=$PWD
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
shoot() {   # <dir> <before|after>
	cd "$1" || return
	bash tools/godot_import.sh "$G" . || return
	for R in 1280x720 1920x1080; do
		echo "== $2 $R"
		timeout 600 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --resolution $R --rendering-driver opengl3 \
			-s tools/nits_shots.gd --no-title -- --out="$H/shots" --tag="$2_$R" 2>&1 | grep -aE "NITS|SCRIPT ERROR|Parse Error" | cut -c1-420
	done
	cd "$H"
}
shoot "$H" after
if [ -n "${BASE_SHA:-}" ]; then
	git worktree add -q /tmp/base "$BASE_SHA" && cp tools/nits_shots.gd /tmp/base/tools/ && shoot /tmp/base before
fi
ls shots
