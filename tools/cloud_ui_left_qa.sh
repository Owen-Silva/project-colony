#!/usr/bin/env bash
# Lane ui-left, cloud (cloudtest --display): tools/qa/ui_left_qa.gd at 1280x720 and 1920x1080 on this tree ("after") and on
# the code of UILEFT_BASE ("before", same script; its rectangle checks fail there). "UILEFT GATE OK" = after is clean.
# cloudtest --committed --display --timeout 60 --artifacts "shots/*.png" --setup "<SGL>" -- "UILEFT_BASE=<sha> bash tools/cloud_ui_left_qa.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots
OUT=$PWD/shots
bad=""
run() {   # run <tree> <before|after>
	(cd "$1" && $G --headless --path . --import > import_ul.log 2>&1; grep -A2 -E "SCRIPT ERROR|Parse Error" import_ul.log | head -20)
	for R in ${UILEFT_RES:-1280x720 1920x1080}; do
		echo "== $2 $R"
		(cd "$1" && timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/ui_left_qa.gd --no-title -- --out="$OUT" --tag=$2_$R > ul_$2_$R.log 2>&1
		grep -E "^UILEFT|SCRIPT ERROR|Parse Error" ul_$2_$R.log | head -120; grep -A3 -E "SCRIPT ERROR|Parse Error" ul_$2_$R.log | head -30)
		[ "$2" = before ] || grep -q "UILEFT SUMMARY .* fail=0 errors=0 " "$1/ul_$2_$R.log" || bad="$bad $R"
	done
}
run . after
if [ -n "${UILEFT_BASE:-}" ]; then
	git fetch -q --depth 1 origin "$UILEFT_BASE" && git worktree add -q -f ../ul_base "$UILEFT_BASE" \
		&& cp tools/qa/ui_left_qa.gd ../ul_base/tools/qa/ && run ../ul_base before || echo "UILEFT no before run"
fi
ls shots
[ -z "$bad" ] && echo "UILEFT GATE OK" || echo "UILEFT GATE FAIL$bad"
