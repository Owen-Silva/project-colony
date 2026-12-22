#!/usr/bin/env bash
# Lane dev-channel: DEV badge screenshots on cloud (cloudtest, Linux, own Xvfb at 1920x1080). Stamps the RUNNER's
# project.godot like a dev export (tools/dev_stamp.sh), then runs the game FROM SOURCE with the test-only --dev-badge
# (a source run has no "dev" feature tag) and --dev-badge-shot, which saves the frame and quits. Four shots: title and
# in-game (--no-title), each at 1920x1080 and 1366x768. Prints the badge text, "SHOTS <n>/4". PNGs: shots_out/*.png.
# cloudtest --committed --timeout 20 --artifacts "shots_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip xvfb libgl1-mesa-dri >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_dev_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots_out
mkdir -p "$OUT"
bash tools/dev_stamp.sh | tee "$OUT/dev_stamp.txt"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
N=0
shot() {   # $1 = name, $2 = WxH, $3 = seconds before the shot, rest = extra args
	local name=$1 res=$2 after=$3
	shift 3
	timeout 150 xvfb-run -a -s "-screen 0 1920x1080x24" $G --path . --rendering-driver opengl3 --resolution "$res" \
		--dev-badge --dev-badge-shot="$OUT/$name.png" --dev-badge-shot-after="$after" "$@" >"$OUT/$name.log" 2>&1
	echo "[$name] exit=$?"
	grep -E "DEVBADGE|SCRIPT ERROR" "$OUT/$name.log" | head -8
	if [ -s "$OUT/$name.png" ]; then N=$((N + 1)); fi
}
shot title_1920x1080 1920x1080 3
shot title_1366x768 1366x768 3
shot game_1920x1080 1920x1080 12 --no-title --seed=424242
shot game_1366x768 1366x768 12 --no-title --seed=424242
ls -la "$OUT"
echo "SHOTS $N/4"
[ "$N" = "4" ] || exit 1
