#!/usr/bin/env bash
# Lane world-fog on cloud (cloudtest, Linux + xvfb + llvmpipe): tools/world_fog_tool.gd.
#  1) shots + chunk coverage at 1366x768, 1920x1080, 2560x1440 (lane only): the fog edge at 0.25x and 1x, the army
#     in freshly revealed land, the 0.25x view with the fog hidden; WFT CHUNKS / WFT PAN = chunks not built yet.
#  2) A/B against BASE_SHA (default f4703064; needs --fetch-depth 0), alternating rounds:
#     the tick bench (headless, the 1200-unit army case) and the view bench at 1x and 0.25x (1920x1080).
#  WF_ONLY=march: skip 1) and the view bench; A/B the tick bench --march only (1200 of my militia walking: every
#     unit a live vision source the whole run, the worst case for explore).
# cloudtest --committed --display --timeout 30 --fetch-depth 0 --setup "<SGL>" --artifacts "shots/*.png" -- "bash tools/cloud_world_fog.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-f4703064}
mkdir -p shots wf_out
$G --headless --path . --import >wf_out/import_head.log 2>&1
ONLY=${WF_ONLY:-}
[ -n "$ONLY" ] || echo "== shots + chunk coverage (lane)"
[ -n "$ONLY" ] || for res in 1366x768 1920x1080 2560x1440; do
	timeout 400 $G --path . --rendering-driver opengl3 --resolution $res -s tools/world_fog_tool.gd -- --no-title --shots --out=shots --tag=$res \
		>wf_out/shots_$res.log 2>&1
	grep -E "^WFT|SCRIPT ERROR" wf_out/shots_$res.log | head -30
done
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>wf_out/wt.err || { echo "WFT base checkout failed: $(head -2 wf_out/wt.err)"; exit 1; }
cp tools/world_fog_tool.gd ../base_tree/tools/
echo "== A/B base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
$G --headless --path ../base_tree --import >wf_out/import_base.log 2>&1
for rep in 1 2; do
	for side in base head; do
		dir=.
		[ "$side" = "base" ] && dir=../base_tree
		timeout 400 $G --headless --path "$dir" -s tools/world_fog_tool.gd -- --tick ${ONLY:+--march} --tag=$side.r$rep >wf_out/tick_${side}_$rep.log 2>&1
		grep -E "^WFT TICK|^WFT SRC.*tick=(4201|7200)|SCRIPT ERROR" wf_out/tick_${side}_$rep.log | head -5
		[ -n "$ONLY" ] || for z in 1 0.25; do
			timeout 400 $G --path "$dir" --rendering-driver opengl3 --resolution 1920x1080 -s tools/world_fog_tool.gd -- --no-title \
				--view=$z --tag=$side.r$rep >wf_out/view_${side}_${z}_$rep.log 2>&1
			grep -E "^WFT VIEW|SCRIPT ERROR" wf_out/view_${side}_${z}_$rep.log | head -5
		done
	done
done
echo "script errors: $(cat wf_out/*.log | grep -c 'SCRIPT ERROR')"
cat wf_out/*.log | grep -m 8 -A2 "SCRIPT ERROR"
[ -n "$ONLY" ] || ls shots
