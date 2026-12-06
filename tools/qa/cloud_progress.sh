#!/usr/bin/env bash
# QA night Q3: progression through stages 1-3 from a new world (tools/qa/progress.gd), headless, on cloud (cloudtest).
# Runs several seed:difficulty pairs as parallel background processes in one job (private runners have 2 vCPUs).
# Each run writes qa_out/progress_s<SEED>_<DIFF>.json (+ .log). Judge by the PROGRESS lines at the end and the
# "script errors" counts; STUCK / SAVELOAD / DET / ROAD lines say what went wrong.
# Params (env): RUNS ("1:chill 7:chill 11:chill 7:hard"), CAP (game min, 180), REAL (real-minute cap per run, 45; the
# runner ends itself a minute early and writes its json), EXTRA (more runner args, e.g. "--det=0 --stuck=10").
#   cloudtest --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "RUNS='1:chill 7:chill' bash tools/qa/cloud_progress.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
RUNS=${RUNS:-"1:chill 7:chill 11:chill 7:hard"}
CAP=${CAP:-180}
REAL=${REAL:-45}
EXTRA=${EXTRA:-}
OUT=qa_out
mkdir -p "$OUT"
echo "== progress runs=[$RUNS] cap=$CAP real=$REAL extra=[$EXTRA] cpus=$(nproc)"
pids=""
for r in $RUNS; do
	sd=${r%%:*}
	df=${r##*:}
	timeout $(( (REAL + 2) * 60 )) $G --headless --path . -s tools/qa/progress.gd -- --seeds="$sd" --diff="$df" \
		--cap="$CAP" --wall=$(( (REAL - 1) * 60 )) --out="$OUT" $EXTRA >"$OUT/progress_s${sd}_${df}.log" 2>&1 &
	pids="$pids $!"
done
for p in $pids; do
	wait "$p"
	echo "pid $p exit: $?"
done
for r in $RUNS; do
	sd=${r%%:*}
	df=${r##*:}
	L="$OUT/progress_s${sd}_${df}.log"
	echo "== seed $sd $df"
	grep -E "^(RUN|MS|TREE|STUCK|STILL-STUCK|UNSTUCK|DET|SAVELOAD|ROAD|ROAD-RESULT|TL)|SCRIPT ERROR|^ERROR" "$L" | cut -c1-700 | head -150
	echo "script errors: $(grep -c 'SCRIPT ERROR' "$L")"
	grep -A4 "SCRIPT ERROR" "$L" | head -24
done
echo "== summary"
for r in $RUNS; do
	sd=${r%%:*}
	df=${r##*:}
	if grep -q "^PROGRESS" "$OUT/progress_s${sd}_${df}.log"; then
		grep "^PROGRESS" "$OUT/progress_s${sd}_${df}.log" | cut -c1-1500
	else
		echo "PROGRESS seed=$sd diff=$df MISSING (crashed or timed out)"
	fi
done
