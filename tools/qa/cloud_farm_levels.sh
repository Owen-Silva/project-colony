#!/usr/bin/env bash
# Lane farm-levels: food per day of a farm at each level.  LVS="1 2 3 4 5" SEEDS="1 2" ARGS="--days=5" bash tools/qa/cloud_farm_levels.sh
# Four at a time; each result is printed as it comes. Judge by the FARM lines and "FARM GATE OK|BAD".
set -u
. tools/qa/cloud_capped.sh
export G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p farm_out
one() {
	. tools/qa/cloud_capped.sh
	local f=farm_out/L$1_s$2.log
	capped "$f" 1500 "$G" --headless --path . -s tools/qa/farm_levels.gd -- --lv=$1 --seed=$2 $3
	grep -aE "^FARM|^COMPANY|^NOTE|SCRIPT ERROR|Parse Error|Error calling" "$f" | cut -c1-400 | head -12
}
export -f one
LVS=${LVS:-1 2 3 4 5}; SEEDS=${SEEDS:-1 2}; export A="${ARGS:---days=5}"
for s in $SEEDS; do for l in $LVS; do echo "$l $s"; done; done | xargs -P 4 -L 1 bash -c 'one "$0" "$1" "$A"'
want=$(( $(echo $LVS | wc -w) * $(echo $SEEDS | wc -w) ))
got=$(cat farm_out/*.log | grep -ac "^FARM L=")
err=$(cat farm_out/*.log | grep -acE "SCRIPT ERROR|Parse Error|Error calling method")
echo "FARM GATE $([ "$got" = "$want" ] && [ "$err" = 0 ] && echo OK || echo BAD) got=$got want=$want errors=$err"
