#!/usr/bin/env bash
# Lane owner-panel: tests/test_owner_panel.gd on this tree and on the base's product code (it must fail there), then the
# test files that pin the owner words. Judge by the "N passed, M failed" line under each "==" heading.
# cloudtest --committed --timeout 40 --setup "<SGL>" -- "bash tools/qa/cloud_owner_tests.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64

export XDG_DATA_HOME=$PWD/.xdg
mkdir -p "$XDG_DATA_HOME"
bash tools/godot_import.sh "$G" . || exit 1
one() {
	echo "== $1 $2"
	COLONY_TEST_ONLY=$2 timeout 900 "$G" --headless --path . -s tests/run_tests.gd > "t_$1_$2.log" 2>&1
	grep -aE "^FAIL|^  \[|^[0-9]+ passed|^script errors|SCRIPT ERROR|Parse Error|^  error x" "t_$1_$2.log" | cut -c1-400 | head -${3:-40}
}
for F in test_owner_panel test_citizen_view test_arms2 test_bldg_crew test_cit_picker test_arms_market_ui \
		test_simfollow_family_keeps test_jobs_ui test_levels test_mp_screens test_owen_recs test_fix_1222 test_ui_left; do
	one tip $F
done
FILES="game/ownership_view.gd game/art/own_marks.gd game/citizen_view.gd ui/bldg_crew.gd ui/colony_hud.gd ui/automation_panel.gd ui/levels_panel.gd"
if git fetch -q --depth 1 origin "${OWNER_BASE_SHA:-6f990b35a383dc6a468a032166f8e52958c180c6}" && git checkout -q FETCH_HEAD -- $FILES; then
	one base test_owner_panel 80
	git checkout -q HEAD -- $FILES
else
	echo "base fetch FAILED"
fi
echo "OWNER TESTS DONE"
