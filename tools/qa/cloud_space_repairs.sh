#!/usr/bin/env bash
# SPACE screens, the seven repairs: tools/qa/space_repairs_qa.gd at three sizes (cloudtest); shots into shots/<res>/.
# Judge by "FLYQA GATE OK|BAD" per size and the closing "REPAIRS GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
bad=0
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -aA2 "Parse Error" parse.log | grep -a "at:" | sort | uniq -c | head -30
grep -q "PARSE GATE OK" parse.log || { echo "REPAIRS GATE BAD (a script does not load)"; exit 1; }
[ "${PARSE_ONLY:-0}" = 1 ] && exit 0
for R in ${FLY_RES:-1920x1080 1280x720 1024x768}; do
	mkdir -p shots/$R
	echo "== $R space_repairs_qa"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/space_repairs_qa.gd \
		--no-title -- --out=shots/$R > repairs_$R.log 2>&1
	echo "exit $?"
	cp repairs_$R.log shots/$R/
	grep -aE "FLYQA (FAIL|SKIP|note|summary|GATE)|SCRIPT ERROR|Parse Error" repairs_$R.log
	grep -a "ERROR:" repairs_$R.log | sort | uniq -c | sort -rn | head -20
	grep -q "FLYQA GATE OK" repairs_$R.log || bad=1
	grep -q "SCRIPT ERROR" repairs_$R.log && bad=1
done
echo "REPAIRS GATE $([ $bad = 0 ] && echo OK || echo BAD)"
