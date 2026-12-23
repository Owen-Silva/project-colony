#!/usr/bin/env bash
# Lane alien-art-a: proof that the strange biomes change nothing on Earth, and what they cost (cloudtest, Linux,
# headless). BASE=<sha> (needs --fetch-depth 0) is the tree to compare with.
#   cloudtest --committed --fetch-depth 0 --timeout 30 --setup "<the usual Godot download>" -- "BASE=<sha> bash tools/cloud_alien_proof.sh"
# Judge by "ALIEN EARTH IDENTICAL (n lines)" and "ALIEN COST OK". UNIT=1 first runs the unit tests in ONLY.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/shots/proof
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . || exit 1
if [ -n "${UNIT:-}" ]; then
	for T in ${ONLY:?the test files, space separated}; do   # the runner takes one name (part) at a time
		echo "--- $T"
		COLONY_TEST_ONLY=$T $G --headless --path . -s tests/run_tests.gd 2>&1 | grep -aE "FAIL|[0-9]+ passed, [0-9]+ failed|SCRIPT ERROR|Parse Error|at: |^ +\[" | head -60
	done
fi
$G --headless --path . -s tools/alien_proof.gd -- --cost 2>&1 | grep -aE "ALIEN|SCRIPT ERROR|Parse Error|at: "
if [ -n "${BASE:-}" ]; then
	git worktree add --detach /tmp/alienbase "$BASE" >/dev/null 2>&1 || { echo "ALIEN EARTH cannot check out $BASE"; exit 1; }
	cp tools/alien_proof.gd /tmp/alienbase/tools/
	bash tools/godot_import.sh "$G" /tmp/alienbase || exit 1
	(cd /tmp/alienbase && $G --headless --path . -s tools/alien_proof.gd -- --digests="$OUT/earth_base.txt" 2>&1 | grep -aE "ALIEN|SCRIPT ERROR|Parse Error|at: ")
	$G --headless --path . -s tools/alien_proof.gd -- --digests="$OUT/earth_head.txt" 2>&1 | grep -aE "ALIEN|SCRIPT ERROR|Parse Error|at: "
	N=$(wc -l < "$OUT/earth_base.txt")
	if [ "$N" -gt 1000 ] && cmp -s "$OUT/earth_base.txt" "$OUT/earth_head.txt"; then
		echo "ALIEN EARTH IDENTICAL ($N lines)"
	else
		echo "ALIEN EARTH DIFFERENT"
		diff "$OUT/earth_base.txt" "$OUT/earth_head.txt" | head -20
	fi
	gzip -f "$OUT"/*.txt
fi
