#!/usr/bin/env bash
# Lane births: towns played to after the charter and saved by older builds (OLD, commits or tags), loaded and played on here.
#   OLD="v0.3.0 3e9e43ae6" DAYS=30 bash tools/qa/cloud_births_oldsave.sh     (needs --fetch-depth 0)
# A build from before births_oldsave.gd had no weddings after the charter: here there must be at least one. A later build is asked itself:
# its own town is played on there for the same days, and here there must be at least half as many (none there: none wanted here).
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/town_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import_new.log" || { echo "OLDSAVE GATE BAD import"; exit 1; }
git fetch -q --tags origin
bad=0
for old in ${OLD:-v0.3.0 3e9e43ae6}; do
	d=/tmp/old_$old
	git worktree add -q "$d" "$old" || { echo "OLDSAVE GATE BAD no $old"; exit 1; }
	cp tools/qa/bricks_town.gd "$d/tools/qa/"
	bash tools/godot_import.sh "$G" "$d" "$OUT/import_$old.log" || { echo "OLDSAVE GATE BAD import $old"; exit 1; }
	(
		capped "$OUT/make_$old.log" 5000 "$G" --headless --path "$d" -s tools/qa/bricks_town.gd -- --seed=1 --wall=4800 --days="${DAYS:-30}" --save="/tmp/$old.json"
		least=1
		if git cat-file -e "$old:tools/qa/births_oldsave.gd" 2>/dev/null; then
			cp tools/qa/births_oldsave.gd "$d/tools/qa/"
			capped "$OUT/own_$old.log" 3000 "$G" --headless --path "$d" -s tools/qa/births_oldsave.gd -- --file="/tmp/$old.json" --days=4 --least=0
			own=$(sed -nE 's/^OLDSAVE end OK .*weddings_since=([0-9]+) .*/\1/p' "$OUT/own_$old.log")
			least=$(((${own:-999} + 1) / 2))          # 999: its own build could not play it, so the check is red
		fi
		capped "$OUT/load_$old.log" 3000 "$G" --headless --path . -s tools/qa/births_oldsave.gd -- --file="/tmp/$old.json" --days=4 --least=$least
	) &
done
wait
for old in ${OLD:-v0.3.0 3e9e43ae6}; do
	[ -f "$OUT/own_$old.log" ] && grep -ahE "^OLDSAVE |SCRIPT ERROR|Parse Error" "$OUT/own_$old.log" | cut -c1-300 | sed "s/^/$old in its own build: /"
	grep -ahE "^(HASH|OLDSAVE) " "$OUT/make_$old.log" "$OUT/load_$old.log" | cut -c1-300 | sed "s/^/$old /"
	grep -ahm 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT/make_$old.log" "$OUT/load_$old.log" && bad=1
	grep -aq "^OLDSAVE end OK" "$OUT/load_$old.log" || bad=1
done
echo "OLDSAVE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
