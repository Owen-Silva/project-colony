#!/usr/bin/env bash
# Lane civs-b2, cloud (cloudtest --display): tools/qa/diplo_qa.gd drives the Diplomacy desk with real clicks at 1280x720
# and 1920x1080, shots into shots/. "DIPLOQA GATE OK" at the end only when both summarised with fail=0 errors=0.
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/cloud_diplo_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
$G --headless --path . --import > import_dq.log 2>&1
echo "== import: $(grep -c "SCRIPT ERROR" import_dq.log) script errors"
grep -A2 -E "SCRIPT ERROR|Parse Error" import_dq.log | head -40
for F in ui/diplo_screen.gd ui/diplo/deal_form.gd ui/diplo/thread_view.gd ui/diplo/way_finder.gd tools/qa/diplo_qa.gd; do
	echo "== check $F"
	timeout 120 $G --headless --path . --check-only -s $F 2>&1 | grep -A2 -E "SCRIPT ERROR|Parse Error|ERROR" | head -24
done
mkdir -p shots
bad=""
for R in ${DIPLO_RES:-1280x720 1920x1080}; do
	echo "== $R diploqa"
	timeout ${DIPLO_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/diplo_qa.gd --no-title \
		-- --out=shots --tag=$R > diploqa_$R.log 2>&1
	echo "exit $?"
	grep -E "LETTERSQA|SCRIPT ERROR|Parse Error|ERROR:" diploqa_$R.log | grep -v "^LETTERSQA SHOT" | head -300
	grep -A3 -E "SCRIPT ERROR|Parse Error" diploqa_$R.log | head -40
	if ! grep -q "LETTERSQA SUMMARY pass=[0-9]* fail=0 shots=[0-9]* errors=0 res=$R" diploqa_$R.log; then bad="$bad $R"; fi
done
ls shots | head -200
[ -z "$bad" ] && echo "DIPLOQA GATE OK" || echo "DIPLOQA GATE FAIL$bad"
