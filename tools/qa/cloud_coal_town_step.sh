#!/usr/bin/env bash
# Cloud only (needs --fetch-depth 0): the whole step of a big town with its own coal stations, BASE (old) against this tree
# (new), on one machine. First both sides play towers_long's town SEEDS and save it on the days AT; then every saved world is
# loaded and played HOURS on old, new, new, old, one process at a time. The table takes for every step the cheaper of a side's
# two runs. Two equal hashes in "CS DONE" = both sides played the same steps, so only the code differs. Read "CS TABLE"; "CS GATE" = all ran.
set -u
. tools/qa/cloud_capped.sh
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/coal_out
AT=${AT:-20,60} SEEDS=${SEEDS:-1 3} HOURS=${HOURS:-24} SECS=${SECS:-6600}
mkdir -p "$OUT"
bash tools/qa/cloud_left_parse.sh "${PARSE:-${BASE:?}}" || { echo "CS GATE BAD parse"; exit 1; }   # imports too
git worktree add -q /tmp/csbase "$BASE" || { echo "CS GATE BAD no base"; exit 1; }
cp tools/qa/coal_town_step.gd tools/qa/towers_long.gd tools/qa/power_hours.gd /tmp/csbase/tools/qa/
bash tools/godot_import.sh "$G" /tmp/csbase "$OUT/import_old.log" || { echo "CS GATE BAD import"; exit 1; }
dir() { [ "$1" = old ] && echo /tmp/csbase || echo .; }
for s in $SEEDS; do for side in old new; do
	capped "$OUT/make_${side}_$s.log" $((SECS + 300)) "$G" --headless --path "$(dir $side)" -s tools/qa/coal_town_step.gd -- \
		--seed="$s" --side=a --families=120 --days="${AT##*,}" --every=10 --secs="$SECS" --at="$AT" --save="$OUT/w_${side}_$s" &
done; done
wait
grep -aE "^(CS|T|END) " "$OUT"/make_*.log | sed "s|$OUT/||" | cut -c1-330
want=0
for d in $(tr ',' '\n' <<<"$AT" | tac); do for s in $SEEDS; do for by in old new; do
	w=w_${by}_${s}_d$d
	want=$((want + 4))
	[ -s "$OUT/$w.json" ] || { echo "CS NO WORLD $w"; continue; }
	i=0
	for side in old new new old; do
		i=$((i + 1))
		capped "$OUT/${w}_$side$i.log" 900 "$G" --headless --path "$(dir $side)" -s tools/qa/coal_town_step.gd -- \
			--load="$OUT/$w.json" --hours="$HOURS" --out="$OUT/${w}_$side$i.txt"
		grep -aE "^CS " "$OUT/${w}_$side$i.log" | sed "s/^CS /CS $w $side$i /" | cut -c1-900
	done
	python3 tools/qa/coal_town_step.py "$OUT/$w"
done; done; done
errs=$(cat "$OUT"/*.log | grep -acE 'SCRIPT ERROR|Parse Error|Error calling method')
grep -aE -m 3 -A3 "SCRIPT ERROR|Parse Error|Error calling method" "$OUT"/*.log | cut -c1-300 | head -20
n=$(cat "$OUT"/w_*.log | grep -ac '^CS DONE')
rm -f "$OUT"/*.json
echo "CS GATE $([ "$errs" = 0 ] && [ "$n" = "$want" ] && echo OK || echo BAD) errors=$errs done=$n of $want"
