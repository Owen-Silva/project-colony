#!/usr/bin/env bash
# Lane click-1222: tools/qa/click_qa.gd on cloud. The first open of Build mode needs a fresh process, so FIRST (frame
# offsets) starts one per offset; then one run does the rest. Judge by the "CLICKQA SUMMARY" lines.
#
# cloudtest --committed --display --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "bash tools/qa/cloud_click.sh"
#
# FIRST="0 1" ONLY=open,clock,hold,econ RES=1280x720 narrow it.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=qa_out/click
RES="${RES:-1280x720}"
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
RUN=()
command -v xvfb-run >/dev/null 2>&1 && RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
BAD=0
go() {
	local N=$1; shift
	timeout 2400 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution "$RES" -s tools/qa/click_qa.gd -- --out="$OUT" "$@" > "$OUT/$N.log" 2>&1
	echo "== $N exit $?"
	grep -E "CLICKQA|SCRIPT ERROR|Parse Error" "$OUT/$N.log" | cut -c1-330 | head -400
	grep -A3 "SCRIPT ERROR" "$OUT/$N.log" | head -20
	grep -qE "CLICKQA SUMMARY .* missed=0 errors=0" "$OUT/$N.log" || BAD=1
}
for F in ${FIRST-0 1 2 3 5 8}; do
	go "first$F" --only=first --first="$F"
done
[ "${ONLY-open,clock,hold,econ}" != "" ] && go rest --only="${ONLY-open,clock,hold,econ}"
echo "== summary"
grep -hE "CLICKQA (TOTAL|SUMMARY)" "$OUT"/*.log
[ $BAD = 0 ] && echo "CLICK GATE OK" || echo "CLICK GATE BAD"
exit $BAD
