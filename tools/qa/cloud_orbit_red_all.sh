#!/usr/bin/env bash
# Every red rule of the orbit fights and of the space line they stand on, on ONE commit: takes one rule out of the game at a time
# and runs the tests that guard it; each must go red. $1 = what to run:
#   orbit    tools/qa/red_orbit_drops.py, four parts side by side, each in a copy of the tree
#   orbit 1/2  only the first half of it (for a second run beside it)
#   routes   the cargo routes: groups flights, routes and line2, or only those named in $2
#   rest     cargo routes cost and screens (needs cloudtest --display), the space line's repairs, the space screens, one peace
#   peace    one peace alone; before that its tests and those of the desk as they are, green (GREEN= changes the list)
#   names '<rule>' ...  only these rules of red_orbit_drops.py (a part of the name will do); before that their tests as they are, green
# Cloud only. Every script is loaded first and the run stops there on an error. Judge by the last line, "ALL RED OK|BAD <what>".
set -u
WHAT=${1:-orbit}
HALF=${2:-1/1}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" parse.log | sort | uniq -c | sort -rn | head -40
grep -q "PARSE GATE OK" parse.log || { echo "ALL RED BAD $WHAT (a script does not load)"; exit 1; }
mkdir -p shots/redall
bad=0
case "$WHAT" in
	orbit)
		python3 tools/qa/red_orbit_drops.py || { echo "ALL RED BAD orbit (a rule has lost its line)"; exit 1; }
		n=${HALF%/*} of=${HALF#*/}
		for k in 1 2 3 4; do
			d=/tmp/part_$k
			mkdir -p "$d/home" && cp -r "$PWD/." "$d/tree"
			# part k of 4 inside half n of `of`: every (4 * of)-th rule
			( cd "$d/tree" && XDG_DATA_HOME=$d/home PART=$(( (k - 1) * of + n ))/$(( 4 * of )) python3 tools/qa/red_orbit_drops.py "$G" 2>&1 | tee "$OLDPWD/shots/redall/orbit_$k.txt" ) &
		done
		wait
		cat shots/redall/orbit_*.txt | grep -aE "^== .*: NOT RED|^CANNOT"
		echo "orbit: $(cat shots/redall/orbit_*.txt | grep -acE '^== .*: RED ') red, $(cat shots/redall/orbit_*.txt | grep -acE '^== .*: NOT RED') not red, half $HALF"
		[ "$(cat shots/redall/orbit_*.txt | grep -ac '^RED PROOFS OK')" = 4 ] || bad=1
		;;
	routes)
		for g in ${2:-flights routes line2}; do
			bash tools/qa/cloud_space_routes_red.sh $g | tee shots/redall/routes_$g.txt
			grep -aq "^RED GATE OK" shots/redall/routes_$g.txt || bad=1
		done
		;;
	rest)
		bash tools/qa/cloud_space_line3_red.sh | tee shots/redall/line3.txt
		grep -aq "^LINE3 RED GATE OK" shots/redall/line3.txt || bad=1
		bash tools/qa/cloud_space_screens_red.sh | tee shots/redall/screens.txt
		grep -aq "^SCREENS RED GATE OK" shots/redall/screens.txt || bad=1
		bash tools/qa/cloud_one_peace_red.sh | tee shots/redall/peace.txt
		grep -aq "^REDPROOF OK" shots/redall/peace.txt || bad=1
		for g in screens cost; do
			bash tools/qa/cloud_space_routes_red.sh $g | tee shots/redall/routes_$g.txt
			grep -aq "^RED GATE OK" shots/redall/routes_$g.txt || bad=1
		done
		;;
	names|peace)
		[ "$WHAT" = peace ] && GREEN=${GREEN:-test_one_peace test_diplo_screen test_space_apart}
		for f in ${GREEN:-test_one_peace test_orbit test_orbit_joined}; do
			l=shots/redall/green_$f.txt
			COLONY_TEST_ONLY=$f.gd timeout 600 "$G" --headless --path . -s tests/run_tests.gd > "$l" 2>&1
			echo "== as it is, $f: $(grep -aE '[0-9]+ passed' "$l" | tail -1)"
			grep -aE "^  \[|SCRIPT ERROR|Parse Error|Error calling" "$l" | cut -c1-300 | head -20
			grep -aqE "[1-9][0-9]* passed, 0 failed" "$l" || bad=1
			grep -aqE "SCRIPT ERROR|Parse Error|Error calling" "$l" && bad=1
		done
		if [ "$WHAT" = peace ]; then
			bash tools/qa/cloud_one_peace_red.sh | tee shots/redall/peace.txt
			grep -aq "^REDPROOF OK" shots/redall/peace.txt || bad=1
			echo "ALL RED $([ $bad = 0 ] && echo OK || echo BAD) peace"
			exit $bad
		fi
		python3 tools/qa/red_orbit_drops.py "$G" "${@:2}" 2>&1 | tee shots/redall/names.txt
		grep -aq "^RED PROOFS OK" shots/redall/names.txt || bad=1
		;;
	*) echo "ALL RED BAD (no such group: $WHAT)"; exit 1 ;;
esac
echo "ALL RED $([ $bad = 0 ] && echo OK || echo BAD) $WHAT"
exit $bad
