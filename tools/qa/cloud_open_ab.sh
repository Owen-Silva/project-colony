#!/usr/bin/env bash
# Lane small-4: tools/qa/open_probe.gd on two versions in turn on one machine. MODES = the probe's modes per round; every
# mode starts with empty shader caches ("cold"), and the first one is played again with the caches it left ("warm").
# LOAD = ms from the world's first frame until the loading covers were gone.
set -u
. tools/qa/cloud_capped.sh
NEW=${NEW:?full sha} OLD=${OLD:?full sha}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
O=$PWD/ab_out; A=$PWD/a; mkdir -p "$O" "$A"
nproc; grep -m1 "model name" /proc/cpuinfo
for v in new old; do
	sha=$NEW; [ $v = old ] && sha=$OLD
	git init -q ../$v && ( cd ../$v && git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$sha" && git checkout -q FETCH_HEAD ) || { echo "NO TREE $v"; exit 1; }
	for f in play_driver play_v1222 play_v02x qa_lib title_more frame_watch frame_ab open_probe; do cp tools/qa/$f.gd ../$v/tools/qa/; done
	( cd ../$v && echo "TREE $v $(git rev-parse HEAD)"; "$G" --headless --path . --import >"$O/import_$v.log" 2>&1 )
	grep -m3 -A2 -E "Parse Error|SCRIPT ERROR" "$O/import_$v.log" && { echo "IMPORT BAD $v"; exit 1; }
	( cd ../$v && "$G" --headless --path . --check-only -s tools/qa/open_probe.gd 2>&1 | grep -E "Parse Error|SCRIPT ERROR" -A3 ) && { echo "PARSE BAD $v"; exit 1; }
	echo "PARSE OK $v"
	find ../$v -type f -print0 | xargs -0 cat >/dev/null      # both on a warm disk
done
play() {   # round version mode cache-name home
	local t=${3//:/_}; local log=$O/r$1_$2_${t}_$4.log out=$O/r$1_$2_${t}_$4
	mkdir -p "$5"/{data,cache,config} "$out"
	( cd ../$2 && export PROBE=$3 XDG_DATA_HOME="$5/data" XDG_CACHE_HOME="$5/cache" XDG_CONFIG_HOME="$5/config" &&
		capped "$log" 300 "$G" --path . --rendering-driver opengl3 --resolution 1366x768 -s tools/qa/open_probe.gd -- \
		--seed=5150 --diff=chill --minutes=5 --real=4 --tour=1 --ff=0 --speed=2 --out="$out" )
	echo "ROUND $1 $2 $3 $4 LOAD=$(grep -a '^COVER .*prewarm=false landing=false' "$log" | tail -1 | sed 's/.* t=\([0-9]*\).*/\1/') errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log") $(grep -a '^PROBE RESULT' "$log" || echo 'NO RESULT')"
	[ "$1" -le 2 ] && grep -aE "^(PW|COVER|CREW|FILM)" "$log" | cut -c1-200 | sed 's/^/   /' | head -60
	cp "$log" "$A"/; mkdir -p "$A/r$1_$2_$t"; cp "$out"/film_*.png "$out"/*probe_open* "$A/r$1_$2_$t"/ 2>/dev/null
}
n=0
for v in ${ORDER:-old new new old new old}; do
	n=$((n + 1)); first=1
	for m in ${MODES:-trace key:2}; do
		D=$O/home$n; rm -rf "$D"
		play $n $v $m cold "$D"
		if [ $first = 1 ]; then find "$D" -type f -not -path '*shader*' -delete; play $n $v $m warm "$D"; first=0; fi
	done
	rm -rf "$D"
done
echo "OPEN_AB DONE rounds=$n"
