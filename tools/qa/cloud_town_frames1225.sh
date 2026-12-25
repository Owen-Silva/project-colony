#!/usr/bin/env bash
# Lane play-1225, cloud only: OLD (v0.3.2) plays a town until a few days after its charter and saves it; then
# town_frames1225.gd opens that save in both versions by turns on this machine, on empty shader caches and again on the
# caches it left. ORDER = the turns. Judge by "F25 SUM" lines of one job only; ends "FRAMES1225 DONE".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD:-298f8ff0c006075ed46f100668f33a1ab2079e56}
O=$PWD/town_out; mkdir -p "$O"
nproc; grep -m1 "model name" /proc/cpuinfo
bash tools/godot_import.sh "$G" . "$O/import_new.log" || { echo "IMPORT BAD"; exit 1; }
git worktree add -q /tmp/old "$OLD" || { echo "NO OLD TREE"; exit 1; }
cp tools/qa/{bricks_town,home_check,town1225,qa_lib,town_frames1225}.gd /tmp/old/tools/qa/
bash tools/godot_import.sh "$G" /tmp/old "$O/import_old.log" || { echo "IMPORT BAD old"; exit 1; }
for d in . /tmp/old; do for f in town1225 town_frames1225; do
	"$G" --headless --path $d --check-only -s tools/qa/$f.gd 2>&1 | grep -aE "Parse Error|SCRIPT ERROR|Compile Error" -A3 && { echo "PARSE BAD $d $f, nothing played"; exit 1; }
done; done
echo "PARSE OK"
capped "$O/make.log" 1500 "$G" --headless --path /tmp/old -s tools/qa/town1225.gd -- --tag=old_make --seed="${SEED:-5}" --days="${DAYS:-6}" --wall=1200 --keep=state --save=/tmp/w.json --mid=99
grep -aE "SIGNED|SUMMARY|SAVED|SCRIPT ERROR" "$O/make.log" | cut -c1-400
[ -s /tmp/w.json ] || { echo "NO WORLD"; exit 1; }
play() {   # turn version cache home
	local d=. l=$O/f$1_$2_$3.log
	[ "$2" = old ] && d=/tmp/old
	mkdir -p "$4"/{data,cache,config} "$O/f$1_$2"
	( export XDG_DATA_HOME="$4/data" XDG_CACHE_HOME="$4/cache" XDG_CONFIG_HOME="$4/config"
	capped "$l" 420 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path $d --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/town_frames1225.gd -- --world=/tmp/w.json --out="$O/f$1_$2" )
	echo "##### turn $1 $2 $3 errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$l")"
	grep -aE "^F25 (LOAD|READY|SUM|DONE|BAD|R 1 )|SCRIPT ERROR" "$l" | cut -c1-300 | head -18
}
n=0
for v in ${ORDER:-old new new old old new}; do
	n=$((n + 1)); H=/tmp/home$n; rm -rf "$H"
	play $n $v cold "$H"
	play $n $v warm "$H"
	rm -rf "$H"
done
echo "FRAMES1225 DONE"
