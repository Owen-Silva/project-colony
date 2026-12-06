#!/usr/bin/env bash
# QA night Q5 soak on cloud (cloudtest, Linux): tools/qa/soak.gd per world, sim mode (headless, as fast as it steps)
# then game mode (main.tscn with every view live). Report-only.
# Env:
#   SEEDS   survival Chill seeds, comma list (default 1,7,11); "" = none
#   SANDBOX 1 = also the sandbox Developed town on SB_SEED (default 7); 0 = no sandbox
#   DAYS    game days per world, sim mode (default 10);  GDAYS = game days in game mode (default DAYS)
#   MODE    sim | game | both (default both)
#   RENDER  xvfb (opengl3 under xvfb-run, 1280x720, llvmpipe) | headless   (game mode; default xvfb)
#   TPF     extra sim ticks the soak steps per frame in game mode, on top of main's own 3x (default 60)
#   TOUR    1 = once a game day open/close every menu-bar screen + the map (default 1); KEEPER 1 = housing keeper
#   REAL    real-minute cap per Godot process (default 40)
#   PROF    1 = worst-tick breakdown (Sim.prof / Colony.prof + what was due) in the json summary (default 0)
# Out: qa_out/soak/<world>_<mode>.{csv,json,log}, <world>_<mode>.errors.txt (raw-log ERROR/WARNING tally with at: lines).
# Fan out one cloudtest job per world (each its own call, run them in parallel):
#   cloudtest --timeout 60 --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq libgl1 libgl1-mesa-dri unzip xvfb >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" --artifacts "qa_out/**" -- "SEEDS=7 SANDBOX=0 DAYS=30 GDAYS=10 bash tools/qa/cloud_soak.sh"
# Judge by the "SOAK RESULT" lines (one per world and mode; the SOAK END json has the whole summary).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
SEEDS=${SEEDS-1,7,11}
SANDBOX=${SANDBOX:-1}
SB_SEED=${SB_SEED:-7}
DAYS=${DAYS:-10}
GDAYS=${GDAYS:-$DAYS}
MODE=${MODE:-both}
RENDER=${RENDER:-xvfb}
TPF=${TPF:-60}
TOUR=${TOUR:-1}
KEEPER=${KEEPER:-1}
PROF=${PROF:-0}
REAL=${REAL:-40}
OUT=qa_out/soak
mkdir -p "$OUT"
# Script backtraces on engine errors (the Logger's script_at): only in this throwaway checkout, removed at the end.
MADE_OVR=0
if [ ! -f override.cfg ]; then
	printf '[debug]\n\nsettings/gdscript/always_track_call_stacks=true\n' > override.cfg
	MADE_OVR=1
fi
echo "== import"
$G --headless --path . --import >"$OUT/import.log" 2>&1
echo "import exit $? ($(grep -c -E '^(ERROR|SCRIPT ERROR)' "$OUT/import.log") error lines)"

# Raw-log tally: every ERROR / SCRIPT ERROR / WARNING (and USER/SHADER variants) grouped by message (digits folded)
# with its first "at:" line and first script frame.
tally() {
	awk '
	function flush() { if (msg != "") { print msg " || at: " at " || " bt; } msg = ""; at = ""; bt = "" }
	/^(ERROR|SCRIPT ERROR|WARNING|USER ERROR|USER WARNING|SHADER ERROR|USER SCRIPT ERROR):/ {
		flush(); msg = substr($0, 1, 220); gsub(/[0-9]+/, "#", msg); next }
	msg != "" && /^[ \t]+at:/ && at == "" { at = $0; sub(/^[ \t]+at:[ \t]*/, "", at); next }
	msg != "" && /^[ \t]+\[0\]/ && bt == "" { bt = $0; sub(/^[ \t]+/, "", bt); next }
	msg != "" && /^[ \t]/ { next }
	{ flush() }
	END { flush() }' "$1" | sort | uniq -c | sort -rn
}

run_one() {   # world_label mode extra-args...
	local W=$1 M=$2; shift 2
	local LOG="$OUT/${W}_${M}.log"
	local D=$DAYS
	[ "$M" = "game" ] && D=$GDAYS
	echo "== $W $M days=$D $*"
	local T0=$(date +%s)
	if [ "$M" = "sim" ]; then
		timeout $(( REAL * 60 + 240 )) $G --headless --path . -s tools/qa/soak.gd -- --mode=sim --days="$D" \
			--keeper="$KEEPER" --prof="$PROF" --real="$REAL" --out="$OUT" "$@" >"$LOG" 2>&1
	elif [ "$RENDER" = "headless" ]; then
		timeout $(( REAL * 60 + 240 )) $G --headless --path . -s tools/qa/soak.gd -- --mode=game --days="$D" --tpf="$TPF" \
			--tour="$TOUR" --keeper="$KEEPER" --prof="$PROF" --real="$REAL" --out="$OUT" "$@" >"$LOG" 2>&1
	else
		timeout $(( REAL * 60 + 240 )) xvfb-run -a -s "-screen 0 1280x720x24" $G --path . --rendering-driver opengl3 \
			--resolution 1280x720 -s tools/qa/soak.gd -- --mode=game --days="$D" --tpf="$TPF" --tour="$TOUR" \
			--keeper="$KEEPER" --prof="$PROF" --real="$REAL" --out="$OUT" "$@" >"$LOG" 2>&1
	fi
	local RC=$?
	local T1=$(date +%s)
	tally "$LOG" >"$OUT/${W}_${M}.errors.txt"
	local NE=$(grep -c -E '^(ERROR|USER ERROR):' "$LOG")
	local NS=$(grep -c -E '^(SCRIPT ERROR|USER SCRIPT ERROR):' "$LOG")
	local NW=$(grep -c -E '^(WARNING|USER WARNING):' "$LOG")
	grep -E '^SOAK (start|sandbox|game|stop|fail|note)' "$LOG" | cut -c1-300
	grep -E '^SOAK row' "$LOG" | awk 'NR % 5 == 1' | cut -c1-420
	grep -E '^SOAK row' "$LOG" | tail -1 | cut -c1-420
	grep -E '^SOAK ERR' "$LOG" | head -8 | cut -c1-400
	echo "-- raw log tally (top 12): $W $M"
	head -12 "$OUT/${W}_${M}.errors.txt" | cut -c1-400
	if grep -q '^SOAK END' "$LOG"; then
		echo "SOAK RESULT: $W $M exit=$RC wall=$(( T1 - T0 ))s raw_errors=$NE raw_script_errors=$NS raw_warnings=$NW"
		grep '^SOAK END' "$LOG" | cut -c1-1500
	else
		echo "SOAK RESULT: $W $M exit=$RC wall=$(( T1 - T0 ))s NO SOAK END (crash or timeout) raw_errors=$NE raw_script_errors=$NS"
		tail -25 "$LOG" | cut -c1-300
	fi
}

WORLDS=()
for s in ${SEEDS//,/ }; do WORLDS+=("s$s"); done
[ "$SANDBOX" = "1" ] && WORLDS+=("sb$SB_SEED")
for W in "${WORLDS[@]}"; do
	if [ "${W:0:2}" = "sb" ]; then ARGS=(--seed="${W:2}" --sandbox=1); else ARGS=(--seed="${W:1}" --sandbox=0); fi
	[ "$MODE" = "sim" ] || [ "$MODE" = "both" ] && run_one "$W" sim "${ARGS[@]}"
	[ "$MODE" = "game" ] || [ "$MODE" = "both" ] && run_one "$W" game "${ARGS[@]}"
done
[ "$MADE_OVR" = "1" ] && rm -f override.cfg
ls -la "$OUT" | head -40
