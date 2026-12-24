#!/usr/bin/env bash
# Lane coal-dry: tools/qa/coal_town.gd in this tree, several players at once. RUNS = "<name>:<seed>:<arguments with +>" ...
#   RUNS="now:2:--days=100+--raise=4+--outpost=1" bash tools/qa/cloud_coal_town.sh
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/town_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "COAL GATE BAD import"; exit 1; }
for r in $RUNS; do
	IFS=: read -r name seed args <<<"$r"
	capped "$OUT/${name}_$seed.log" 9000 "$G" --headless --path . -s tools/qa/coal_town.gd -- --seed="$seed" --wall=8600 ${args//+/ } &
done
wait
bad=0
for r in $RUNS; do
	IFS=: read -r name seed args <<<"$r"
	f=$OUT/${name}_$seed.log
	grep -aE "^(HASH|TOWN3) " "$f" | cut -c1-900 | sed "s/^/$name /"
	grep -am 5 -E "SCRIPT ERROR|Parse Error|Error calling" "$f" && bad=1
	grep -aqE "^TOWN3 .* end=days " "$f" || bad=1
done
echo "COAL GATE $([ $bad = 0 ] && echo OK || echo BAD)"
