#!/usr/bin/env bash
# Lane v021-govqa, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/govqa.gd drives the Government and
# Economy windows through their real controls at 1280x720 and 1920x1080, shots into shots/. Prints the GOVQA ROW /
# SUMMARY lines; "GOVQA GATE OK|BAD" at the end (BAD = a FAIL row, a script error, or a run that never summarised).
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_govqa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then   # run 3 lost a run to a launch without --display
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
# The window sizes run at the same time, each with its own virtual screen and user:// folder, and are printed in order
# at the end. GOVQA_ONE_BY_ONE=1 = one after the other.
one() { # <resolution> <display number>
	export XDG_DATA_HOME=$PWD/govqa_home_$1
	mkdir -p "$XDG_DATA_HOME"
	local own=()
	command -v xvfb-run >/dev/null 2>&1 && own=(xvfb-run -n "$2" -s "-screen 0 1920x1080x24")
	"${own[@]}" timeout ${GOVQA_TIMEOUT_S:-2000} $G --path . --resolution $1 --rendering-driver opengl3 -s tools/qa/govqa.gd --no-title \
		-- --out=shots --tag=$1 > govqa_$1.log 2>&1
	echo "exit $? after $SECONDS s" > govqa_$1.exit
}
bad=0
n=90
SIZES=${GOVQA_RES:-1280x720 1920x1080}
for R in $SIZES; do
	n=$((n + 1))
	(SECONDS=0; one $R $n) &
	[ -z "${GOVQA_ONE_BY_ONE:-}" ] || wait
done
wait
for R in $SIZES; do
	echo "== $R govqa"
	cat govqa_$R.exit
	grep -E "GOVQA|SCRIPT ERROR|Parse Error|ERROR:" govqa_$R.log | grep -v "^GOVQA SHOT" | head -400
	grep -A3 -E "SCRIPT ERROR|Parse Error" govqa_$R.log | head -40
	if ! grep -q "GOVQA SUMMARY res=$R .*fail=0 .*errors=0" govqa_$R.log; then bad=1; fi
done
ls shots | head -200
[ $bad = 0 ] && echo "GOVQA GATE OK" || echo "GOVQA GATE BAD"
