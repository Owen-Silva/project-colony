#!/usr/bin/env bash
# The owner's way to his first rocket, walked with mouse and keys (tools/qa/first_rocket_qa.gd; cloudtest --display), then
# what the start "Developed city" can do about space. Shots into shots/rocket and shots/city.
# Judge by "ROCKET GATE OK|BAD" of each and the closing "FIRST ROCKET OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "FIRST ROCKET BAD (a script does not load)"; exit 1; }
bad=0
one() {   # $1 = name, $2 = seconds, then the script's own arguments
	local n=$1 t=$2
	shift 2
	mkdir -p "shots/$n"
	echo "== $n"
	timeout "$t" $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/first_rocket_qa.gd -- --out="shots/$n" "$@" > "shots/$n/$n.log" 2>&1
	echo "exit $?"
	grep -aE "^ROCKET" "shots/$n/$n.log"
	echo "script errors: $(grep -acE "SCRIPT ERROR|Parse Error|Error calling method" "shots/$n/$n.log")"
	grep -aE "SCRIPT ERROR|Parse Error|Error calling method" "shots/$n/$n.log" | sort | uniq -c | sort -rn | head -10
	grep -a -m1 -A8 "SCRIPT ERROR" "shots/$n/$n.log"
	grep -a "ERROR:" "shots/$n/$n.log" | sort | uniq -c | sort -rn | head -10
	grep -q "ROCKET GATE OK" "shots/$n/$n.log" || bad=1
	grep -qaE "SCRIPT ERROR|Error calling method" "shots/$n/$n.log" && bad=1
}
for w in ${*:-city rocket coal}; do      # rocket = the power plant as the Build list offers it, coal = level 1
	case $w in
		city) one city 400 --city ;;
		rocket) one rocket "${ROCKET_S:-1500}" ;;
		coal) one coal "${ROCKET_S:-1500}" --gen=1 ;;
	esac
done
echo "FIRST ROCKET $([ $bad = 0 ] && echo OK || echo BAD)"
