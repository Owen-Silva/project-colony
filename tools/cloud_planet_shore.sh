#!/usr/bin/env bash
# Lane planet-shore, one cloud run (Linux, xvfb, llvmpipe): its tests, the lake sheets, then the real game's pictures.
#   cloudtest --committed --display --timeout 60 --artifacts "shots/**" --setup "<SGL>" -- "PS_TAG=now bash tools/cloud_planet_shore.sh"
# env: PS_TAG  PS_TESTS (names, comma separated; "none" = skip)  PS_SHEET (none = skip)  PS_RES / PS_ONLY (the real game: sizes,
#      planets of planet_shore_shots.gd; none = skip)  PS_MS (none = skip: what the bake costs)
#      PS_OLD (a commit) / PS_OLD_ONLY / PS_OLD_RES: at the end the same game pictures and the bake's cost with that
#      commit's game/ folder
set -u
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
	exec xvfb-run -a -s "-screen 0 1920x1080x24" bash "$0" "$@"
fi
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots
TAG=${PS_TAG:-now}
TESTS=${PS_TESTS:-planet_shore}
if [ "$TESTS" != none ]; then
	for x in ${TESTS//,/ }; do
		COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$x timeout 1500 "$G" --headless --path . -s tests/run_tests.gd > shots/t_$x.txt 2>&1
		echo "== $x"; grep -E "FAIL|SCRIPT ERROR|Parse Error|SHOREMIN" shots/t_$x.txt | head -40; grep -c SHORELOW shots/t_$x.txt; tail -2 shots/t_$x.txt
	done
fi
if [ "${PS_SHEET:-1}" != none ]; then
	timeout 1500 "$G" --path . --resolution 640x360 --rendering-driver opengl3 -s tools/planet_shore_sheet.gd -- \
		--no-title --out="$PWD/shots" --tag="$TAG" > shots/sheet_$TAG.txt 2>&1
	grep -E "SHOREHOME|SHORESHEET|SCRIPT ERROR|Parse Error|at: " shots/sheet_$TAG.txt | head -60
	echo "SHORE lines: $(grep -c '^SHORE ' shots/sheet_$TAG.txt)"
fi
RES=${PS_RES:-none}
shots() {  # <tag> <planets> <sizes>
	[ "$3" = none ] || for r in ${3//,/ }; do
		timeout 1500 "$G" --path . --resolution "$r" --rendering-driver opengl3 -s tools/planet_shore_shots.gd -- \
			--no-title --out="$PWD/shots" --tag="$1_${r#*x}" --only="$2" 2>&1 | grep -E "SHORESHOT|SCRIPT ERROR|Parse Error|at: " | head -120
	done
}
cost() {  # <tag>
	[ "${PS_MS:-none}" = none ] || timeout 900 "$G" --headless --path . -s tools/planet_shore_time.gd -- --no-title --tag="$1" 2>&1 \
		| grep -E "SHOREMS|SCRIPT ERROR|Parse Error|at: " | tee "shots/ms_$1.txt"
}
cost "$TAG"
shots "$TAG" "${PS_ONLY:-}" "$RES"
if [ -n "${PS_OLD:-}" ]; then
	git fetch -q --depth=1 origin "$PS_OLD" && git checkout -q FETCH_HEAD -- game \
		&& echo "OLD game/ is $(git rev-parse --short FETCH_HEAD)" || { echo "OLD game/ not there"; exit 1; }
	cost old
	shots old "${PS_OLD_ONLY:-${PS_ONLY:-}}" "${PS_OLD_RES:-$RES}"
fi
exit 0
