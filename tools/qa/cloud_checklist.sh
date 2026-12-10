#!/usr/bin/env bash
# Controls / menus / screens checklist on cloud (cloudtest, Linux + xvfb + llvmpipe, opengl3, windowed so screenshots
# are real). Runs tools/qa/checklist.gd for RES (comma list, default all three) and SEED (default 7); writes the
# shots, checklist.json, checklist.log and the full Godot log to qa_out/checklist/, then prints every CHECK /
# CHECKLIST / SCRIPT ERROR line and the summary. Exit code = the checklist's (0 = no FAIL).
#
# cloudtest --display --timeout 25 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "RES=1280x720 bash tools/qa/cloud_checklist.sh"
#
# All three sizes: drop RES= (default 1280x720,1366x768,1920x1080) and use --timeout 40.
# SANDBOX=0 skips the sandbox world section (Save & Quit to Title + a Sandbox / Developed town world).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
RES="${RES:-1280x720,1366x768,1920x1080}"
SEED="${SEED:-7}"
SANDBOX="${SANDBOX:-1}"
CAP="${CAP:-}"
OUT=qa_out/checklist
mkdir -p "$OUT"
FIRST="${RES%%,*}"
if [ -z "$CAP" ]; then
	N=$(echo "$RES" | tr ',' '\n' | grep -c .)
	CAP=$((360 + 360 * N))
	[ "$CAP" -gt 1800 ] && CAP=1800
fi

echo "== import"
timeout 300 $G --headless --path . --import >/dev/null 2>&1 || echo "(import exited $?)"

# Our own X screen big enough for 1920x1080 (cloudtest's xvfb-run default screen can be smaller). 2560x1600: with
# 1920x1200 the 1920x1080 window sat ~120 px low, so the cursor warp could not reach the menu bar (y > 959) and
# fell back to main.mouse_override (22 cursor fallbacks in run 47619930569).
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi

echo "== checklist RES=$RES SEED=$SEED SANDBOX=$SANDBOX cap=${CAP}s"
timeout $((CAP + 120)) "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution "$FIRST" \
	-s tools/qa/checklist.gd -- --late --out="$OUT" --res="$RES" --seed="$SEED" --cap="$CAP" --sandbox="$SANDBOX" > "$OUT/godot.log" 2>&1
CODE=$?
echo "== exit $CODE"
echo "== files: $(ls "$OUT" | grep -c png) png in $OUT"

grep -E "^(CHECK |CHECKLIST)|SCRIPT ERROR|^   at: " "$OUT/godot.log" | grep -vE "^   at: .*(drivers|servers|platform|core)/" | head -400
echo "== FAIL lines"
grep -E "^CHECK FAIL" "$OUT/godot.log" || echo "(none)"
echo "== summary"
grep -E "^CHECKLIST " "$OUT/godot.log" || echo "CHECKLIST missing: the run died early (see $OUT/godot.log tail below)"
grep -qE "^CHECKLIST TOTAL" "$OUT/godot.log" || tail -40 "$OUT/godot.log"
exit $CODE
