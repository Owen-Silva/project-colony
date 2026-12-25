#!/usr/bin/env bash
# A press on the planet button, part by part: tools/qa/planet_switch_probe.gd (cloudtest --display). SWP lines are the answer.
# SWP_GEN=1: home is an old world (its ground is never baked, as in space_flight_qa.gd); a new game has 2.
# With a commit as argument the same probe also runs on that older tree, on the same machine, old new new old.
# Judge by "FLYQA GATE OK|BAD" of each run and the closing "SWP GATE OK|BAD".
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
R=${FLY_RES:-1920x1080}
NEW=$PWD
OLD=${1:-}
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 $G --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | head -40
grep -q "PARSE GATE OK" parse.log || { echo "SWP GATE BAD (a script does not load)"; exit 1; }
bad=0
one() {   # <name> <tree>
	mkdir -p "$NEW/shots/$1"
	echo "== $1 $R"
	( cd "$2" && timeout -k 20 1000 "$G" --path . --resolution "$R" --rendering-driver opengl3 -s tools/qa/planet_switch_probe.gd \
		--no-title --seed=${SWP_SEED:-20261} --worldgen=${SWP_GEN:-2} -- --out="$NEW/shots/$1" ) > "swp_$1.log" 2>&1
	echo "exit $?"
	cp "swp_$1.log" "shots/$1/"
	if [ -n "$OLD" ]; then
		grep -aE "SWP (SUM|HASH|quiet|weight|piece)|FLYQA (FAIL|summary|GATE)|SCRIPT ERROR|Parse Error|Error calling method" "swp_$1.log" | sed "s/^/$1: /"
	else
		grep -aE "SWP|FLYQA|SCRIPT ERROR|Parse Error|Error calling method" "swp_$1.log"
	fi
	grep -a "ERROR:" "swp_$1.log" | sort | uniq -c | sort -rn | head -10
	grep -q "FLYQA GATE OK" "swp_$1.log" || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling method" "swp_$1.log" && bad=1
}
if [ -n "$OLD" ]; then
	git worktree add -f --detach ../swp_old "$OLD" > /dev/null || { echo "SWP GATE BAD (no old tree)"; exit 1; }
	cp tools/qa/planet_switch_probe.gd tools/qa/space_flight_qa.gd tools/qa/frame_rec.gd tools/qa/space_rig.gd ../swp_old/tools/qa/
	( cd ../swp_old && bash tools/godot_import.sh "$G" . ) || exit 1
	one old1 ../swp_old; one new1 .; one new2 .; one old2 ../swp_old
else
	one now .
fi
echo "SWP GATE $([ $bad = 0 ] && echo OK || echo BAD)"
