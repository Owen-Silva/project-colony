#!/usr/bin/env bash
# Lane store-fix, finding 7: tools/perf/market_close_bench.gd on this tree and on an older one, by turns on one machine.
#   BEFORE=<commit> bash tools/perf/cloud_market_close.sh     (artifacts: mcb_out/**)
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BEFORE=${BEFORE:-0d433d5160e904a4b5f6568438e65d59688c0372}
OUT=$PWD/mcb_out
mkdir -p "$OUT"
URL=${REPO_URL:-https://github.com/Owen-Silva/project-colony}
rm -rf ../mcb_before; git init -q ../mcb_before
git -C ../mcb_before fetch -q --depth 1 "$URL" "$BEFORE" && git -C ../mcb_before checkout -q FETCH_HEAD || { echo "MCB BAD no older tree"; exit 1; }
mkdir -p ../mcb_before/tools/perf; cp tools/perf/market_close_bench.gd ../mcb_before/tools/perf/
bash tools/godot_import.sh "$G" . "$OUT/import_after.log" || exit 1
bash tools/godot_import.sh "$G" ../mcb_before "$OUT/import_before.log" || exit 1
for n in 1 2 3; do
	for side in before after; do
		T=.; [ $side = before ] && T=../mcb_before
		echo "== $side $n"
		timeout 900 "$G" --headless --path "$T" -s tools/perf/market_close_bench.gd >"$OUT/$side$n.log" 2>&1
		echo "exit $?"
		grep -E "^MCB" "$OUT/$side$n.log"
	done
done
echo "MCB DONE script errors: $(cat "$OUT"/before*.log "$OUT"/after*.log | grep -cE 'SCRIPT ERROR|Parse Error|Error calling')"
