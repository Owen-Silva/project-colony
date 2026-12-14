#!/usr/bin/env bash
# Lane v023-water (measure only): run tools/water_reach_probe.gd for each gen x start in parallel on a cloud runner.
#   RUNS="2:survival 2:town 1:survival 1:town"  SEEDS=1-40  PLAYERS=4  BUDGET_S=1300
#   EXTRA="--landfix_only=1 --landfix_r=200 --landfix_tests=16 --landfix_plans=120": landing alternative, ports out to R
#   EXTRA="--landfix_only=1 --landfix_r=200 --landfix_tests=16 --landfix_plans=120": the landing alternative with ports out to R
# Summary lines: "WATER SUMMARY ...", "WATER HOMES ...", "WATER DIST ...", "WATER COST ...", "SELFCHECK ...",
# "script errors: N". Full logs in water_out/.
set -u
RUNS=${RUNS:-2:survival 2:town 1:survival 1:town}
SEEDS=${SEEDS:-1-40}
PLAYERS=${PLAYERS:-4}
BUDGET_S=${BUDGET_S:-1300}
OUT=water_out
mkdir -p "$OUT"
GD=../godot_dl
mkdir -p "$GD"
G=$GD/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip \
		|| { echo "godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then unzip -q -o "$GD/g.zip" -d "$GD"; else python3 -m zipfile -e "$GD/g.zip" "$GD"; fi
	chmod +x "$G"
fi
git log --oneline -1 2>/dev/null
nproc 2>/dev/null
GD_MAX_MIN=${GD_MAX_MIN:-40}
gd_run() {   # as tools/cloud_transport_fixture.sh: kill Godot at the first parse error or after GD_MAX_MIN minutes
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}
"$G" --headless --path . --import >"$OUT/import.log" 2>&1
# RUNS entries: gen:start[:seeds[+gen:start:seeds...]] -- "+" chains runs one after another in the same process slot
k=0
for slot in $RUNS; do
	k=$((k + 1))
	(
		for rs in $(echo "$slot" | tr '+' ' '); do   # (IFS=+ here split $EXTRA wrongly in run 3: it reached Godot as one arg)
			gen=$(echo "$rs" | cut -d: -f1)
			st=$(echo "$rs" | cut -d: -f2)
			sd=$(echo "$rs" | cut -d: -f3)
			[ -n "$sd" ] || sd=$SEEDS
			gd_run "$OUT/water_g${gen}_${st}_${sd}.log" --headless --path . -s tools/water_reach_probe.gd -- --gen="$gen" \
				--start="$st" --seeds="$sd" --players="$PLAYERS" --budget_s="$BUDGET_S" ${EXTRA:-}
		done
	) &
done
wait
LOGS=$(ls $OUT/water_g*.log)
for log in $LOGS; do
	echo "=== $log"
	grep -h "^SEED \|^HOME \|^PAIR \|^LANDFIX \|^SELFCHECK \|^BUDGET \|^DONE " "$log"
done
echo "=== summaries"
cat $LOGS | grep -h "^WATER \|^SELFCHECK .*agree"
ERRS=$(cat $LOGS | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
cat $LOGS | grep -A3 "SCRIPT ERROR" | head -30
