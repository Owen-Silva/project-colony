#!/usr/bin/env bash
# Lane space-join-7, cloud only: each new test must FAIL when its own repair is taken out. One repair at a time: break this
# checkout (never commit the result), run the test's file, put the file back. Judge by "PLANETS RED PROOFS red=N of N":
# a pair counts only if the test is green on the whole tree and fails on a check of its own, with no script error.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: this breaks the tree it runs in"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import.log || exit 1
timeout 300 "$G" --headless --path . -s tools/qa/space_parse.gd -- --all > parse.log 2>&1
grep -q "PARSE GATE OK" parse.log || { grep -a -A2 "Parse Error" parse.log | head -20; echo "PLANETS RED PROOFS BAD (a script does not load)"; exit 1; }
cat > /tmp/cut.py <<'PY'
import sys
CUTS = {
 "swim_order": ("sim/sim.gd", "hero_swimming() and not afar.has(_acting):", "hero_swimming():"),
 "swim_words": ("game/me_view.gd", "\tif sim.afar.has(pid):       # (SPACE: his hero is on another planet or aboard: the town takes his orders)\n\t\treturn \"\"\n", ""),
 "leaves_age": ("sim/space/manifest.gd", "\"age\": int(sim.tick) + _ahead(c) - int(a.get(\"born\", int(sim.tick) + _ahead(c)))", "\"age\": int(sim.tick) - int(a.get(\"born\", int(sim.tick)))"),
 "lands_age": ("sim/space/manifest.gd", "a.born = int(sim.tick) + _ahead(c) - int(e.age)", "a.born = int(sim.tick) - int(e.age)"),
 "born_age": ("sim/families.gd", "kid.born = int(c.tick) + rest_left ", "kid.born = int(c.tick) "),
 "wakes_rested": ("sim/space/universe.gd", "\t\t\t\tp.colony.families.wake(p.colony, s._on_the_road(p.colony))", "\t\t\t\tpass"),
 "online_rested": ("sim/sim.gd", "home.families.wake(home, _on_the_road(home))", "pass"),
 "one_look": ("sim/colony.gd", "\t_out_left -= 1\n", "\t_out_left -= 2\n"),
 "weather_stays": ("game/colony_view.gd", "\tambient.live_weather = sim.weather_on ", "\tpass "),
 "biome_stays": ("game/chunk_renderer.gd", "\telif Ambient.view_biome != 0:\n\t\tAmbient.view_biome = 0\n", ""),
}
p, a, b = CUTS[sys.argv[1]]
s = open(p, encoding="utf-8", newline="").read()
assert s.count(a) == 1, (sys.argv[1], p, s.count(a))
open(p, "w", encoding="utf-8", newline="").write(s.replace(a, b))
PY
run() { XDG_DATA_HOME="$PWD/home_$1" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$2 timeout 600 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > "red_$1_$2.log"; }
errors() { grep -aE -A3 "SCRIPT ERROR|Parse Error" "$1" | cut -c1-300 | head -16; }
mkdir -p shots/red
for f in test_planets_rules; do
	run whole $f
	echo "whole tree, $f: $(grep -aE '[0-9]+ passed' red_whole_$f.log | tail -1), $(grep -a '^script errors' red_whole_$f.log | tail -1)"
	errors red_whole_$f.log
	grep -a "^planets " red_whole_$f.log | cut -c1-300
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
swim_order test_planets_rules test_planets_swimming
swim_words test_planets_rules test_planets_swimming
leaves_age test_planets_rules test_planets_ages_in_a_town_that_rests
lands_age test_planets_rules test_planets_ages_in_a_town_that_rests
born_age test_planets_rules test_planets_ages_in_a_town_that_rests
wakes_rested test_planets_rules test_planets_rest_ends_for_a_planet_that_slept
online_rested test_planets_rules test_planets_rest_only_when_he_is_offline
one_look test_planets_rules test_planets_shut_in_people_walk_out
weather_stays test_planets_rules scene_test_planets_weather_of_the_world_i_see
biome_stays test_planets_rules scene_test_planets_weather_of_the_world_i_see
LIST
for l in red_*.log; do tail -c 200000 "$l" > "shots/red/$l"; done
echo "PLANETS RED PROOFS red=$red of $n"
[ "$red" = "$n" ]
