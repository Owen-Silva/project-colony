#!/usr/bin/env bash
# Lane way-words in the cloud. bash tools/qa/cloud_way_words.sh "<tests, commas>" <parts: tests,base,red,bench,econ>
# First every script of the game must parse. tests = the named files on this commit; base = tests/test_way_words.gd on
# commit $BASE (its B1 to B3 and B5 have to FAIL there); red = the rows $ROWS of tools/stone_findings.py; bench = the staff step with 2,000
# people, this commit and $BASE by turns; econ = the econ gate (tools/qa/cloud_way_out.sh econ). Ends "WAY WORDS RUN ENDED".
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
want() { case ",$2," in *",$1,"*) return 0;; esac; return 1; }
P=${2:-tests}
bash tools/godot_import.sh "$G" . || { echo "WAY WORDS: import failed"; exit 1; }
git ls-files 'sim/*.gd' 'ui/*.gd' 'game/*.gd' 'tests/test_way_words.gd' 'tests/test_coal_way.gd' 'tests/test_stone_dry.gd' 'tests/test_way_out.gd' 'tests/test_ore_way.gd' 'tools/qa/*bench.gd' 'tools/qa/space_chain.gd' >/tmp/files
xargs -P 4 -I{} sh -c 'timeout 60 "$0" --headless --path . --check-only -s "{}" 2>&1 | grep -a -m 3 -A1 "Parse Error" | sed "s|^|PARSE BAD {}: |"' "$G" </tmp/files >/tmp/parse.log
cat /tmp/parse.log | head -40
bad=0; [ -s /tmp/parse.log ] && bad=1
[ $bad = 0 ] || { echo "WAY WORDS: a script does not parse"; exit 1; }
echo "PARSE OK, $(wc -l </tmp/files) files"
if want base "$P"; then
	rm -rf /tmp/base && git worktree add -f /tmp/base "$BASE" >/dev/null 2>&1
	cp tests/test_way_words.gd tests/test_coal_way.gd tests/test_stone_dry.gd /tmp/base/tests/
	mkdir -p shots/tests
	(cd /tmp/base && bash tools/godot_import.sh "$G" . >/dev/null 2>&1
	. tools/qa/cloud_capped.sh
	COLONY_TEST_ONLY=test_way_words capped /tmp/base.log 900 "$G" --headless --path . -s tests/run_tests.gd)
	echo "== BASE test_way_words: $(grep -aE '[0-9]+ passed' /tmp/base.log | tail -1)"
	grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[" /tmp/base.log | cut -c1-300 | head -60 | sed 's/^/BASE /'
	cp /tmp/base.log shots/tests/base_way_words.log
fi
want tests "$P" && bash tools/qa/cloud_space_tests.sh "$1"
if want red "$P"; then
	for i in 0 1 2 3; do              # one copy of the game for each core, the rows dealt out over them
		rows=$(echo $ROWS | tr ' ' '\n' | awk "NR % 4 == $i" | tr '\n' ' ')
		[ -n "$rows" ] || continue
		rm -rf "/tmp/red_$i" && cp -r . "/tmp/red_$i"
		(cd "/tmp/red_$i" && ROWS="$rows" HOME=/tmp/home_$i XDG_DATA_HOME=/tmp/home_$i/share python3 -u tools/stone_findings.py "$G" 2>&1 | stdbuf -oL cut -c1-420) &
	done
	wait
fi
if want bench "$P"; then
	[ -d /tmp/base ] || { git worktree add -f /tmp/base "$BASE" >/dev/null 2>&1; (cd /tmp/base && bash "$OLDPWD/tools/godot_import.sh" "$G" . >/dev/null 2>&1); }
	cp tools/qa/staff_bench.gd /tmp/base/tools/qa/
	for i in 1 2 3; do
		(cd /tmp/base && timeout 900 "$G" --headless --path . -s tools/qa/staff_bench.gd 2>&1 | grep -aE "STAFF|ERROR" | sed 's/^/BASE /')
		timeout 900 "$G" --headless --path . -s tools/qa/staff_bench.gd 2>&1 | grep -aE "STAFF|ERROR" | sed 's/^/HEAD /'
	done
fi
want econ "$P" && bash tools/qa/cloud_way_out.sh "" econ
echo "WAY WORDS RUN ENDED"
