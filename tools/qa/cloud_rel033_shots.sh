#!/usr/bin/env bash
# Lane rel-033: tools/qa/rel033_shots.gd at three sizes. Judge by "R33 GATE OK", then look at the pictures.
# First the title pages of v0.3.2 at 320x568 (needs --fetch-depth 0): a button that is off the screen there at the same
# place is KNOWN, any other one fails.
set -u
BASE=298f8ff0c
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
S=$PWD/shots
W=/tmp/r33base
bad=0
mkdir -p "$S/v032"
# run <tree> <size> <log> <args...>   (its own empty user folder, so the world list is the same in every run)
run() {
	local tree=$1 size=$2 log=$3; shift 3
	XDG_DATA_HOME=$(mktemp -d) timeout 900 xvfb-run -a -s "-screen 0 1920x1080x24" "$G" --path "$tree" --resolution "$size" \
		--rendering-driver opengl3 -s tools/qa/rel033_shots.gd -- --tag="$size" "$@" 2>&1 | head -c 20000000 >"$log"
	grep -E -A2 "^R33|SCRIPT ERROR|Parse Error" "$log" | cut -c1-330 | head -120
}
timeout 600 "$G" --headless --path . --import >/dev/null 2>&1
B=$S/v032/r33-320x568.log
if git worktree add -q --detach "$W" "$BASE"; then
	cp tools/qa/rel033_shots.gd tools/qa/qa_lib.gd "$W/tools/qa/"
	timeout 600 "$G" --headless --path "$W" --import >/dev/null 2>&1
	echo "== v0.3.2 $(git -C "$W" rev-parse --short=9 HEAD), title pages"
	run "$W" 320x568 "$B" --title-only --out="$S/v032"
fi
grep -q "^R33 DONE 320x568 fail=0 errors=0" "$B" 2>/dev/null || { echo "R33 BASE BAD"; bad=1; }
for R in 1920x1080 1280x720 320x568; do
	L=$S/r33-$R.log
	K=
	[ $R = 320x568 ] && K=--known=$B
	echo "== $R"
	run . $R "$L" --out="$S" $K
	grep -q "^R33 DONE $R fail=0 errors=0" "$L" || bad=1
	grep -qE "SCRIPT ERROR|Parse Error|Error calling" "$L" && bad=1
done
[ $bad = 0 ] && echo "R33 GATE OK" || echo "R33 GATE BAD"
