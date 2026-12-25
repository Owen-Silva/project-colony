#!/usr/bin/env bash
# The landing window's frames, part by part: tools/qa/landing_open_probe.gd (cloudtest --display). LANDO lines are the answer.
# Judge by "FLYQA GATE OK|BAD" and the closing "LANDO GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "LANDO GATE BAD (a script does not load)"; exit 1; }
bad=0
for R in ${FLY_RES:-1280x720}; do
	for C in ${LANDO_CASES:---cold --title}; do
	mkdir -p shots/$R$C
	echo "== $R landing_open_probe $C"
	timeout 900 $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/landing_open_probe.gd \
		--no-title ${LANDO_SEED:+--seed=$LANDO_SEED} -- --out=shots/$R$C $C > lando_$R.log 2>&1
	echo "exit $?"
	cp lando_$R.log shots/$R$C/
	grep -aE "LANDO|FLYQA|SCRIPT ERROR|Parse Error" lando_$R.log
	grep -a "ERROR:" lando_$R.log | sort | uniq -c | sort -rn | head -20
	grep -q "FLYQA GATE OK" lando_$R.log || bad=1
	grep -q "SCRIPT ERROR" lando_$R.log && bad=1
	done
done
echo "LANDO GATE $([ $bad = 0 ] && echo OK || echo BAD)"
