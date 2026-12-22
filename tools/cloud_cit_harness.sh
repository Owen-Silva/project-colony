#!/usr/bin/env bash
# CIT-BAL hands-off harness on cloud (the merge gate for citizens on in new worlds): tools/cit_harness.gd, one Godot
# process per seed x difficulty, $(nproc) at a time, 60 game minutes each, no input, default laws. Prints one
# "HARNESS <difficulty> s<seed> ... PASS|FAIL" line per run and the "HARNESS VERDICT" line (tools/cit_harness_verdict.py).
# Judge by the VERDICT line. Env: SEEDS (1-10), DIFFS (0,1,2 = Easy,Normal,Hard), MINUTES (60), CIT (1; 0 = old world).
# TRACE=N adds a CITT timeline row every N game minutes; PAR=n runs n processes at once (default nproc; PAR=1 for
# timing: the perf columns then come from one process alone on the runner). SEEDS also takes a list (3,7,10).
# Raw CITH lines (with the perf windows) are in cit_out/*.log. "GROW ..." lines: per-run and total births, families
# that grew, home moves, public sites open at the end and the oldest one's age (ticks).
# cloudtest --committed --timeout 40 --artifacts "cit_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_harness.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_out
bash tools/godot_import.sh "$G" . cit_out/import.log || exit 1
git log --oneline -1
SEEDS=${SEEDS:-1-10}
DIFFS=${DIFFS:-0,1,2}
MINUTES=${MINUTES:-60}
CIT=${CIT:-1}
TRACE=${TRACE:-0}
PAR=${PAR:-$(nproc)}
seeds=()
for part in ${SEEDS//,/ }; do
	if [[ "$part" == *-* ]]; then seeds+=($(seq "${part%-*}" "${part#*-}")); else seeds+=("$part"); fi
done
tasks=()
for d in ${DIFFS//,/ }; do
	for s in "${seeds[@]}"; do tasks+=("$d $s"); done
done
echo "runs: ${#tasks[@]}, parallel: $PAR, cit: $CIT"
printf '%s\n' "${tasks[@]}" | xargs -P "$PAR" -L 1 bash -c \
	"$G --headless --path . -s tools/cit_harness.gd -- --diffs=\$0 --seeds=\$1 --minutes=$MINUTES --cit=$CIT --trace=$TRACE >cit_out/run_d\$0_s\$1.log 2>&1"
grep -h "SCRIPT ERROR" cit_out/run_*.log | head -5
grep -h "^CITT" cit_out/run_*.log | cut -c1-400
python3 tools/cit_harness_verdict.py cit_out/run_*.log | tee cit_out/verdict.txt
# Growth / site totals over every run (read-only counters in the CITH line): births, families that grew (moved into a
# home with more beds), home moves, public sites still open at the end (sum) and the oldest one's age in ticks (max).
grep -h "^CITH" cit_out/run_*.log | awk '{for(i=2;i<=NF;i++){split($i,kv,"=");v[kv[1]]=kv[2]}
	n++; b+=v["births"]; g+=v["grew"]; m+=v["moves"]; po+=v["pub_open"]; if(v["pub_oldest"]+0>old) old=v["pub_oldest"]+0
	printf "GROW d%s s%s births=%s grew=%s moves=%s pub_open=%s pub_oldest=%s\n", v["diff"], v["seed"], v["births"], v["grew"], v["moves"], v["pub_open"], v["pub_oldest"]}
	END {printf "GROW TOTAL runs=%d births=%d grew=%d moves=%d pub_open=%d pub_oldest_max=%d\n", n, b, g, m, po, old}' | sort
grep -h "^CITH" cit_out/run_*.log | sed -E 's/.*seed=([0-9]+) diff=([0-9]).*(us_land=[^ ]+) (us_m30=[^ ]+) (us_m60=[^ ]+).*/perf d\2 s\1 \3 \4 \5/' | sort
