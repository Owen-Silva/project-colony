#!/usr/bin/env bash
# Q2-lite screenshots on cloud (cloudtest, Linux + xvfb + llvmpipe, opengl3, windowed so the pictures are real; FPS
# there means nothing). Runs tools/qa/screens.gd for one WORLD (s1 | s3 | sandbox) at RES (comma list, default all
# three sizes, resized in-process). Shots, screens.json, screens.log and the full Godot log land in
# qa_out/screens_<WORLD>/; prints every SHOTLOG / MISSING / S3 / NOTE / SCRIPT ERROR line and the SCREENS summary.
#
# One job per world (run them in parallel):
# cloudtest --display --timeout 20 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "WORLD=s1 bash tools/qa/cloud_screens.sh"
# The stage 3 world (WORLD=s3) fast-forwards with the S3Player first: use --timeout 45 (S3REAL caps that part, s).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
WORLD="${WORLD:-s1}"
RES="${RES:-1280x720,1366x768,1920x1080}"
S3REAL="${S3REAL:-1200}"
CAP="${CAP:-}"
OUT=qa_out/screens_$WORLD
mkdir -p "$OUT"
FIRST="${RES%%,*}"
if [ -z "$CAP" ]; then
	CAP=900
	[ "$WORLD" = "s3" ] && CAP=$((S3REAL + 1000))
fi

echo "== import"
timeout 300 $G --headless --path . --import >/dev/null 2>&1 || echo "(import exited $?)"

# Our own X screen big enough for 1920x1080 (cloudtest's xvfb-run default screen can be smaller).
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1920x1200x24")
fi

echo "== screens WORLD=$WORLD RES=$RES cap=${CAP}s s3real=${S3REAL}s"
timeout $((CAP + 120)) "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution "$FIRST" \
	-s tools/qa/screens.gd -- --world="$WORLD" --out="$OUT" --res="$RES" --cap="$CAP" --s3real="$S3REAL" > "$OUT/godot.log" 2>&1
CODE=$?
echo "== exit $CODE"
echo "== files: $(ls "$OUT" | grep -c png) png in $OUT"
grep -E "^(SHOTLOG|MISSING|S3 |NOTE|WORLD|FAMILIES|CURSOR)|SCRIPT ERROR|^ERROR|^   at: " "$OUT/godot.log" | grep -vE "^   at: .*(drivers|servers|platform|core)/" | head -300
echo "== summary"
grep -E "^SCREENS " "$OUT/godot.log" || { echo "SCREENS missing: the run died early"; tail -40 "$OUT/godot.log"; }
exit $CODE
