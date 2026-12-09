#!/usr/bin/env bash
# Lane cit-perf: the "same answers" proofs for the colony's patched gather lists and byte-grid enclosed flood, one
# runner: (1) tools/enclosed_bench.gd (_enclosed_calc vs its reference: answers + read boxes; "ENCB total same=N/N");
# (2) the balance player with citizens OFF and Colony.reach_verify on (perf5_bench, PERF5_VERIFY=1: every kept memo
# answer and every patched gather list re-checked against a fresh scan; "CITPROOF off stale=0"); (3) citizens ON, the
# real Sim with reach_verify (citizens_sim --fixture=real --verify=1; "verify_fails=0" per seed).
# cloudtest --committed --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_proof.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_proof
$G --headless --path . --import >/dev/null 2>&1
git log --oneline -1
$G --headless --path . -s tools/enclosed_bench.gd -- --seeds=1-3 --mins=0,10,30 --r=12 >cit_proof/encl.log 2>&1
grep -E "SCRIPT ERROR|^ENCB (total|DIFF)" cit_proof/encl.log | head -8
grep -E "^ENCB seed" cit_proof/encl.log | awk '{for(i=1;i<=NF;i++){split($i,kv,"=");if(kv[1]=="ref_us")r+=kv[2];if(kv[1]=="new_us")n+=kv[2]}c++} END {printf "ENCB mean per call: ref %.1f us, new %.1f us (%d samples)\n", r/c, n/c, c}'
PERF5_VERIFY=1 PERF5_TAG=verify $G --headless --path . -s tools/perf5_bench.gd -- --seeds="${SEEDS_OFF:-1-6}" --reps=1 \
	--minutes="${MINUTES:-30}" >cit_proof/off.log 2>&1
echo "CITPROOF off runs=$(grep -c '^P5 run' cit_proof/off.log) stale=$(grep -c 'stale answer' cit_proof/off.log) script_errors=$(grep -c 'SCRIPT ERROR' cit_proof/off.log)"
grep -E "stale answer" cit_proof/off.log | sort | uniq -c | sort -rn | head -5 | cut -c1-200
$G --headless --path . -s tools/citizens_sim.gd -- --fixture=real --seeds="${SEEDS_ON:-1-3}" --minutes="${MINUTES:-30}" --cit=1 \
	--verify=1 >cit_proof/on.log 2>&1
grep -E "SCRIPT ERROR|^CITPROF seed=[0-9]+ (verify_fails|cit=)" cit_proof/on.log | head -12
echo "CITPROOF on stale=$(grep -c 'stale answer' cit_proof/on.log)"
echo "CITPROOF done"
