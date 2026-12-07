#!/usr/bin/env bash
# Updater button screenshots on cloud (cloudtest, Linux, own Xvfb at 1920x1080): runs the game FROM SOURCE with the
# test-only --update-url (a fake releases/latest JSON for v9.9.9 served by python -m http.server) and --update-shot,
# which saves the frame 3 s after the button shows, then quits. Four shots: title and in-game (--no-title), each at
# 1280x720 and 1920x1080. Prints "SHOTS <n>/4" and the UPDATER lines. PNGs: shots_out/*.png.
# cloudtest --committed --keep-run --timeout 20 --artifacts "shots_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip xvfb libgl1-mesa-dri >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_updater_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots_out
mkdir -p "$OUT" srv
cat >srv/latest.json <<'EOF'
{"tag_name": "v9.9.9", "draft": false, "prerelease": false, "html_url": "http://127.0.0.1:8766/release", "assets": []}
EOF
python3 -m http.server 8766 --bind 127.0.0.1 --directory srv >"$OUT/http.log" 2>&1 &
HTTP_PID=$!
sleep 2
# The button needs a known running version: set one in the RUNNER's project.godot only (lane export owns the real line).
sed -i '/^config\/version=/d' project.godot
sed -i 's/^\[application\]$/[application]\n\nconfig\/version="0.1.0"/' project.godot
grep -n "config/version" project.godot
$G --headless --path . --import >"$OUT/import.log" 2>&1
N=0
shot() {   # $1 = name, $2 = WxH, rest = extra args
	local name=$1 res=$2
	shift 2
	timeout 120 xvfb-run -a -s "-screen 0 1920x1080x24" $G --path . --rendering-driver opengl3 --resolution "$res" \
		--update-url=http://127.0.0.1:8766/latest.json --update-shot="$OUT/$name.png" "$@" >"$OUT/$name.log" 2>&1
	echo "[$name] exit=$?"
	grep -E "UPDATER|SCRIPT ERROR" "$OUT/$name.log" | head -8
	if [ -s "$OUT/$name.png" ]; then N=$((N + 1)); fi
}
shot title_1280x720 1280x720
shot title_1920x1080 1920x1080
shot game_1280x720 1280x720 --no-title --seed=424242
shot game_1920x1080 1920x1080 --no-title --seed=424242
kill $HTTP_PID 2>/dev/null
ls -la "$OUT"
echo "SHOTS $N/4"
[ "$N" = "4" ] || exit 1
