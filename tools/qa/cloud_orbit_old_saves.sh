#!/usr/bin/env bash
# Lane orbit-join: a save made by an old version loads here and its game goes on, for every version in BASES (the gate
# "savecarry", more than once). Needs the whole history. Judge by the last line "OLD SAVES OK|BAD".
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "$SH" -- "bash tools/qa/cloud_orbit_old_saves.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASES=${BASES:-"v0.3.0 1bd66aa9c b1413f91d"}       # v0.3.0, v0.3.1, the space version before orbit
git log --oneline -1
bash tools/godot_import.sh "$G" . || exit 1
bad=0
for b in $BASES; do
	d=/tmp/old_$b
	git worktree add -q "$d" "$b" || { echo "OLD SAVES $b: no such version"; bad=1; continue; }
	cp tools/l17_compat.gd "$d/tools/"
	(cd "$d" && timeout 600 "$G" --headless --path . --import >/dev/null 2>&1
		timeout 600 "$G" --headless --path . -s tools/l17_compat.gd -- --mode=save --out=/tmp/$b.json >/tmp/$b.save.log 2>&1)
	timeout 600 "$G" --headless --path . -s tools/l17_bench.gd -- --mode=oldsave --in=/tmp/$b.json >/tmp/$b.load.log 2>&1
	echo "== $b"
	grep -a "^L17SAVE" /tmp/$b.save.log
	grep -a "^L17 oldsave" /tmp/$b.load.log
	e=$(cat /tmp/$b.save.log /tmp/$b.load.log | grep -acE "SCRIPT ERROR|Parse Error|Error calling")
	echo "errors: $e"
	grep -aq "^L17SAVE ok" /tmp/$b.save.log && grep -aq "^L17 oldsave PASS" /tmp/$b.load.log && ! grep -aq "^L17 oldsave.* FAIL" /tmp/$b.load.log && [ "$e" = 0 ] || bad=1
done
echo "OLD SAVES $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
