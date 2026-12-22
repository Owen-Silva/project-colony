#!/usr/bin/env bash
# Lane v023-j1, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/transport_qa.gd drives the Build dock's
# Dock row, the Port row, the Boat lines and Board windows through their real controls at each resolution (desktop
# 1280x720 + 1920x1080, phone 393x852 + 320x568), shots into shots/. Prints the TRANSPORTQA rows and SUMMARY lines;
# "TRANSPORTQA GATE OK" at the end only when every resolution summarised with fail=0 errors=0, else
# "TRANSPORTQA GATE FAIL <res list>".
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_transport.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
echo "== import: $(grep -c "SCRIPT ERROR" import.log) script errors"
grep -A2 -E "SCRIPT ERROR|Parse Error" import.log | head -40
# Parse each new or touched script alone so a nested parse error shows its own file:line (a dependent only says
# "Could not preload").
for F in ui/contract.gd ui/build_dock.gd ui/automation_panel.gd ui/transport/lines_panel.gd ui/transport/board_panel.gd ui/colony_hud.gd ui/survival_hud.gd tools/qa/transport_qa.gd; do
	echo "== check $F"
	timeout 120 $G --headless --path . --check-only -s $F 2>&1 | grep -A2 -E "SCRIPT ERROR|Parse Error|ERROR" | head -24
done
mkdir -p shots
bad=""
for R in ${TRANSPORT_RES:-1280x720 1920x1080 393x852 320x568}; do
	echo "== $R transportqa"
	timeout ${TRANSPORT_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/transport_qa.gd --no-title \
		-- --out=shots --tag=$R > transportqa_$R.log 2>&1
	echo "exit $?"
	grep -E "TRANSPORTQA|SCRIPT ERROR|Parse Error|ERROR:" transportqa_$R.log | grep -v "^TRANSPORTQA SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" transportqa_$R.log | head -40
	if ! grep -q "TRANSPORTQA SUMMARY pass=[0-9]* fail=0 shots=[0-9]* errors=0 res=$R" transportqa_$R.log; then bad="$bad $R"; fi
done
ls shots | head -200
[ -z "$bad" ] && echo "TRANSPORTQA GATE OK" || echo "TRANSPORTQA GATE FAIL$bad"
