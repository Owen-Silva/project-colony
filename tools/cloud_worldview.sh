#!/usr/bin/env bash
# Lane worldview on cloud (cloudtest, Linux + xvfb + llvmpipe): (1) tools/worldview_shots.gd in the real game
# (M map with a discovered civ + hover, zoomed map, minimap, Trade screen News tab; 1920x1080 then 1280x720);
# (2) map open/close frame A/B: tools/worldview_map_bench.gd at BASE_SHA (default origin/main; needs
# --fetch-depth 0) and at this tree, interleaved, REPS each, at 1280x720 and 1920x1080 (software GL: compare
# the two sides of one run only). Prints "WV SHOT" and "WVBENCH" lines, and per bench run a "WVFIRST" line (lane
# worldview2: worst frame of the FIRST open vs the median of later opens' worst, the first frames "dt/process ms").
# Env: SHOTS=0 skips the shots; RESS="1920x1080" picks sizes; VARIANTS="none atlas map" = the bench's --prewarm
# (atlas: rebuild the civ icon atlas before the first open and time it; map: open + close the map once first).
# cloudtest --committed --display --timeout 30 --fetch-depth 0 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "shots/*.png" -- "bash tools/cloud_worldview.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-origin/main}
mkdir -p shots wv_out
bash tools/godot_import.sh "$G" . wv_out/import_head.log || exit 1
touch wv_out/shots.log
if [ "${SHOTS:-1}" != "0" ]; then
	timeout 300 $G --path . --rendering-driver opengl3 --resolution 1920x1080 -s tools/worldview_shots.gd -- --no-title --seed=${SEED:-11} --out=shots >wv_out/shots.log 2>&1
	grep -E "WV SHOT|SCRIPT ERROR" wv_out/shots.log | head -40
	ls shots
fi
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>wv_out/wt.err || { echo "WVBENCH base checkout failed: $(head -2 wv_out/wt.err)"; exit 1; }
cp tools/worldview_map_bench.gd ../base_tree/tools/
echo "WVBENCH base $(git -C ../base_tree log --oneline -1 | cut -c1-60) head $(git log --oneline -1 | cut -c1-60)"
bash tools/godot_import.sh "$G" ../base_tree wv_out/import_base.log || exit 1
for rep in $(seq 1 ${REPS:-2}); do
	for res in ${RESS:-1280x720 1920x1080}; do
		for var in ${VARIANTS:-none}; do
			for side in base head; do
				dir=.
				[ "$side" = "base" ] && dir=../base_tree
				lg=wv_out/bench_${side}_${res}_${var}_$rep.log
				timeout 300 $G --path "$dir" --rendering-driver opengl3 --resolution $res -s tools/worldview_map_bench.gd -- --no-title --seed=${SEED:-11} --prewarm=$var >$lg 2>&1
				echo "WVBENCH $side r$rep $(grep -m1 '^WVBENCH' $lg || echo "<missing> $res")"
				echo "WVFIRST $side r$rep $(grep -m1 '^WVFIRST' $lg | cut -c9- || echo "<missing> $res")"
				grep '^WVPROBE' $lg | sed "s/^/  $side r$rep /"
			done
		done
	done
done
ERRS=$(cat wv_out/shots.log wv_out/bench_*.log | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
cat wv_out/shots.log wv_out/bench_*.log | grep -m 5 -A2 "SCRIPT ERROR"
[ "$ERRS" = "0" ]
