#!/usr/bin/env bash
# Lane space2: tools/qa/no_colony_qa.gd at both sizes. PARTS="visitor visitor0" on this commit; TOWN="town two" on this
# commit and on BASE_SHA, whose pictures must be the same byte for byte (CONTROL=1: base twice, to prove the check).
# cloudtest --committed --display --fetch-depth 0 --timeout 90 --setup "<SGL>" --artifacts "shots/**" -- "BASE_SHA=<sha> bash tools/qa/cloud_no_colony.sh"
# TESTS="a b" also runs those test files first. Judge by the "NC SUMMARY" lines, "NC SAME" and the "N passed" lines.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
mkdir -p "$S/after" "$S/before" "$S/control"
timeout 400 "$G" --headless --path . --import >/dev/null 2>&1
for f in ${TESTS:-}; do
	COLONY_TEST_ONLY=$f timeout 900 "$G" --headless --path . -s tests/run_tests.gd >"$S/$f.log" 2>&1
	echo "== test $f exit $?"
	grep -E -A3 "^(FAIL|SKIP)|SCRIPT ERROR|Parse Error|passed, |script errors|  error x" "$S/$f.log" | cut -c1-260 | head -70
done
run() { # <tree> <dir> <parts>
	for s in 1280x720 1920x1080; do
		for p in $3; do
			timeout 900 xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path "$1" --rendering-driver opengl3 --resolution $s \
				--fixed-fps 30 -s tools/qa/no_colony_qa.gd -- --part=$p --tag=$s --out="$S/$2" >"$S/$2/$p-$s.log" 2>&1
			echo "== $2 $p $s exit $?"
			grep -E "^NC SUMMARY|^NC NIGHT|Parse Error|Failed to load" "$S/$2/$p-$s.log" | cut -c1-300 | head
			grep -E "^NC ERR" "$S/$2/$p-$s.log" | sort | uniq -c | sort -rn | cut -c1-260 | head -40
			[ "$s" = 1280x720 ] && grep -E "^NC TEXT" "$S/$2/$p-$s.log" | cut -c1-900
		done
	done
}
same() { # <dir a> <dir b>
	local n=0 bad=0
	for f in "$S/$1"/*.png; do
		n=$((n + 1))
		cmp -s "$f" "$S/$2/$(basename "$f")" || { bad=$((bad + 1)); echo "NC DIFF $1/$2 $(basename "$f")"; }
	done
	echo "NC SAME $1 against $2: $((n - bad)) of $n pictures the same"
}
[ -n "${PARTS-visitor visitor0}" ] && run "$PWD" after "${PARTS-visitor visitor0}"
if [ -n "${TOWN-town two}" ]; then
	mkdir -p "$S/town"
	run "$PWD" town "${TOWN-town two}" | grep -v "NC TEXT"
	rm -rf ../base_tree
	git worktree add -q ../base_tree "$BASE_SHA" || { echo "NC base checkout failed"; exit 1; }
	cp tools/qa/no_colony_qa.gd ../base_tree/tools/qa/
	timeout 400 "$G" --headless --path ../base_tree --import >/dev/null 2>&1
	run "$PWD/../base_tree" before "${TOWN-town two}" | grep -v "NC TEXT"
	same town before
	[ -n "${CONTROL:-}" ] && { run "$PWD/../base_tree" control "${TOWN-town two}" | grep -v "NC TEXT"; same before control; }
fi
exit 0
