#!/usr/bin/env bash
# UI extra QA on cloud (lane qa-ui-1210): runs tools/qa/ui_extra.gd twice in ONE job so the second run is a real
# process restart on the same user:// (settings.cfg, ui_prefs.cfg, worlds): --phase=set, then --phase=verify.
# Logs, uix_<phase>.json and shots land in qa_out/uix/<phase>/. Judge by the two "UIX TOTAL" lines.
#
# cloudtest --committed --display --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "bash tools/qa/cloud_ui_extra.sh"
#
# PHASES="set" runs one phase; ONLY=a,b runs only those sections (names in ui_extra.gd _run_*).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
OUT=qa_out/uix
PHASES="${PHASES:-set verify}"
ONLY="${ONLY:-}"
mkdir -p "$OUT"

echo "== import"
timeout 300 $G --headless --path . --import >/dev/null 2>&1 || echo "(import exited $?)"

RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi

CODE=0
for P in $PHASES; do
	if [ "$P" = set ]; then CAP="${CAP_SET:-900}"; else CAP="${CAP_VERIFY:-1500}"; fi
	mkdir -p "$OUT/$P"
	echo "== phase $P cap ${CAP}s"
	timeout $((CAP + 120)) "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/ui_extra.gd -- --phase="$P" --out="$OUT/$P" --cap="$CAP" --only="$ONLY" > "$OUT/$P/godot.log" 2>&1
	C=$?
	echo "== phase $P exit $C, $(ls "$OUT/$P" | grep -c png) png"
	[ $C -ne 0 ] && CODE=$C
	grep -E "^UIX |^SECTION |SCRIPT ERROR|^   at: " "$OUT/$P/godot.log" | grep -vE "^   at: .*(drivers|servers|platform|core)/" | head -600
	echo "== $P FAIL lines"
	grep -E "^UIX FAIL" "$OUT/$P/godot.log" || echo "(none)"
	if ! grep -qE "^UIX TOTAL" "$OUT/$P/godot.log"; then
		echo "UIX TOTAL missing for $P: the run died early (tail below)"
		tail -40 "$OUT/$P/godot.log"
	fi
done
echo "== summary"
for P in $PHASES; do
	echo "$P: $(grep -E "^UIX TOTAL" "$OUT/$P/godot.log" || echo missing)"
done
exit $CODE
