#!/usr/bin/env bash
# Lane small-5, cloud only (it breaks the tree it runs in): every script parsed, the red proofs of tools/qa/small5_red.txt,
# then two proofs that take out one line. Judge by "LEFT RED PROOFS red=18 of 18" and "S5 LINE PROOFS red=2 of 2".
# "lines" as the first word: only the last two.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only"; exit 1; }
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
if [ "${1:-}" != lines ]; then
bash tools/qa/cloud_left_parse.sh all 2>&1 | tail -15 | tee parse_tail.txt
grep -qE "PARSE CHECK files=[0-9]+ ok=[0-9]+ bad=0" parse_tail.txt || { echo "S5 RED BAD parse"; exit 1; }
bash tools/qa/cloud_left_red.sh tools/qa/small5_red.txt
fi
red=0
line() { # <file> <sed> <test file> <test>
	sed -i "$2" "$1"
	git diff --quiet -- "$1" && echo "S5 the line is not in $1"
	XDG_DATA_HOME="$PWD/home_line_$4" COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$3 timeout 900 "$G" --headless --path . -s tests/run_tests.gd 2>&1 | head -c 20000000 >line.log
	git checkout -q -- sim ui
	if grep -qE "^FAIL [a-z0-9_.]*:$4( |\$)" line.log && ! grep -qE "SCRIPT ERROR|Parse Error" line.log; then
		red=$((red + 1)); echo "RED line $1 -> $4: $(grep -m1 -F ":$4]" line.log | cut -c1-260)"
	else
		echo "GREEN line $1 -> $4"; grep -E "SCRIPT ERROR|Parse Error" line.log | head -3
	fi
}
line sim/econ/government.gd 's/ or not _own_guess(true).is_empty()//' test_reserve_cap test_rescap_auto_again
line ui/news_room.gd 's/^\(\t*\)if h == less:/\1if h == less or h <= 0.0:/' test_news_view scene_test_news_view_closed_with_news_opens_whole
echo "S5 LINE PROOFS red=$red of 2"
