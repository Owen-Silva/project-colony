#!/usr/bin/env bash
# Lane play-1225, cloud only: town1225.gd (a town 40 days after its charter) on this tree and on OLD, SEEDS maps, four at a
# time; then town1225_screen.gd (real window, real clicks) in this tree's town of the first seed. Logs, pictures: town_out/.
# cloudtest --committed --fetch-depth 0 --display --timeout 170 --setup "$SGL" --artifacts "town_out/**"
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OLD=${OLD:-298f8ff0c006075ed46f100668f33a1ab2079e56}
SEEDS=${SEEDS:-5 7}; DAYS=${DAYS:-40}; WALL=${WALL:-4500}
O=$PWD/town_out; mkdir -p "$O"
bash tools/godot_import.sh "$G" . "$O/import_new.log" || { echo "IMPORT BAD"; exit 1; }
git worktree add -q /tmp/old "$OLD" || { echo "NO OLD TREE"; exit 1; }
cp tools/qa/{bricks_town,home_check,town1225,qa_lib,town1225_screen}.gd /tmp/old/tools/qa/
bash tools/godot_import.sh "$G" /tmp/old "$O/import_old.log" || { echo "IMPORT BAD old"; exit 1; }
for d in . /tmp/old; do for f in town1225 town1225_screen; do
	"$G" --headless --path $d --check-only -s tools/qa/$f.gd 2>&1 | grep -aE "Parse Error|SCRIPT ERROR|Compile Error" -A3 && { echo "PARSE BAD $d $f, nothing played"; exit 1; }
done; done
echo "PARSE OK"
one() {   # side seed
	local d=. keep=floor n=$1_$2
	[ "$1" = old ] && d=/tmp/old keep=state
	capped "$O/$n.log" $((WALL + 300)) "$G" --headless --path $d -s tools/qa/town1225.gd -- --tag="$n" --seed="$2" --days="$DAYS" --wall="$WALL" --keep=$keep --save="/tmp/$n.json" --mid=${MID:-15}
	echo "##### $n errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$O/$n.log")"
	grep -aE "^(E25 .*(ORDER|ASK|SUMMARY|SAVED)|HC (SIGNED|SUM|COMPANY|SITES))|SCRIPT ERROR|Parse Error" "$O/$n.log" | cut -c1-900 | head -20
}
for sd in $SEEDS; do for side in new old; do
	while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done
	one $side $sd &
done; done
wait
sd=${SEEDS%% *}
for w in "/tmp/new_$sd.json"; do
	mkdir -p "$O/screen"
	capped "$O/screen.log" 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 -s tools/qa/town1225_screen.gd -- --world="$w" --out="$O/screen"
	echo "##### screen errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' "$O/screen.log")"
	grep -aE "^S25|SCRIPT ERROR|Parse Error" "$O/screen.log" | cut -c1-1500 | head -60
done
gzip -k /tmp/new_*.json && cp /tmp/new_*.json.gz "$O/" 2>/dev/null; ls -la "$O"/*.gz | awk '{print $5,$9}'
echo "TOWN1225 DONE"
