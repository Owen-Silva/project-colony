#!/usr/bin/env bash
# Lane play-1224: longest frames of two versions in turn on one machine (tools/qa/frame_ab.gd). Every round starts with
# empty shader caches ("cold", a first start) and is played again with the caches it left ("warm", a later start), so
# the version that happens to run first does not pay for the other one.
set -u
. tools/qa/cloud_capped.sh
NEW=${NEW:?full sha} OLD=${OLD:?full sha}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
O=$PWD/ab_out; mkdir -p "$O"
nproc; grep -m1 "model name" /proc/cpuinfo
for v in new old; do
	sha=$NEW; [ $v = old ] && sha=$OLD
	git init -q ../$v && ( cd ../$v && git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$sha" && git checkout -q FETCH_HEAD ) || { echo "NO TREE $v"; exit 1; }
	for f in play_driver play_v1222 play_v02x qa_lib title_more frame_watch frame_ab; do cp tools/qa/$f.gd ../$v/tools/qa/; done
	( cd ../$v && echo "TREE $v $(git rev-parse HEAD) $(grep -m1 config/version= project.godot)"; "$G" --headless --path . --import >"$O/import_$v.log" 2>&1 )
	grep -m3 -A2 -E "Parse Error|SCRIPT ERROR" "$O/import_$v.log" && { echo "IMPORT BAD $v"; exit 1; }
	( cd ../$v && "$G" --headless --path . --check-only -s tools/qa/frame_ab.gd 2>&1 | grep -E "Parse Error|SCRIPT ERROR" -A3 ) && { echo "PARSE BAD $v"; exit 1; }
	echo "PARSE OK $v"
	find ../$v -type f -print0 | xargs -0 cat >/dev/null      # both on a warm disk
done
n=0
for v in ${ORDER:-new old old new new old}; do
	n=$((n + 1)); D=$O/home$n
	mkdir -p "$D"/{data,cache,config}
	for c in cold warm; do
		[ $c = warm ] && find "$D" -type f -not -path '*shader*' -delete
		log=$O/r${n}_${v}_$c.log; mkdir -p "$O/r${n}_${v}_$c"; t0=$(date +%s)
		( cd ../$v && export XDG_DATA_HOME="$D/data" XDG_CACHE_HOME="$D/cache" XDG_CONFIG_HOME="$D/config" &&
			capped "$log" 240 "$G" --path . --rendering-driver opengl3 --resolution 1366x768 -s tools/qa/frame_ab.gd -- \
			--seed=5150 --diff=chill --minutes=5 --real=4 --tour=1 --ff=0 --speed=2 --out="$O/r${n}_${v}_$c" )
		echo "ROUND $n $v $c wall=$(( $(date +%s) - t0 ))s errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log") shader_files=$(find "$D" -type f -path '*shader*' | wc -l) $(grep -a '^AB RESULT' "$log" || echo 'NO RESULT')"
		grep -a "^AB frame" "$log" | sed "s/^/   /" | head -20
	done
	rm -rf "$D"
done
echo "FRAME_AB DONE rounds=$n"
