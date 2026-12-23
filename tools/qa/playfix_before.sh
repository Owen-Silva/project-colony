#!/usr/bin/env bash
# Lane playfix-1222: its new tests on the code BEFORE the lane (they must fail there), then on this commit (they pass).
# cloudtest --committed --timeout 60 --setup "<SGL>" -- "bash tools/qa/playfix_before.sh"
set -u
B=${BASE:-28206429a503b3c5b81351b6d14ccb2d502c8cde}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git fetch -q --depth=1 origin "$B" 2>/dev/null
git worktree add -f /tmp/base "$B" >/dev/null 2>&1 || { echo "NO BASE"; exit 1; }
T="test_playfix_1222 test_war_view test_pacts_ui test_diplo_screen"
for t in $T; do cp tests/$t.gd /tmp/base/tests/$t.gd; done
sed -i -e "s/Defs.HERO_RESPAWN_CALM/900/g" /tmp/base/tests/test_playfix_1222.gd     # a constant the old code has no name for
for d in /tmp/base "$PWD"; do
	(cd "$d" && $G --headless --path . --import >/dev/null 2>&1
	for t in $T; do
		echo "== $d $t"
		COLONY_TEST_ONLY=$t timeout 900 $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -vE "^(PASS|ok)|^ *$" | cut -c1-190 | tail -${LINES_MAX:-45}
	done)
done
echo "BEFORE DONE"
