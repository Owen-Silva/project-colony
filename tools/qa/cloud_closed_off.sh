#!/usr/bin/env bash
# Lane closed-off in the cloud. bash tools/qa/cloud_closed_off.sh <parts: tests,red,bench,shots> "<tests, commas>"
# First every script of the game must parse. red = rows $ROWS of tools/stone_findings.py; shots needs xvfb (setup SGL) and
# takes $SIZES. Ends "CLOSED OFF RUN ENDED".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
P=$1
want() { case ",$P," in *",$1,"*) return 0;; esac; return 1; }
bash tools/godot_import.sh "$G" . || { echo "CLOSED OFF: import failed"; exit 1; }
git ls-files 'sim/*.gd' 'ui/*.gd' 'game/*.gd' 'tests/test_closed_off.gd' 'tests/test_integ4.gd' 'tools/qa/shut_in_bench.gd' 'tools/qa/closed_off_shots.gd' 'tools/qa/fsint_ui_qa.gd' >/tmp/files
xargs -P 4 -I{} sh -c 'timeout 60 "$0" --headless --path . --check-only -s "{}" 2>&1 | grep -a -m 3 -A1 "Parse Error" | sed "s|^|PARSE BAD {}: |"' "$G" </tmp/files >/tmp/parse.log
head -40 /tmp/parse.log
[ ! -s /tmp/parse.log ] || { echo "CLOSED OFF: a script does not parse"; exit 1; }
echo "PARSE OK, $(wc -l </tmp/files) files"
want tests && bash tools/qa/cloud_space_tests.sh "$2"
want tests && grep -ahE "^  \[(woodcutter|storage|mine|shelter)\]" shots/tests/test_closed_off.log | cut -c1-600
if want red; then
	for i in 0 1 2 3; do              # one copy of the game for each core, the rows dealt out over them
		rows=$(echo $ROWS | tr ' ' '\n' | awk "NR % 4 == $i" | tr '\n' ' ')
		[ -n "$rows" ] || continue
		rm -rf "/tmp/red_$i" && cp -r . "/tmp/red_$i"
		(cd "/tmp/red_$i" && ROWS="$rows" HOME=/tmp/home_$i XDG_DATA_HOME=/tmp/home_$i/share python3 -u tools/stone_findings.py "$G" 2>&1 | stdbuf -oL cut -c1-420) &
	done
	wait
fi
if want bench; then
	for i in 1 2; do timeout 900 "$G" --headless --path . -s tools/qa/shut_in_bench.gd 2>&1 | grep -aE "SHUT BENCH|ERROR"; done
fi
if want shots; then
	bad=0
	for s in ${SIZES:-1920x1080 1280x720 844x390 393x852 320x568}; do
		mkdir -p "shots/$s"
		capped "shots/$s/run.log" 600 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution "$s" \
			-s tools/qa/closed_off_shots.gd --no-title --seed=1 -- "--size=$s" "--out=shots/$s"
		grep -aE "^CO " "shots/$s/run.log" | cut -c1-400
		grep -am 5 -A3 -E "SCRIPT ERROR|Parse Error|Error calling method" "shots/$s/run.log" && bad=1
		[ "$(grep -ac "^CO SEEN true" "shots/$s/run.log")" = 3 ] || bad=1
	done
	echo "CLOSED OFF SHOTS $([ $bad = 0 ] && echo OK || echo BAD)"
fi
echo "CLOSED OFF RUN ENDED"
