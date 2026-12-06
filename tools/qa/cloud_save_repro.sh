#!/usr/bin/env bash
# QA C2-1 repro on cloud (cloudtest, Linux + xvfb + llvmpipe, windowed): the real-input checklist sections that ran
# in QA run 2's r1280b before the failure (hud ... options) and then sandbox_title (Esc > Save & Quit, the world list, Rename,
# Play Selected World), RUNS times in a row, each in a fresh user dir. Copies every save the run left (the
# checklist's save_evidence_* copies of world.json / world.prev.json / meta.json, plus the worlds folder) to
# qa_out/save_repro/run<N>/ and prints the save / load lines and the Play Selected World check of every run.
# LEFTOVER=1 first leaves a "QA check s7" world (tick-0 creation save) in the worlds folder, as the killed r1920 run
# did before r1280b in QA run 2: the cause of C2-1 (the checklist picked that world by name, not its own).
#
# cloudtest --committed --display --timeout 40 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "RUNS=3 bash tools/qa/cloud_save_repro.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
RUNS="${RUNS:-3}"
ONLY="${ONLY:-hud,mouse_actions,orders,waypoints,map_extra,options,sandbox_title}"   # r1280b sections up to the world list
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
mkdir -p qa_out/save_repro

echo "== import"
timeout 300 $G --headless --path . --import >/dev/null 2>&1 || echo "(import exited $?)"
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi

FAILS=0
for i in $(seq 1 "$RUNS"); do
	OUT="qa_out/save_repro/run$i"
	mkdir -p "$OUT"
	rm -rf "$UD/worlds"
	if [ "${LEFTOVER:-0}" = "1" ]; then
		# The QA run 2 state: a killed run (r1920) had left its "QA check s7" world (creation save, tick 0) behind.
		timeout 120 $G --headless --path . -s tools/qa/make_leftover_world.gd 2>&1 | grep -E "^LEFTOVER|SCRIPT ERROR"
	fi
	echo "== run $i (only=$ONLY)"
	timeout 900 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/checklist.gd -- --late --out="$OUT" --res=1280x720 --seed=7 --cap=600 --only="$ONLY" > "$OUT/godot.log" 2>&1
	echo "   exit $?"
	[ -d "$UD/worlds" ] && cp -r "$UD/worlds" "$OUT/worlds_after" 2>/dev/null
	grep -E "^CHECK (PASS|FAIL).*(Save & Quit|Play Selected World|world list|readable world|grazer|box select|selected colonist)" "$OUT/godot.log" | cut -c1-400
	grep -iE "SCRIPT ERROR|autosave failed|load failed|save failed|cannot (keep|move|write)" "$OUT/godot.log" | head -20
	grep -E "^CHECKLIST " "$OUT/godot.log" || { echo "CHECKLIST missing"; tail -30 "$OUT/godot.log"; }
	if grep -qE "^CHECK FAIL.*(Play Selected World loads|readable world.json)" "$OUT/godot.log"; then
		FAILS=$((FAILS + 1))
		echo "   C2-1 REPRODUCED in run $i"
	fi
done
echo "SAVE REPRO: $FAILS of $RUNS runs lost the quit save"
