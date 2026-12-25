#!/usr/bin/env bash
# play-1224: the ready scenes behind the lines of the v0.3.2 post, one after the other at one window size.
# PART=town (farm, births, credit, coal) | trade (ship/plane trade, boat lines, guns on the map, list clicks)
# | windows (the four full pages at three window sizes, news beside a page).
# Every scene ends with one "P24 <scene> ..." line; look at the pictures in post_out/<scene>/.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
R=${RES:-1280x720}
O=post_out
mkdir -p $O
bash tools/godot_import.sh "$G" . $O/import.log || { echo "IMPORT BAD"; exit 1; }
one() {   # one <scene> <seconds> <line regex> <script> <args...>
	local n=$1 secs=$2 re=$3 s=$4 t0 log
	shift 4
	mkdir -p "$O/$n"; log=$O/$n/run.log; t0=$(date +%s)
	capped "$log" "$secs" xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution "$R" -s "$s" "$@"
	echo "##### $n"
	grep -aE "$re" "$log" | cut -c1-420 | head -${LINES_KEPT:-70}
	grep -am 4 -A3 -E "SCRIPT ERROR|Parse Error|Error calling method" "$log" | cut -c1-300
	echo "P24 $n wall=$(( $(date +%s) - t0 ))s errors=$(grep -acE 'SCRIPT ERROR|Parse Error|Error calling method' "$log") pictures=$(find "$O/$n" shots -name '*.png' 2>/dev/null | wc -l)"
	[ -d shots ] && { cp -r shots/. "$O/$n/"; rm -rf shots; }
}
case ${PART:-town} in
town)
	one farm 700 "^FS " tools/qa/farm_shots.gd --no-title -- --size=$R --out=$O/farm
	one births 900 "^N3 " tools/qa/births_shots.gd --no-title --seed=424242 -- --size=$R --out=$O/births
	one credit 1200 "^CS " tools/qa/credit_shots.gd -- --no-title --seed=56 --out=$O/credit
	one coal 900 "^CW " tools/qa/coal_way_shots.gd --no-title --seed=1 -- --size=$R --out=$O/coal ;;
trade)
	one tradeway 480 "^TW " tools/qa/trade_way_shots.gd -- --size=$R --out=$O/tradeway
	one lines 900 "^TRANSPORTQA (PASS|FAIL|INFO|SUMMARY)" tools/qa/transport_qa.gd --no-title -- --out=$O/lines --tag=$R
	one guns 700 "^MC " tools/qa/map_command_shots.gd -- --no-title --seed=11 --out=$O/guns
	one clicks 1500 "^CLICKQA (TOTAL|SUMMARY|MISS|note|error)" tools/qa/click_qa.gd -- --out=$O/clicks --only=hold,econ ;;
life)
	"$G" --headless --path . --check-only -s tools/qa/charter_life.gd 2>&1 | grep -aE "Parse Error|SCRIPT ERROR" -A3 && { echo "PARSE BAD, nothing played"; exit 1; }
	one life 1700 "^CL (DAY|EMPTY|NEW|LOG|SIGNED|SUMMARY|FAIR|NOTE|error)" tools/qa/charter_life.gd --no-title --seed=424242 -- --out=$O/life --days=${DAYS:-16} --fair=${FAIR:-0} --jobs=${JOBS:-0} ;;
windows)
	for R in 1280x720 1024x768 393x852; do
		one gov$R 600 "^GPHONE (STRIP|CLOSE|note|SAY|SUMMARY)" tools/qa/gov_phone_qa.gd --no-title -- --out=$O/gov$R --tag=$R --pre=new
		one econ$R 600 "^ECONPHONE (FAIL|SUMMARY)" tools/qa/econphone_qa.gd -- --out=$O/econ$R --tag=$R
	done
	R=1280x720
	one news 600 "^NSS " tools/qa/news_said_shots.gd -- --no-title --seed=11 --out=$O/news ;;
esac
echo "POST1224 DONE part=${PART:-town}"
