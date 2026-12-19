#!/usr/bin/env bash
# Lane look-lk6: the title's living layers next to the game view's (tools/look_lk6_sheet.gd), on THIS checkout, with a
# real renderer (cloudtest --display + the opengl setup).
#   bash tools/cloud_look_lk6_sheet.sh
# Shoots the title part (main args --seed=77) and the game part (--no-title --seed=77), each with a fresh user data dir,
# then stacks them. Out: artifacts/look_lk6/{title.png, game_<day|dawn|night>_<1|2>x.png, sheet.png}, logs/. Lines:
# LK6S setup / saved / stats / sheet, then "SCRIPT ERROR lines: title N game N stack N".
# cloudtest --committed --display --timeout 30 --artifacts "artifacts/look_lk6/**" --setup "<SGL>" -- "bash tools/cloud_look_lk6_sheet.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk6
rm -rf "$A"
mkdir -p "$A/logs"
echo "LK6S lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
timeout 600 $G --headless --path . --import >/dev/null 2>&1
for P in title game; do
	extra="--no-title --seed=77"; [ "$P" = title ] && extra="--seed=77"
	U=$(mktemp -d)
	XDG_DATA_HOME=$U timeout 400 $G --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 \
		-s tools/look_lk6_sheet.gd -- --part=$P --out="$A" $extra >"$A/logs/$P.log" 2>&1
	rm -rf "$U"
	grep -E "^LK6S" "$A/logs/$P.log" | cut -c1-400
done
timeout 300 $G --headless --path . -s tools/look_lk6_sheet.gd -- --stack="$A" >"$A/logs/stack.log" 2>&1
grep -E "^LK6S" "$A/logs/stack.log"
echo "SCRIPT ERROR lines: title $(grep -c 'SCRIPT ERROR' "$A/logs/title.log") game $(grep -c 'SCRIPT ERROR' "$A/logs/game.log") stack $(grep -c 'SCRIPT ERROR' "$A/logs/stack.log")"
grep -h -m3 -A3 "SCRIPT ERROR" "$A/logs/title.log" "$A/logs/game.log" "$A/logs/stack.log" || true
