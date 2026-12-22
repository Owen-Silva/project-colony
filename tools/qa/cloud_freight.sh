#!/usr/bin/env bash
# Lane v023-freightui, cloud (cloudtest --display, Linux + xvfb + llvmpipe): tools/qa/freight_shots.gd opens the Freight
# page (and freight's Prices row) in the running game at desktop 1280x720 + 1920x1080 and phone 393x852 + 320x568, empty
# and with a carrier; shots into shots/. Prints the FREIGHTQA rows and SUMMARY lines; "FREIGHTQA GATE OK" at the end only
# when every resolution summarised with fail=0 errors=0, else "FREIGHTQA GATE FAIL <res list>".
# v023-freight4: + tools/qa/freight_crew_shots.gd (res=crew, 1280x720) and the crew/founding tests.
# cloudtest --committed --display --timeout 40 --artifacts "shots/*.png" --setup "<SGL>" -- "bash tools/qa/cloud_freight.sh"
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . import_fq.log || exit 1
echo "== import: $(grep -c "SCRIPT ERROR" import_fq.log) script errors"
grep -A2 -E "SCRIPT ERROR|Parse Error" import_fq.log | head -40
for F in ui/econ/page_freight.gd ui/econ/page_prices.gd tools/econ_ui_fake.gd tools/qa/govqa.gd tools/qa/freight_shots.gd \
		tools/qa/freight_crew_shots.gd ui/transport/lines_panel.gd; do
	echo "== check $F"
	timeout 120 $G --headless --path . --check-only -s $F 2>&1 | grep -A2 -E "SCRIPT ERROR|Parse Error|ERROR" | head -24
done
for T in test_econ_ui test_freight_market test_freight_crew test_freight_founding test_v023_wording; do
	echo "== test $T"
	COLONY_TEST_ONLY=$T COLONY_TEST_LOCK=0 timeout 900 $G --headless --path . -s tests/run_tests.gd > t_$T.log 2>&1
	grep -E "^FAIL|SCRIPT ERROR|Parse Error" t_$T.log | head -30
	tail -3 t_$T.log
done
mkdir -p shots
bad=""
for R in ${FREIGHT_RES:-1280x720 1920x1080 393x852 320x568}; do
	echo "== $R freight"
	timeout ${FREIGHT_TIMEOUT_S:-900} $G --path . --resolution $R --rendering-driver opengl3 -s tools/qa/freight_shots.gd --no-title \
		-- --out=shots --tag=$R > freight_$R.log 2>&1
	echo "exit $?"
	grep -E "FREIGHTQA|SCRIPT ERROR|Parse Error|ERROR:" freight_$R.log | head -60
	grep -A3 -E "SCRIPT ERROR|Parse Error" freight_$R.log | head -40
	if ! grep -q "FREIGHTQA SUMMARY pass=[0-9]* fail=0 shots=[0-9]* errors=0 res=$R" freight_$R.log; then bad="$bad $R"; fi
done
# v023-freight4: a crew job filling (Lines window + jobs board) and a family-founded company (Freight + News), 1280x720
if [ -z "${FREIGHT_NO_CREW:-}" ]; then
	echo "== 1280x720 crew"
	timeout ${FREIGHT_TIMEOUT_S:-900} $G --path . --resolution 1280x720 --rendering-driver opengl3 -s tools/qa/freight_crew_shots.gd \
		-- --out=shots > freight_crew.log 2>&1
	echo "exit $?"
	grep -E "FREIGHTQA|FREIGHTSHOT|SCRIPT ERROR|Parse Error|ERROR:" freight_crew.log | head -60
	grep -A3 -E "SCRIPT ERROR|Parse Error" freight_crew.log | head -40
	if ! grep -q "FREIGHTQA SUMMARY pass=[0-9]* fail=0 shots=6 errors=0 res=crew" freight_crew.log; then bad="$bad crew"; fi
fi
ls shots | head -60
[ -z "$bad" ] && echo "FREIGHTQA GATE OK" || echo "FREIGHTQA GATE FAIL$bad"
