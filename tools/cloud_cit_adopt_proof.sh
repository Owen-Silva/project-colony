#!/usr/bin/env bash
# CIT-BAL old-save adoption proof on cloud: tools/cit_adopt_proof.gd, one Godot process per seed x difficulty
# ($(nproc) at a time): the balance player builds BUILD game minutes with citizens off, the save (citizens key erased)
# loads adopted and as the control, each runs MINUTES hands-off. Prints the ADOPT lines (one per run + side) and one
# "ADOPT SUMMARY ... adopted_worse_on=..." per run, then "ADOPT TOTAL runs=N worse=M". Raw logs: cit_out/adopt_*.log.
# Env: TRACE (0; N = ADOPTT rows every N s), CREW (0; N = ADOPTX job changes + ADOPTS state rows every N s), POP (0; N = ADOPTP population rows: every pop change + every N s), RUNS ("1:1 1:2 1:3 2:1 2:2" = difficulty:seed; 1 = Chill, 2 = Hard), BUILD (30), MINUTES (30), PAR (nproc).
# cloudtest --committed --timeout 60 --artifacts "cit_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_cit_adopt_proof.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p cit_out
$G --headless --path . --import >cit_out/import.log 2>&1
git log --oneline -1
RUNS=${RUNS:-"1:1 1:2 1:3 2:1 2:2"}
BUILD=${BUILD:-30}
MINUTES=${MINUTES:-30}
PAR=${PAR:-$(nproc)}
echo "runs: $RUNS, build: $BUILD min, hands-off: $MINUTES min, parallel: $PAR"
start=$(date +%s)
printf '%s\n' $RUNS | tr ':' ' ' | xargs -P "$PAR" -L 1 bash -c \
	"$G --headless --path . -s tools/cit_adopt_proof.gd -- --diffs=\$0 --seeds=\$1 --build=$BUILD --minutes=$MINUTES --trace=${TRACE:-0} --pop=${POP:-0} --conc=${CONC:-0} --crew=${CREW:-0} >cit_out/adopt_d\$0_s\$1.log 2>&1"
echo "wall: $(( $(date +%s) - start )) s"
grep -h "SCRIPT ERROR\|ERROR:" cit_out/adopt_*.log | sort | uniq -c | head -10
grep -h "^ADOPT_BUILD" cit_out/adopt_*.log | sort
grep -h "^ADOPT " cit_out/adopt_*.log | grep -v SUMMARY | sed -E 's/ deaths_by=.*//' | sort
grep -h "^ADOPT SUMMARY" cit_out/adopt_*.log | sort
n=$(grep -h "^ADOPT SUMMARY" cit_out/adopt_*.log | wc -l)
w=$(grep -h "^ADOPT SUMMARY" cit_out/adopt_*.log | grep -vc "adopted_worse_on=none")
echo "ADOPT TOTAL runs=$n expected=$(printf '%s\n' $RUNS | wc -l) adopted_worse_runs=$w"
