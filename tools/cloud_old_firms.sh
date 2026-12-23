#!/usr/bin/env bash
# Companies of worlds from before building levels (tests/test_old_firm_levels.gd) and the files around them on cloud.
#   cloudtest --committed --fetch-depth 0 --timeout 60 --setup "<Godot 4.7.2, as gates.sh>" -- bash tools/cloud_old_firms.sh [base commit ...]
# FILES="test_a test_b" runs those files instead.
# With base commits it then runs the new file again on each commit's sim/ : there it must fail, and its "new world
# hash" line must be the same as here.
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p of_out
bash tools/godot_import.sh "$G" . of_out/import.log || exit 1
one() { # <test file> <log>
	COLONY_TEST_ONLY=$1 timeout 1200 "$G" --headless --path . -s tests/run_tests.gd > "$2" 2>&1
	echo "== $1: $(grep -E '^[0-9]+ passed' "$2" | tail -1), script errors $(grep -c 'SCRIPT ERROR' "$2"), parse errors $(grep -c 'Parse Error' "$2")"
	grep -E '^ *FAIL|old_firm_levels|SCRIPT ERROR|Parse Error' "$2" | cut -c1-300 | head -40
}
for f in ${FILES:-test_old_firm_levels test_charter_grace test_econ_taper test_econ_levels test_citizens_charter test_oldsave_pubpay test_subsidy_levels test_levels_sim test_freight_market}; do
	one $f of_out/$f.log
done
for base in "$@"; do
	echo "== on the sim of $base"
	git rm -rq --cached sim && rm -rf sim && git checkout -q "$base" -- sim || exit 1
	bash tools/godot_import.sh "$G" . of_out/import_base.log || exit 1
	one test_old_firm_levels "of_out/base_$base.log"
done
exit 0
