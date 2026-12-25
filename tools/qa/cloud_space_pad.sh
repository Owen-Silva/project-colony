#!/usr/bin/env bash
# SPACE pad: tools/qa/space_pad_qa.gd at 1280x720 and 1920x1080 (cloudtest --display); shots into shots/<res>/.
# PAD_RES="1280x720 320x568" names other sizes; a window under 960 wide shows only the panel (--panel).
# Judge by "PADQA GATE OK|BAD" per size and the closing "PADS GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
bad=0
for R in ${PAD_RES:-1280x720 1920x1080}; do
	mkdir -p shots/$R
	only=""; [ "${R%x*}" -lt 960 ] && only="--panel"
	echo "== $R space_pad_qa"
	timeout 600 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_pad_qa.gd \
		--no-title -- --out=shots/$R $only > pad_$R.log 2>&1
	echo "exit $?"
	grep -aE "PADQA|SCRIPT ERROR|Parse Error|ERROR:" pad_$R.log | head -90
	grep -q "PADQA GATE OK" pad_$R.log || bad=1
	grep -q "SCRIPT ERROR" pad_$R.log && bad=1
done
echo "PADS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
