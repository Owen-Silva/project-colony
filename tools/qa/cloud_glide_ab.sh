#!/usr/bin/env bash
# Lane build-smooth: tools/qa/glide_probe.gd on two versions in turn on ONE machine (software GL: compare only inside a run).
#   NEW=<full sha> OLD=<full sha> bash tools/qa/cloud_glide_ab.sh      (both must be on GitHub; NEW may be left out: OLD alone)
# env: ORDER ("old new new old"; "old@cold" = without the game's warm-up behind the loading picture,
#      "old@60" = 1/60 s of game a frame, however long it takes: the frames of a 60 fps machine)  SIZES ("1280x720 1920x1080")  VIEWS ("small map town")
set -u
. tools/qa/cloud_capped.sh
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
OLD=${OLD:?full sha} NEW=${NEW:-}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
O=$PWD/ab_out; A=$PWD/a; mkdir -p "$O" "$A"
nproc; grep -m1 "model name" /proc/cpuinfo
for v in old new; do
	sha=$OLD; [ $v = new ] && sha=$NEW
	[ -z "$sha" ] && continue
	git init -q ../$v && ( cd ../$v && git fetch -q --depth 1 https://github.com/Owen-Silva/project-colony.git "$sha" && git checkout -q FETCH_HEAD ) || { echo "NO TREE $v"; exit 1; }
	cp tools/qa/glide_probe.gd ../$v/tools/qa/; cp tools/look_bench.gd ../$v/tools/
	( cd ../$v && echo "TREE $v $(git rev-parse HEAD)"; "$G" --headless --path . --import >"$O/import_$v.log" 2>&1 )
	grep -m3 -A2 -E "Parse Error|SCRIPT ERROR" "$O/import_$v.log" && { echo "IMPORT BAD $v"; exit 1; }
	for f in tools/qa/glide_probe.gd game/chunk_renderer.gd game/command_mode.gd game/main.gd; do
		( cd ../$v && "$G" --headless --path . --check-only -s $f 2>&1 | grep -E "Parse Error|SCRIPT ERROR" -A3 ) && { echo "PARSE BAD $v $f"; exit 1; }
	done
	echo "PARSE OK $v"
done
ORDER=${ORDER:-old new new old}
[ -z "$NEW" ] && ORDER="old old"
n=0
for w in $ORDER; do
	n=$((n + 1)); v=${w%@*}; pw=1; fix=; span=; [ $w = $v@cold ] && pw=0; [ $w = $v@60 ] && { fix='--fixed-fps 60'; span=4500; }
	for size in ${SIZES:-1280x720 1920x1080}; do
		D=$O/home$n; rm -rf "$D"; mkdir -p "$D"/{data,cache,config}
		log=$A/r${n}_${w}_$size.log; out=$A/r${n}_${w}_$size; mkdir -p "$out"
		( cd ../$v && export XDG_DATA_HOME="$D/data" XDG_CACHE_HOME="$D/cache" XDG_CONFIG_HOME="$D/config" COLONY_PREWARM=$pw &&
			SPAN=$span capped "$log" ${ROUND_S:-600} "$G" $fix --path . --rendering-driver opengl3 --resolution $size -s tools/qa/glide_probe.gd -- --no-title --seed=77 --out="$out" )
		echo "=== ROUND $n $w $size errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log")"
		grep -aE "^GLIDE (START|VIEW|R|PIX|LATE|END|NOT)" "$log" || echo "NO RESULT $(grep -m2 -aE 'ERROR' "$log")"
		[ $n -le 2 ] && grep -aE "^GLIDE F [a-z]+ 2 (open|close)" "$log"
		rm -rf "$D"
	done
done
echo "GLIDE_AB DONE rounds=$n"
