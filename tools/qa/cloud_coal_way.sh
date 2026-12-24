#!/usr/bin/env bash
# Lane coal-way, one cloud run: do the scripts parse at all, the helper's guide from its texts, the unit tests that read these
# words, the hands-off economy against BASE, the benches, the red proofs of stone and of coal (each in its own copy), the
# pictures. Judge by each part's last line. $1 = tests, $2 = red | coal (only the red proofs of coal) | nored |
# card (coal, without the economy and the benches: a change of words). Needs --fetch-depth 0 for BASE.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-3b9dde85d}
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "IMPORT BAD"; exit 1; }
bad=0
for F in sim/colony.gd sim/industry.gd ui/colony_hud.gd tests/test_coal_way.gd tests/test_ore_way.gd tools/qa/coal_bench.gd tools/qa/coal_way_shots.gd tools/qa/coal_way_town.gd; do
	timeout 120 "$G" --headless --path . --check-only -s "$F" >/tmp/check.log 2>&1
	grep -a -m 4 -A2 "Parse Error" /tmp/check.log && { echo "PARSE BAD $F"; bad=1; }
done
[ $bad = 0 ] || exit 1            # a script that doesn't load leaves every part below waiting for its time limit
echo "PARSE OK"
mkdir -p shots/tests
"$G" --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep GUIDE
cp server/helper/guide/GUIDE.md server/helper/src/guide.js shots/tests/
echo "guide lines that differ from the commit: $(git diff --numstat -- server/helper | wc -l)"
bash tools/qa/cloud_space_tests.sh "$1"

if [ "${2:-red}" != card ]; then
git worktree add -q /tmp/base "$BASE" && bash tools/godot_import.sh "$G" /tmp/base /tmp/imp_base.log || echo "BASE BAD"
cp tests/test_coal_way.gd tests/test_ore_way.gd /tmp/base/tests/
for T in test_coal_way test_ore_way; do         # the new tests on the old code: red is what we want to see here
	(cd /tmp/base && COLONY_TEST_ONLY=$T capped /tmp/red_$T.log 900 "$G" --headless --path . -s tests/run_tests.gd)
	echo "ON BASE $T: $(grep -aE '[0-9]+ passed' /tmp/red_$T.log | tail -1)"
	grep -aE "^FAIL" /tmp/red_$T.log | cut -c1-200
done
for run in head head2 base; do
	D=.
	[ $run = base ] && D=/tmp/base
	capped /tmp/econ_$run.log 900 "$G" --headless --path $D -s tools/econ_sim.gd -- --seeds=1..4 --years=3 --cit --policy=hands_off --quiet
	echo "== econ $run"
	grep -aE "^seed=[0-9]+ years|^OK|^FAIL|SCRIPT ERROR|Parse Error" /tmp/econ_$run.log | cut -c1-260
	grep -aE "^seed=[0-9]+ years" /tmp/econ_$run.log | awk '{print $1, $NF}' >/tmp/econ_$run.hash
done
ok=1
for run in head head2 base; do
	[ "$(grep -acE '^seed=.* invariant_fail=0 ' /tmp/econ_$run.log)" = 4 ] && grep -aq '^OK 4 seeds' /tmp/econ_$run.log || ok=0
done
cmp -s /tmp/econ_head.hash /tmp/econ_head2.hash || ok=0
echo "ECON GATE $([ $ok = 1 ] && echo OK || echo BAD), hashes $(cmp -s /tmp/econ_head.hash /tmp/econ_base.hash && echo as on || echo DIFFER from) BASE"

bash tools/qa/cloud_coal_bench.sh
for i in 1 2 3; do         # BASE's own bench on this same runner: is a slow row the machine or this lane?
	(cd /tmp/base && capped /tmp/cb_base_$i.log 900 "$G" --headless --path . -s tools/qa/coal_bench.gd)
	grep -aE "^CB |SCRIPT ERROR|Parse Error" /tmp/cb_base_$i.log | sed 's/^/BASE /'
done
bash tools/qa/cloud_rock_bench.sh | tail -4
fi
bash tools/qa/cloud_coal_way_shots.sh
if [ "${2:-red}" != nored ]; then
	rm -rf /tmp/two
	cp -r . /tmp/two
	[ "${2:-red}" = red ] && (cd /tmp/two && HOME=/tmp/two_home XDG_DATA_HOME=/tmp/two_home/share python3 tools/stone_findings.py "$G" test_stone_dry 2>&1 | stdbuf -oL cut -c1-420 | sed -u 's/^/stone /') &
	rm -rf /tmp/three
	cp -r . /tmp/three
	(cd /tmp/three && HOME=/tmp/three_home XDG_DATA_HOME=/tmp/three_home/share python3 tools/stone_findings.py "$G" test_ore_way 2>&1 | stdbuf -oL cut -c1-420 | sed -u 's/^/ore /') &
	python3 tools/stone_findings.py "$G" test_coal_way 2>&1 | stdbuf -oL cut -c1-420
	wait
fi
echo "COAL WAY RUN ENDED"
