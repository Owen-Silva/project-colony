#!/usr/bin/env bash
# Lane space-tidy, cloud only: each new test must FAIL when its own repair is taken out. One repair at a time: break this
# checkout (never commit the result), run the test's file, put the file back. Judge by "TIDY RED PROOFS red=N of N":
# a pair counts only if the test is green on the whole tree and fails on a check of its own, with no script error.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -q "PARSE GATE OK" parse.log || { grep -a -A2 "Parse Error" parse.log | head -20; echo "TIDY RED PROOFS BAD (a script does not load)"; exit 1; }
cat > /tmp/cut.py <<'PY'
import sys
CUTS = {
 "answer_by_words": ("game/main.gd", "(raw in sim.answers or ANSWERS.any(func(a): return raw.begins_with(a)))", "ANSWERS.any(func(a): return raw.begins_with(a))"),
 "flight_no_mark": ("sim/space/flights.gd", "\tif why != \"\":\n\t\trefuse(u, pid, body, why)", "\tif why != \"\":\n\t\ttell(u, pid, body, why)"),
 "orbit_no_mark": ("sim/space/orbit.gd", "\t\tFlights.refuse(u, pid, u.body_of(cmd) if cmd.has(\"body\") or cmd.has(\"pad\") else -1, no)", "\t\tFlights.tell(u, pid, u.body_of(cmd) if cmd.has(\"body\") or cmd.has(\"pad\") else -1, no)"),
 "place_no_way": ("game/drop_search.gd", "\t\tnear = {\"at\": spots[0], \"name\": \"place 1\"} if not spots.is_empty() else {}", "\t\tnear = {}"),
 "nobody_waits": ("game/main.gd", "\tColonyView.SpaceView.settle()\n", ""),
 "fallen_pays_none": ("sim/sim.gd", "\t\tif kp != null:\n\t\t\tvar total: int = old.stock_total()", "\t\tif kp != null and kp.colony != null:\n\t\t\tvar total: int = old.stock_total()"),
}
p, a, b = CUTS[sys.argv[1]]
s = open(p, encoding="utf-8", newline="").read()
assert s.count(a) == 1, (sys.argv[1], p, s.count(a))
open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
PY
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$2 timeout 600 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1_$2.log"; }
errors() { grep -aE -A3 "SCRIPT ERROR|Parse Error" "$1" | cut -c1-300 | head -16; }
mkdir -p shots/red
for f in test_space_tidy test_orbit_view; do
	run whole $f
	echo "whole tree, $f: $(grep -aE '[0-9]+ passed' red_whole_$f.log | tail -1), $(grep -a '^script errors' red_whole_$f.log | tail -1)"
	errors red_whole_$f.log
	grep -a SPACETIDY red_whole_$f.log | cut -c1-300
done
red=0; n=0
while read -r c f t; do
	n=$((n + 1))
	python3 /tmp/cut.py "$c" || { echo "GREEN $t ($c: the cut did not fit)"; continue; }
	run "$c" "$f"
	git checkout -q -- game sim
	L=red_${c}_$f.log
	if grep -aqE "^PASS [a-z0-9_.]*:$t( |\$)" red_whole_$f.log && grep -aqE "^FAIL [a-z0-9_.]*:$t( |\$)" "$L" && grep -aqF ":$t]" "$L" && ! grep -aqE "Parse Error|SCRIPT ERROR" "$L"; then
		red=$((red + 1)); echo "RED   $c -> $t: $(grep -a -m1 -F ":$t]" "$L" | sed -E 's/^ *\[[^]]*\] *//' | cut -c1-220)"
	else
		echo "GREEN $c -> $t"
	fi
	echo "      all red: $(grep -aoE "^FAIL [a-z0-9_.]*:[a-z0-9_]*" "$L" | sed 's/.*://' | tr '\n' ' ') errors=$(grep -acE 'SCRIPT ERROR|Parse Error' "$L")"
	errors "$L"
done <<'LIST'
answer_by_words test_space_tidy scene_test_space_tidy_a_refusal_is_an_answer
flight_no_mark test_space_tidy scene_test_space_tidy_a_refusal_is_an_answer
orbit_no_mark test_space_tidy scene_test_space_tidy_a_refusal_is_an_answer
place_no_way test_orbit_view scene_test_orbit_view_drop_places
nobody_waits test_space_tidy scene_test_space_tidy_closing_waits_for_the_pad_pictures
fallen_pays_none test_space_tidy test_space_tidy_a_fallen_town_pays_soldiers_from_orbit
LIST
for l in red_*.log; do tail -c 200000 "$l" > "shots/red/$l"; done
echo "TIDY RED PROOFS red=$red of $n"
[ "$red" = "$n" ]
