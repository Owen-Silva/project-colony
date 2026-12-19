#!/usr/bin/env bash
# Lane look-lk3: terrain + water shots (tools/look_lk3_sheet.gd in the real game), BEFORE (<base-ref>) and AFTER (this
# checkout), each into its own folder; the contact sheet is stacked from them afterwards (PIL, off the cloud).
#   bash tools/cloud_look_lk3_sheet.sh <base-ref|->        ("-" = this checkout only)
# Needs a display: cloudtest --committed --display --fetch-depth 0 --timeout 60 --artifacts "artifacts/look_lk3/**" --setup "<SGL>" -- "bash tools/cloud_look_lk3_sheet.sh e4c02c13"
# Env RES (default 1280x720), LK3_ARGS (e.g. "--seeds=18,1 --seeds1=77"). Judge by the "[before]/[after] LK3SHOTS shots: N,
# errors: 0, missing: 0" lines and "SCRIPT ERROR lines: before 0 after 0".
# Env TESTS="test_look_lk3 test_art ..." first runs each COLONY_TEST_ONLY filter of the lane's tests (headless); judge by
# each "[tests <f>] N passed, M failed" line. Env SHOTS=0 skips the shots (tests only).
set -u
BASE_REF=${1:?usage: cloud_look_lk3_sheet.sh <base-ref|->}
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
A=$HERE/artifacts/look_lk3
rm -rf "$A"
mkdir -p "$A/logs"
B=$HERE/../lk3_base
if [ "$BASE_REF" != "-" ]; then
	rm -rf "$B"
	git worktree add -q --detach "$B" "$BASE_REF" >"$A/logs/wt.err" 2>&1 || { echo "LK3 no base tree ($BASE_REF): $(head -2 "$A/logs/wt.err")"; exit 1; }
	cp "$HERE/tools/look_lk3_sheet.gd" "$B/tools/look_lk3_sheet.gd"
	echo "LK3 base $(git -C "$B" log --oneline -1 | cut -c1-80)"
	(cd "$B" && timeout 600 $G --headless --path . --import >/dev/null 2>&1)
fi
echo "LK3 lane $(git -C "$HERE" log --oneline -1 | cut -c1-80)"
(cd "$HERE" && timeout 600 $G --headless --path . --import >/dev/null 2>&1)
for t in ${TESTS:-}; do
	(cd "$HERE" && COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$t timeout 900 $G --headless --path . -s tests/run_tests.gd >"$A/logs/tests_$t.log" 2>&1)
	grep -E "^FAIL|passed,|look-lk3|ratio|SCRIPT ERROR|Parse Error|^ +at: " "$A/logs/tests_$t.log" | head -40 | sed "s/^/[tests $t] /"
done
[ "${SHOTS:-1}" = "0" ] && exit 0
run() {
	local t0=$(date +%s)
	(cd "$1" && timeout 1500 $G --path . --resolution "${RES:-1280x720}" --rendering-driver opengl3 -s tools/look_lk3_sheet.gd \
		-- --no-title --out="$2" ${LK3_ARGS:-} >"$3" 2>&1)
	grep -E "^LK3|SCRIPT ERROR|SHADER ERROR" "$3" | head -150 | sed "s/^/[$4] /"
	echo "[$4] LK3 side done in $(( $(date +%s) - t0 )) s, $(ls "$2" 2>/dev/null | wc -l) files"
}
[ "$BASE_REF" != "-" ] && run "$B" "$A/before" "$A/logs/before.log" before
run "$HERE" "$A/after" "$A/logs/after.log" after
echo "SCRIPT ERROR lines: before $(grep -c 'SCRIPT ERROR' "$A/logs/before.log" 2>/dev/null || echo -) after $(grep -c 'SCRIPT ERROR' "$A/logs/after.log")"
echo "SHADER ERROR lines: after $(grep -c 'SHADER ERROR' "$A/logs/after.log")"
grep -m3 -A3 "SCRIPT ERROR" "$A/logs/after.log" || true
