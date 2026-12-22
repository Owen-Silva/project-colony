#!/usr/bin/env bash
# works-art: one sheet per works kind (its levels side by side, day and night, 2x) and, with BASE=<sha>, the same
# sheets of that commit in shots/before/. ONLY="a b c" also runs those test files. Everything lands in shots/.
# cloudtest --committed --display --fetch-depth 0 --timeout 40 --artifacts "shots/**" --setup "<SGL>" -- "bash tools/cloud_works_shots.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
FAM=${FAM:-works}
shoot() {   # shoot <project dir> <out dir>
	mkdir -p "$2"
	"$G" --headless --path "$1" --import >/dev/null 2>&1
	"$G" --path "$1" --rendering-driver opengl3 --resolution 1280x720 -s tools/levels_shots.gd -- --out="$2" --fam="$FAM" 2>&1 \
		| grep -E "SHOTS (art|FAIL|wrote)|SCRIPT ERROR|ERROR:|at: " | head -40
}
shoot "$PWD" "$PWD/shots/after"
if [ -n "${BASE:-}" ]; then
	git worktree add -q /tmp/works_base "$BASE" && cp tools/levels_shots.gd /tmp/works_base/tools/ \
		&& shoot /tmp/works_base "$PWD/shots/before" | sed 's/^/[before] /'
fi
for t in ${ONLY:-}; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$t" timeout --signal=KILL 12m "$G" --headless --path . -s tests/run_tests.gd 2>&1 \
		| grep -aE -A3 "[0-9]+ passed, [0-9]+ failed|script errors|^WORKS |FAIL|SCRIPT ERROR|Parse Error" | head -140 | sed "s/^/[$t] /"
done
for t in ${ONLY_BASE:-}; do          # the same test file on BASE's code: is a failure older than this lane?
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="$t" timeout --signal=KILL 12m "$G" --headless --path /tmp/works_base -s tests/run_tests.gd 2>&1 \
		| grep -aE -A3 "[0-9]+ passed, [0-9]+ failed|script errors|FAIL|SCRIPT ERROR|Parse Error" | head -40 | sed "s/^/[before $t] /"
done
echo "WORKS SHOTS done"
