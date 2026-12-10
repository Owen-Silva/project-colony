#!/usr/bin/env bash
# Lane mp-ux: the held-Tab players list (tools/mp_ui_shots.gd --tabhold) at 1280x720, 1366x768 and 2560x1440, one
# window per size (xvfb screen 2560x1600 so 1440p fits), through main's real Tab key path. GUIDE=1 first regenerates
# the helper guide (tools/gen_helper_guide.gd -> server/helper/guide/GUIDE.md + src/guide.js) for the artifacts.
# cloudtest --committed --display --timeout 20 --setup "<SGL>" --artifacts "shots/*.png" -- "bash tools/cloud_tab_hold_shots.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
$G --headless --path . --import >/dev/null 2>&1
if [ "${GUIDE:-0}" = "1" ]; then
	$G --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep -E "GUIDE|SCRIPT ERROR|ERROR" | head -20
fi
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 2560x1600x24")
fi
for r in ${SIZES:-1280x720 1366x768 2560x1440}; do
	timeout 180 "${RUN[@]}" $G --path . --rendering-driver opengl3 --resolution "$r" -s tools/mp_ui_shots.gd -- \
		--phase=game --no-title --seed=${SEED:-11} --tabhold --sizes="$r" --out=shots 2>&1 \
		| grep -E "MP UI|SCRIPT ERROR|ERROR|at: " | head -40
done
ls -la shots
