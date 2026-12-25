#!/usr/bin/env bash
# Can a city with building levels 6 and 7 feed, power and supply itself? Measures only (tools/qa/towers_long.gd).
#   DAYS=120 SEEDS="1 2 3" SECS=9000 bash tools/qa/cloud_towers_long.sh
# Per seed side a (levels stop at 5) and side b (6 and 7 open, district painted); BIG="1" = seeds of the started big city, BIGA the same without 6 and 7.
# BIGDAYS = days of the big cities (default DAYS). PARSE = the commit to parse check from (default: every script).
# SECS ends each run by the clock and says how many days it did. Logs in towers_out/.
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/towers_out
mkdir -p "$OUT"
DAYS=${DAYS:-10} SIDES=${SIDES:-a b} SEEDS=${SEEDS-1} BIG=${BIG-1} BIGA=${BIGA-} SECS=${SECS:-3000} EVERY=${EVERY:-5} FAMS=${FAMS:-120} BIGFAMS=${BIGFAMS:-430} BIGDAYS=${BIGDAYS:-${DAYS:-10}}
bash tools/qa/cloud_left_parse.sh "${PARSE:-all}" || { echo "TOWERS BAD parse"; exit 1; }   # imports too
. tools/qa/cloud_capped.sh
one() {
	capped "$OUT/$1_$2.log" $((SECS + 900)) "$G" --headless --path . -s tools/qa/towers_long.gd -- \
		--seed="$1" --side="$2" --families="$3" --days="$4" --secs="$SECS" --every="$EVERY"
}
export -f one capped
export G OUT SECS EVERY
rows=$(for x in $BIG; do echo "$x big $BIGFAMS $BIGDAYS"; done; for x in $BIGA; do echo "$x biga $BIGFAMS $BIGDAYS"; done; for x in $SEEDS; do for s in $SIDES; do echo "$x $s $FAMS $DAYS"; done; done)
echo "$rows" | xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
n=0 ok=0 errs=0
while read -r x side _; do
	log=$OUT/${x}_$side.log
	n=$((n + 1))
	echo "== seed $x side $side"
	grep -aE "^(START|DISTRICT|RAISED|CREW|B|D|P|N|F|Q|C|L|M|W|G|V|Y|T|S|S1|STUCK|RULE|DID|REFUSED|POWER|COAL|END) " "$log" | cut -c1-1800
	bad=$(grep -acE "SCRIPT ERROR|Parse Error|Error calling method" "$log")
	errs=$((errs + bad))
	[ "$bad" = 0 ] || grep -am 6 -A 3 -E "SCRIPT ERROR|Parse Error|Error calling method" "$log" | cut -c1-300
	grep -aE "^END " "$log" | grep -qv " FAIL " && ok=$((ok + 1))
done <<<"$rows"
echo "TOWERS DONE runs=$ok of $n script_errors=$errs"
[ "$ok" = "$n" ] && [ "$errs" = 0 ]
