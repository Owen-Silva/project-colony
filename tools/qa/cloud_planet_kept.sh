#!/usr/bin/env bash
# A planet keeps its looks (game/art/biome_bake.gd): the tests named in $1 (commas), then the red proof: test_planet_kept
# against the file as it was at commit $2, and the tests named in $3 (commas) on that whole commit. Needs --fetch-depth 0. Judge by "KEPT GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bad=0
bash tools/qa/cloud_space_tests.sh "$1" | tee tests.txt
grep -q "TESTS GATE OK" tests.txt || bad=1
grep -q "PARSE GATE OK" parse.log || { echo "KEPT GATE BAD (a script does not load)"; exit 1; }
mem() {   # <name>
	timeout 600 "$G" --headless --path . -s tools/qa/looks_mem_probe.gd > "mem_$1.log" 2>&1
	grep -aE "LOOKSMEM|SCRIPT ERROR|Parse Error" "mem_$1.log" | sed "s/^/$1: /" | head -20
	grep -aq "LOOKSMEM DONE" "mem_$1.log" || bad=1
}
grep -ah "held twice" t_test_planet_kept.log
mem new
echo "== red: only the planet on the screen keeps its looks"
git show "$2:game/art/biome_bake.gd" > game/art/biome_bake.gd || bad=1
mem old
COLONY_TEST_ONLY=test_planet_kept timeout 900 "$G" --headless --path . -s tests/run_tests.gd > red.log 2>&1
grep -aE "^FAIL|^  \\[|[0-9]+ passed|SCRIPT ERROR|Parse Error" red.log | cut -c1-300 | head -40
grep -aqE "[1-9][0-9]* failed" red.log || { echo "no red"; bad=1; }
grep -aqE "SCRIPT ERROR|Parse Error" red.log && { echo "red for the wrong reason"; bad=1; }
for w in "are there at once" "painted once" "the one before is kept" "counts as painted" "no cover"; do
	grep -aq "$w" red.log || { echo "no red: $w"; bad=1; }
done
git checkout -q -- game/art/biome_bake.gd
echo "== red: the first picture has only the squares its budget allows"
sed -i 's/^\t_whole = _bake == null and cover == null/\t_whole = false/' game/chunk_renderer.gd
git diff --quiet -- game/chunk_renderer.gd && { echo "nothing taken out"; bad=1; }
COLONY_TEST_ONLY=test_planet_kept timeout 900 "$G" --headless --path . -s tests/run_tests.gd > red2.log 2>&1
grep -aE "^FAIL|^  \\[|[0-9]+ passed|SCRIPT ERROR|Parse Error" red2.log | cut -c1-300 | head -40
grep -aqE "SCRIPT ERROR|Parse Error" red2.log && { echo "red for the wrong reason"; bad=1; }
for w in "no hole in the first picture" "the trees have the bigger budget" "the cover hides it"; do
	grep -aq "$w" red2.log || { echo "no red: $w"; bad=1; }
done
git checkout -q -- game/chunk_renderer.gd
if [ -n "${3:-}" ]; then   # tests (commas) on the whole old commit: what failed there already
	git checkout -q "$2" -- game ui sim net tests || bad=1
	for f in ${3//,/ }; do
		COLONY_TEST_ONLY=$f timeout 900 "$G" --headless --path . -s tests/run_tests.gd > base.log 2>&1
		grep -aE "^FAIL|^  \\[|[0-9]+ passed" base.log | cut -c1-200 | head -14 | sed "s/^/base $f: /"
	done
fi
echo "KEPT GATE $([ $bad = 0 ] && echo OK || echo BAD)"
