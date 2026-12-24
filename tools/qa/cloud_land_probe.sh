#!/usr/bin/env bash
# What is in the longest picture of a landing? tools/qa/land_probe_qa.gd three times (cloudtest): "cold" = the software driver
# has no program of the game yet, "warm" = the same again with the programs the first run left, "split" = cold, every new
# kind of item timed alone. A long picture that is there cold, gone warm, and wrote programs is the driver's compiler.
# "bash tools/qa/cloud_land_probe.sh ab" = the start-up pictures (game/prewarm.gd) with and without the tall fade piece, on
# one machine, every one cold (all shader caches wiped) and then warm: old new new old. Look at "LANDP start-up" and at the
# longest picture of the first landing.
# Output shots/land_<which>/log.txt; "LANDPROBE GATE OK" = all landings were looked at (it measures, it judges no time).
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "LANDPROBE GATE BAD (a script does not load)"; exit 1; }
bad=0
export MESA_DISK_CACHE_MULTI_FILE=true
rm -rf /tmp/mesa_a /tmp/mesa_b && mkdir -p /tmp/mesa_a /tmp/mesa_b
RUNS="cold warm split"
[ "${1:-}" = ab ] && RUNS="old1_cold old1_warm new1_cold new1_warm new2_cold new2_warm old2_cold old2_warm"
for W in $RUNS; do
	case $W in
	old*) export LAND_PREWARM=1 COLONY_PREWARM_LOG=1 COLONY_PREWARM_SWATCH=toswlbg ;;
	new*) export LAND_PREWARM=1 COLONY_PREWARM_LOG=1; unset COLONY_PREWARM_SWATCH ;;
	esac
	case $W in ???[12]_cold)
		rm -rf /tmp/mesa_a && mkdir -p /tmp/mesa_a
		for d in "$HOME/.cache" "$HOME/.local/share/godot" ./.godot; do
			[ -d "$d" ] && find "$d" -maxdepth 6 -type d -iname '*shader*cache*' -prune -exec rm -rf {} +
		done ;;
	esac
	O=$PWD/shots/land_$W
	mkdir -p "$O"
	[ $W = split ] && D=/tmp/mesa_b || D=/tmp/mesa_a
	echo "== $W, programs in the cache before: $(find $D -type f | wc -l)"
	MESA_SHADER_CACHE_DIR=$D LAND_SPLIT=$([ $W = split ] && echo 1 || echo 0) timeout 1500 "$G" --path . --resolution 1280x720 \
		--rendering-driver opengl3 -s tools/qa/land_probe_qa.gd --no-title -- --out="$O" 2>&1 | head -c 20000000 > "$O/log.txt"
	echo "programs in the cache after: $(find $D -type f | wc -l)"
	grep -aE "FLYQA (FAIL|note|summary|GATE)|LANDP [^ ].*: [0-9]+ pictures|LANDP (LONG|MASK|CACHE|start-up)|^SWATCH|SCRIPT ERROR|Parse Error|Error calling method" "$O/log.txt" | cut -c1-600 | head -60
	grep -aq "FLYQA GATE OK" "$O/log.txt" || bad=1
	grep -aqE "SCRIPT ERROR|Error calling method" "$O/log.txt" && bad=1
done
echo "LANDPROBE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
