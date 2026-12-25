#!/usr/bin/env bash
# Lane small-4: tools/qa/open_probe.gd, every variant in its own process with empty caches. VARS = the variants;
# a variant "x@noprewarm" runs with COLONY_PREWARM=0, "x@warm" plays again with the caches the one before it left.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
O=$PWD/ab_out; mkdir -p "$O"
nproc; grep -m1 "model name" /proc/cpuinfo
"$G" --headless --path . --import >"$O/import.log" 2>&1
grep -m3 -A2 -E "Parse Error|SCRIPT ERROR" "$O/import.log" && { echo "IMPORT BAD"; exit 1; }
"$G" --headless --path . --check-only -s tools/qa/open_probe.gd 2>&1 | grep -E "Parse Error|SCRIPT ERROR" -A3 && { echo "PARSE BAD"; exit 1; }
echo "PARSE OK"
n=0
for v in ${VARS:-trace trace@warm trace@noprewarm again ladder ladder@noprewarm key:2 key:4 key:5 key:6 key:8 key:Y}; do
	n=$((n + 1)); m=${v%@*}; pw=1; D=$O/home$n
	case $v in *@noprewarm) pw=0;; esac
	case $v in *@warm) D=$O/home$((n - 1)); find "$D" -type f -not -path '*shader*' -delete;; esac
	mkdir -p "$D"/{data,cache,config}; t=$(echo "$v" | tr ':@' '__'); log=$O/p${n}_$t.log; mkdir -p "$O/p${n}_$t"
	( export PROBE=$m COLONY_PREWARM_LOG=1 XDG_DATA_HOME="$D/data" XDG_CACHE_HOME="$D/cache" XDG_CONFIG_HOME="$D/config"
		[ $pw = 0 ] && export COLONY_PREWARM=0
		capped "$log" 300 "$G" --path . --rendering-driver opengl3 --resolution 1366x768 -s tools/qa/open_probe.gd -- \
		--seed=5150 --diff=chill --minutes=5 --real=4 --tour=1 --ff=0 --speed=2 --out="$O/p${n}_$t" )
	echo "=== $n $v errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log")"
	grep -a -m3 -A3 -E "SCRIPT ERROR|Error calling method" "$log"
	grep -aE "^(PW|COVER|SWATCH|TRACE|LADDER|PRESS|PROBE RESULT|AB frame)" "$log" | cut -c1-230 | head -90
	mkdir -p a; cp "$log" a/; cp "$O/p${n}_$t"/*probe_open* a/p${n}_$t.png 2>/dev/null
done
echo "OPEN_PROBE DONE variants=$n"
