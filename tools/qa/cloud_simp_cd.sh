#!/usr/bin/env bash
# Goal strip and automation checks on cloud. Collect shots/simpcd_*.png.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots || exit 1
timeout 300 "$G" --headless --path . --import >/dev/null 2>&1 || exit 1
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1920x1080x24")
fi
log=shots/simpcd.log
timeout 600 "${RUN[@]}" "$G" --path . --rendering-driver opengl3 --resolution 1600x1000 \
	-s tools/qa/simp_cd_shots.gd -- --no-title --seed="${SEED:-11}" --out=shots > "$log" 2>&1
status=$?
grep -E '^SIMPCD (PASS|FAIL|SUMMARY)|SCRIPT ERROR|Parse Error|ERROR:|at: ' "$log"
if [ "$status" -ne 0 ] || grep -Eq '^SIMPCD FAIL|SCRIPT ERROR|Parse Error' "$log" \
	|| ! grep -Eq '^SIMPCD SUMMARY pass=[1-9][0-9]* fail=0$' "$log"; then
	exit 1
fi
grep -x 'SIMPCD GATE OK' "$log"
