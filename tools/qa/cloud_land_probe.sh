#!/usr/bin/env bash
# What is in the longest picture of a landing? tools/qa/land_probe_qa.gd three times (cloudtest): "cold" = the software driver
# has no program of the game yet, "warm" = the same again with the programs the first run left, "split" = cold, every new
# kind of item timed alone. A long picture that is there cold, gone warm, and wrote programs is the driver's compiler.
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
for W in cold warm split; do
	O=$PWD/shots/land_$W
	mkdir -p "$O"
	[ $W = split ] && D=/tmp/mesa_b || D=/tmp/mesa_a
	echo "== $W, programs in the cache before: $(find $D -type f | wc -l)"
	MESA_SHADER_CACHE_DIR=$D LAND_SPLIT=$([ $W = split ] && echo 1 || echo 0) timeout 1500 "$G" --path . --resolution 1280x720 \
		--rendering-driver opengl3 -s tools/qa/land_probe_qa.gd --no-title -- --out="$O" 2>&1 | head -c 20000000 > "$O/log.txt"
	echo "programs in the cache after: $(find $D -type f | wc -l)"
	grep -aE "FLYQA (FAIL|note|summary|GATE)|LANDP [^ ].*: [0-9]+ pictures|LANDP LONG|SCRIPT ERROR|Parse Error|Error calling method" "$O/log.txt" | cut -c1-600 | head -60
	grep -aq "FLYQA GATE OK" "$O/log.txt" || bad=1
	grep -aqE "SCRIPT ERROR|Error calling method" "$O/log.txt" && bad=1
done
echo "LANDPROBE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
