#!/usr/bin/env bash
# Lane build-smooth: tools/qa/desk_storm_shots.gd with the desk of commit $1 (before) and of this tree (after).
set -u
if [ -z "${DISPLAY:-}" ]; then exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"; fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
for v in before after; do
	[ $v = before ] && git show "$1:ui/diplo_screen.gd" > ui/diplo_screen.gd
	for r in 1280x720 393x852 320x568; do
		mkdir -p "$PWD/d/$v"
		XDG_DATA_HOME="$PWD/home_$v$r" timeout 200 "$G" --path . --resolution $r --rendering-driver opengl3 -s tools/qa/desk_storm_shots.gd -- --no-title --seed=77 --out="$PWD/d/$v" > "d/$v/$r.log" 2>&1
		echo "== $v $r errors=$(grep -acE 'SCRIPT ERROR|Parse Error' "d/$v/$r.log")"; grep -a "DESK SHOT\|SCRIPT ERROR" "d/$v/$r.log" | head -4
	done
	git checkout -q -- ui
done
echo "DESK_STORM DONE pictures=$(ls d/*/*.png | wc -l)"
