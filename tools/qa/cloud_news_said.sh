#!/usr/bin/env bash
# Lane news-said, cloud: the test files that touch the HUD's messages and cards, one after the other.
# Judge by the "NEWS UNITS" line and the counts under it (0 script errors). Headless; more files: FILES="a b".
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
: > units.log
bad=0
for f in ${FILES:-test_news_said test_mp_view test_qol test_letters_ui test_mp_ui test_air_ui test_first_hour test_war_view test_ui_left test_civ_desk test_mp_ux}; do
	rm -rf "xdg-$f"
	XDG_DATA_HOME="$PWD/xdg-$f" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$f timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 > one.log
	echo "== $f: $(grep -iE '[0-9]+ (tests|passed|checks)|passed|failed' one.log | tail -1)"
	grep -E "^FAIL|SCRIPT ERROR|Parse Error|Error calling|^ +at: .*res://" one.log | head -40
	grep -E "^ +\[test_" one.log | cut -c1-400 | head -60      # what each failed check said
	cat one.log >> units.log
done
echo "NEWS UNITS fails=$(grep -cE '^FAIL' units.log) script_errors=$(grep -cE 'SCRIPT ERROR|Parse Error|Error calling' units.log)"
