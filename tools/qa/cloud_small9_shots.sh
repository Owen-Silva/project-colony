#!/usr/bin/env bash
# Lane small-9, cloud only: this lane's scripts parsed first (an error ends the run), then the building cards (panels1225.gd) and
# the outline and the alarm (small9_shots.gd) at five sizes, one sheet per size and part in shots/sheets.
# Judge by "S9 SHOTS OK|BAD" and look at the sheets.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots; bad=0
mkdir -p "$S/p" "$S/a" "$S/sheets"
bash tools/qa/cloud_small9_parse.sh || { echo "S9 SHOTS BAD parse"; exit 1; }
play() { # <size> <script> <out> <last line> [more]
	local log=$S/$3-$1.log
	XDG_DATA_HOME="$PWD/home_$3$1" timeout 600 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path . --resolution $1 --rendering-driver opengl3 \
		-s "$2" --no-title -- --out="$S/$3" --tag=$1 ${5:-} 2>&1 | head -c 20000000 >"$log"
	grep -E -A2 "^P25|^S9P|SCRIPT ERROR|Parse Error" "$log" | grep -v "^--" | cut -c1-520 | head -60
	grep -q "^$4 $1" "$log" || { echo "S9 BAD $1 $2: not finished"; bad=1; }
	grep -q "^S9P BAD" "$log" && { echo "S9 BAD $1 $2: $(grep -c "^S9P BAD" "$log") faults"; bad=1; }
	[ "$3" != a ] || [ "$(grep -c "^S9P $1 alarm on" "$log")" = 9 ] || { echo "S9 BAD $1 $2: not every page was looked at"; bad=1; }
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$log" && { echo "S9 BAD $1 $2: errors"; bad=1; }
}
for R in ${SIZES:-1280x720 1920x1080 844x390 393x852 320x568}; do
	play $R tools/qa/panels1225.gd p "P25 DONE" "--only=${KINDS:-coal_generator,electronics_plant,smelter,glassworks,cement_works,kiln,mines,menu:house,menu:sawmill,menu:wind_turbine}"
	play $R tools/qa/small9_shots.gd a "S9P DONE"
	W=640; case $R in 393*|320*) W=393 ;; 1280*|1920*) W=960 ;; esac
	T=2x; case $R in 393*|320*) T=5x ;; 844*) T=3x ;; esac
	montage "$S"/p/${R}_menu_*.png -geometry "${W}x+6+6" -tile $T -background '#444' "$S/sheets/menu_$R.png"
	montage $(ls "$S"/p/${R}_*.png | grep -v _menu_) -geometry "${W}x+6+6" -tile $T -background '#444' "$S/sheets/cards_$R.png"
	montage "$S"/a/${R}_outline_*.png -geometry "${W}x+6+6" -tile 2x -background '#444' "$S/sheets/outline_$R.png"
	montage "$S"/a/${R}_alarm_*.png -geometry "${W}x+6+6" -tile $T -background '#444' "$S/sheets/alarm_$R.png"
done
ls "$S/sheets"
[ $bad = 0 ] && echo "S9 SHOTS OK" || echo "S9 SHOTS BAD"
