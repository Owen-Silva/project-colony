#!/usr/bin/env bash
# The long hands-off test of the space build (tools/space_soak.gd), one process per seed. For cloudtest:
#   bash tools/cloud_space_soak.sh "1 2" 20 [wall seconds per seed]   seeds, days
#   bash tools/cloud_space_soak.sh breaks                             the three broken switches: each must end in BAD
#   SHORT=1 ... = a first look: kinds of event that did not happen are printed but do not fail the gate
# Judge by the last line, "SPACE SOAK GATE OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/soak_out
mkdir -p "$OUT"
bash tools/godot_import.sh "$G" . "$OUT/import.log" || { echo "SPACE SOAK GATE BAD import"; exit 1; }
. tools/qa/cloud_capped.sh
SEEDS=${1:-1}
DAYS=${2:-20}
WALL=${3:-4800}
one() {
	local name=$1
	shift
	capped "$OUT/$name.log" $((WALL + 600)) "$G" --headless --path . -s tools/space_soak.gd -- "$@" --wall="$WALL"
}
export -f one capped
export G OUT WALL
bad=0
errors() {
	grep -aqE "SCRIPT ERROR|Parse Error|Error calling method" "$1" || return 0
	bad=1
	grep -am 2 -A3 -E "SCRIPT ERROR|Parse Error|Error calling method" "$1" | cut -c1-300
	# every place with its count, so that a new one is not buried under a known one
	grep -aA1 -E "SCRIPT ERROR|Parse Error|Error calling method" "$1" | grep -aoE "at: .*" | sort | uniq -c | sort -rn | head -20 | sed 's/^/ERRORS AT /'
}

if [ "$SEEDS" = breaks ]; then
	declare -A want=([cargo]="goods lost on the way" [late]="machine B differs" [forget]="is missing")
	printf '%s\n' cargo late forget | xargs -P "$(nproc)" -I{} bash -c 'one break_{} --seed=1 --days=6 --break={}'
	for b in cargo late forget; do
		log=$OUT/break_$b.log
		echo "== break $b"
		errors "$log"
		grep -aE "^(BREAK|FAIL) " "$log" | cut -c1-500
		last=$(grep -aE "^SPACE SOAK " "$log" | tail -1)
		echo "${last:-MISSING}" | cut -c1-900
		if [[ $last == "SPACE SOAK BAD"*"${want[$b]}"* ]] && grep -aq "^BREAK $b" "$log"; then echo "caught: $b"; else echo "NOT CAUGHT: $b"; bad=1; fi
	done
	echo "SPACE SOAK GATE $([ $bad = 0 ] && echo OK || echo BAD) breaks"
	exit $bad
fi

printf '%s\n' $SEEDS | xargs -P "$(nproc)" -I{} bash -c "one seed_{} --seed={} --days=$DAYS"
zero=""
first=1
for s in $SEEDS; do
	log=$OUT/seed_$s.log
	echo "== seed $s"
	errors "$log"
	grep -aE "^(START|routes|DAY|LEAVE|BACK|LOAD|UNSAVED|JOIN|BAN|RAID|FAIL|NOTE|NOTES|SAID|KINDS|COST) ?" "$log" | cut -c1-420 | head -400
	last=$(grep -aE "^SPACE SOAK " "$log" | tail -1)
	echo "${last:-SPACE SOAK BAD seed=$s no last line}" | cut -c1-1200
	[[ $last == "SPACE SOAK OK "* ]] || bad=1
	z=$(sed -nE 's/.* zero=([a-z_,]+)$/\1/p' <<<"$last" | tr ',' '\n' | sort)
	if [ $first = 1 ]; then zero=$z; first=0; else zero=$(comm -12 <(echo "$zero") <(echo "$z")); fi
done
zero=$(grep -vx none <<<"$zero" | paste -sd, -)
[ -n "$zero" ] && [ "${SHORT:-0}" != 1 ] && bad=1
echo "SPACE SOAK GATE $([ $bad = 0 ] && echo OK || echo BAD) seeds=$(tr ' ' ',' <<<"$SEEDS") days=$DAYS zero=${zero:-none}"
exit $bad
