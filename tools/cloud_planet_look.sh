#!/usr/bin/env bash
# Lane planet-look, one cloud run (Linux, xvfb, llvmpipe): its tests plus the ones beside them, then the pictures.
#   cloudtest --committed --display --timeout 60 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_planet_look.sh"
# env: PL_TESTS (names, comma separated; "none" = skip)  PL_RES (1280x720,1920x1080; "none" = skip)  PL_ONLY (planets)
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
TESTS=${PL_TESTS:-planet_look,bioint_bake,biomes_view,biomeview_map,bio_flash,sun_view,night_tiles}
if [ "$TESTS" != none ]; then
	for x in ${TESTS//,/ }; do
		COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$x timeout 900 "$G" --headless --path . -s tests/run_tests.gd > shots/t_$x.txt 2>&1
		echo "== $x"; grep -E "FAIL|SCRIPT ERROR|Parse Error|PLANETLOOK" shots/t_$x.txt | head -30; tail -2 shots/t_$x.txt
	done
fi
timeout 600 "$G" --headless --path . -s tools/planet_water_list.gd 2>&1 | grep -E "PLANETWATER|SCRIPT ERROR|Parse Error"
RES=${PL_RES:-1280x720,1920x1080}
[ "$RES" = none ] || for r in ${RES//,/ }; do
	timeout 1200 "$G" --path . --resolution "$r" --rendering-driver opengl3 -s tools/planet_look_shots.gd -- \
		--no-title --out="$PWD/shots" --tag="${r#*x}" --only="${PL_ONLY:-}" 2>&1 | grep -E "PLANETSHOT|SCRIPT ERROR|Parse Error|at: " | head -120
done
