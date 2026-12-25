#!/usr/bin/env bash
# Lane space-test: a save with a ship on its way, made by an older space build, loaded and played on here (ship_oldsave.gd).
# The older build plays its own save too: its rows are printed only to compare, they decide nothing.
#   OLD=cb54776d6 DAYS=2 bash tools/qa/cloud_ship_oldsave.sh     (needs --fetch-depth 0)
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/town_out
OLD=${OLD:-cb54776d6}
d=/tmp/ship_old
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/ship_import_new.log" || { echo "SHIPSAVE GATE BAD import"; exit 1; }
git worktree add -q --detach "$d" "$OLD" || { echo "SHIPSAVE GATE BAD no $OLD"; exit 1; }
cp tools/qa/ship_oldsave.gd "$d/tools/qa/"
bash tools/godot_import.sh "$G" "$d" "$OUT/ship_import_old.log" || { echo "SHIPSAVE GATE BAD import $OLD"; exit 1; }
capped "$OUT/ship_make.log" 600 "$G" --headless --path "$d" -s tools/qa/ship_oldsave.gd -- --make=/tmp/ship.json
capped "$OUT/ship_new.log" 2400 "$G" --headless --path . -s tools/qa/ship_oldsave.gd -- --play=/tmp/ship.json --days="${DAYS:-2}" &
capped "$OUT/ship_old.log" 2400 "$G" --headless --path "$d" -s tools/qa/ship_oldsave.gd -- --play=/tmp/ship.json --days="${DAYS:-2}" &
wait
for w in make new old; do grep -ah "^SHIPSAVE " "$OUT/ship_$w.log" | sed "s/^/$w /"; done
bad=0
grep -ahm 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$OUT/ship_make.log" "$OUT/ship_new.log" && bad=1
grep -aq "^SHIPSAVE end OK" "$OUT/ship_new.log" || bad=1
echo "SHIPSAVE GATE $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
