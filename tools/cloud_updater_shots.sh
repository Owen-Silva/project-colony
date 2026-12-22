#!/usr/bin/env bash
# Updater button screenshots on cloud (cloudtest, Linux, own Xvfb at 1920x1080): runs the game FROM SOURCE with the
# test-only --update-url (a fake releases/latest JSON for v9.9.9 served by python -m http.server) and --update-shot,
# which saves the frame 3 s after the button shows, then quits. Four shots: title and in-game (--no-title), each at
# 1280x720 and 1920x1080. Lane updater-dl adds the downloading card (a 64 MB asset from tools/slow_http_server.py at
# 300,000 B/s, shot 6 s in: percent, MB of MB, speed) and the gave-up card (the exe URL refuses every connection, so
# after the retries it fails in plain words), each title + in-game at both sizes (--update-download-only keeps the
# runner's files alone, --update-shot-state picks the state). Prints "SHOTS <n>/12". PNGs: shots_out/*.png.
# cloudtest --committed --keep-run --timeout 20 --artifacts "shots_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip xvfb libgl1-mesa-dri >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_updater_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots_out
mkdir -p "$OUT" srv
cat >srv/latest.json <<'EOF'
{"tag_name": "v9.9.9", "draft": false, "prerelease": false, "html_url": "http://127.0.0.1:8766/release", "assets": []}
EOF
mkdir -p srv/dl srv/bad
head -c $((64 * 1048576)) /dev/urandom >srv/dl/ProjectColony.exe
echo "$(sha256sum srv/dl/ProjectColony.exe | cut -d' ' -f1)  ProjectColony.exe" >srv/dl/ProjectColony.exe.sha256
cp srv/dl/ProjectColony.exe.sha256 srv/bad/
rel() {   # $1 = exe url, $2 = sha url
	printf '{"tag_name": "v9.9.9", "draft": false, "prerelease": false, "html_url": "http://127.0.0.1:8766/release",\n'
	printf ' "assets": [{"name": "ProjectColony.exe", "browser_download_url": "%s"},\n' "$1"
	printf '  {"name": "ProjectColony.exe.sha256", "browser_download_url": "%s"}]}\n' "$2"
}
rel http://127.0.0.1:8768/dl/ProjectColony.exe http://127.0.0.1:8768/dl/ProjectColony.exe.sha256 >srv/dl/latest.json
rel http://127.0.0.1:9/ProjectColony.exe http://127.0.0.1:8768/bad/ProjectColony.exe.sha256 >srv/bad/latest.json
python3 -m http.server 8766 --bind 127.0.0.1 --directory srv >"$OUT/http.log" 2>&1 &
HTTP_PID=$!
python3 tools/slow_http_server.py --port 8768 --dir srv --rate 300000 2>"$OUT/slow_http.log" &
SLOW_PID=$!
sleep 2
# The button needs a known running version: set one in the RUNNER's project.godot only (lane export owns the real line).
sed -i '/^config\/version=/d' project.godot
sed -i 's/^\[application\]$/[application]\n\nconfig\/version="0.1.0"/' project.godot
grep -n "config/version" project.godot
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
N=0
shot() {   # $1 = name, $2 = WxH, rest = extra args; URL = the fake release (default: no assets)
	local name=$1 res=$2
	shift 2
	timeout 180 xvfb-run -a -s "-screen 0 1920x1080x24" $G --path . --rendering-driver opengl3 --resolution "$res" \
		--update-url="${URL:-http://127.0.0.1:8766/latest.json}" --update-shot="$OUT/$name.png" "$@" >"$OUT/$name.log" 2>&1
	echo "[$name] exit=$?"
	grep -E "UPDATER|SCRIPT ERROR" "$OUT/$name.log" | head -16
	if [ -s "$OUT/$name.png" ]; then N=$((N + 1)); fi
}
shot title_1280x720 1280x720
shot title_1920x1080 1920x1080
shot game_1280x720 1280x720 --no-title --seed=424242
shot game_1920x1080 1920x1080 --no-title --seed=424242
for res in 1280x720 1920x1080; do
	for mode in title game; do
		extra=""
		[ "$mode" = game ] && extra="--no-title --seed=424242"
		URL=http://127.0.0.1:8766/dl/latest.json shot "dl_${mode}_$res" "$res" $extra --update-auto \
			--update-download-only="$OUT/dl.bin" --update-shot-state=downloading
		URL=http://127.0.0.1:8766/bad/latest.json shot "failed_${mode}_$res" "$res" $extra --update-auto \
			--update-download-only="$OUT/bad.bin" --update-shot-state=failed
	done
done
rm -f "$OUT"/*.bin
kill $HTTP_PID $SLOW_PID 2>/dev/null
ls -la "$OUT"
echo "SHOTS $N/12"
[ "$N" = "12" ] || exit 1
