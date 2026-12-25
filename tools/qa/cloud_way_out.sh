#!/usr/bin/env bash
# Lane way-out, one cloud run: do the scripts parse at all, then the parts named in $2 (commas): tests (the files in $1),
# base (the new tests on BASE: red is wanted), bench (rock and coal, HEAD beside BASE on the same machine), econ (the
# hands-off economy: hashes against BASE), red (the red proofs, one copy for each test file). Judge by each part's last
# line and by "WAY OUT RUN ENDED". Needs --fetch-depth 0 for BASE.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-298f8ff0c}
want() { case ",$PARTS," in *",$1,"*) return 0 ;; esac; return 1; }
PARTS=${2:-tests,base,bench,econ,red}
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "IMPORT BAD"; exit 1; }
bad=0
for F in sim/way_ahead.gd sim/colony.gd tests/test_way_cheap.gd tests/test_way_out.gd tests/test_stone_dry.gd tests/test_coal_way.gd tools/qa/rock_bench.gd tools/qa/coal_bench.gd; do
	timeout 120 "$G" --headless --path . --check-only -s "$F" >/tmp/check.log 2>&1
	grep -a -m 4 -A2 "Parse Error" /tmp/check.log && { echo "PARSE BAD $F"; bad=1; }
done
[ $bad = 0 ] || exit 1            # a script that doesn't load leaves every part below waiting for its time limit
echo "PARSE OK"
mkdir -p shots/tests
want tests && bash tools/qa/cloud_space_tests.sh "$1"
if want base || want bench || want econ; then
	git worktree add -q /tmp/base "$BASE" && bash tools/godot_import.sh "$G" /tmp/base /tmp/imp_base.log || echo "BASE BAD"
	cp tools/qa/coal_bench.gd tools/qa/rock_bench.gd /tmp/base/tools/qa/        # the same cases on both trees
fi
if want base; then
	cp tests/test_way_out.gd tests/test_stone_dry.gd tests/test_coal_way.gd /tmp/base/tests/
	for T in test_way_out test_stone_dry; do
		(cd /tmp/base && COLONY_TEST_ONLY=$T capped /tmp/red_$T.log 900 "$G" --headless --path . -s tests/run_tests.gd)
		echo "ON BASE $T: $(grep -aE '[0-9]+ passed' /tmp/red_$T.log | tail -1)"
		grep -aE "^FAIL" /tmp/red_$T.log | cut -c1-200
	done
fi
if want bench; then
	for i in 1 2 3; do
		for D in . /tmp/base; do
			W=HEAD; [ $D = . ] || W=BASE
			for B in rock coal; do
				(cd $D && capped /tmp/bench.log 900 "$G" --headless --path . -s tools/qa/${B}_bench.gd)
				grep -aE "^(RB|CB) |SCRIPT ERROR|Parse Error|Error calling method" /tmp/bench.log | sed "s/^/$W $i /" | tee -a shots/tests/bench.log
			done
		done
	done
	echo "BENCH done: $(grep -acE '(RB|CB) DONE' shots/tests/bench.log) of 12, script errors: $(grep -acE 'SCRIPT ERROR|Parse Error|Error calling' shots/tests/bench.log)"
fi
if want econ; then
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
fi
if want red; then
	for T in ${RED:-test_stone_dry test_coal_way test_ore_way test_way_out test_way_cheap}; do
		rm -rf "/tmp/red_$T"
		cp -r . "/tmp/red_$T"
		(cd "/tmp/red_$T" && HOME=/tmp/home_$T XDG_DATA_HOME=/tmp/home_$T/share python3 tools/stone_findings.py "$G" $T 2>&1 | stdbuf -oL cut -c1-420 | sed -u "s/^/$T /") &
	done
	wait
fi
echo "WAY OUT RUN ENDED"
