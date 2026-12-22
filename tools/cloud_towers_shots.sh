#!/usr/bin/env bash
# towers-t2: sheets of every L5-L7 building (tools/towers_shots.gd) in shots/after/, with BASE=<sha> the same of that commit in
# shots/before/; TOWN=1 adds the real downtown (tools/towers_town_shots.gd) in shots/town/; ONLY="a b" runs those test files.
# cloudtest --committed --display --fetch-depth 0 --timeout 60 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_towers_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
shoot() {   # shoot <project dir> <out dir>
	mkdir -p "$2"
	"$G" --headless --path "$1" --import >/dev/null 2>&1
	timeout 900 "$G" --path "$1" --rendering-driver opengl3 --resolution 1280x720 -s tools/towers_shots.gd -- --out="$2" 2>&1 \
		| grep -E "TOWERS|SHOTS (FAIL|wrote)|SCRIPT ERROR|Parse Error|at: " | head -90
}
[ -n "${SHEETS-1}" ] && shoot "$PWD" "$PWD/shots/after"
if [ -n "${BASE:-}" ]; then
	git worktree add -q --detach /tmp/tw_base "$BASE" && cp tools/towers_shots.gd tools/levels_shots.gd /tmp/tw_base/tools/ \
		&& shoot /tmp/tw_base "$PWD/shots/before" | sed 's/^/[before] /'
fi
if [ -n "${TOWN:-}" ]; then
	mkdir -p shots/town
	[ -n "${SHEETS-1}" ] || "$G" --headless --path "$PWD" --import >/dev/null 2>&1
	timeout 1500 "$G" --path . --rendering-driver opengl3 --resolution 1280x720 --fixed-fps 30 -s tools/towers_town_shots.gd -- \
		--out="$PWD/shots/town" --no-title --seed=77 ${TOWN_ARGS:-} 2>&1 | grep -E "WORKSTOWN|SCRIPT ERROR|Parse Error" | cut -c1-1800 | head -20
fi
for t in ${ONLY:-}; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$t" timeout --signal=KILL 12m "$G" --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -aE -A3 "[0-9]+ passed, [0-9]+ failed|script errors|^TOWERS |FAIL|SCRIPT ERROR|Parse Error" | head -140 | sed "s/^/[$t] /"
done
echo "TOWERS SHOTS done"
