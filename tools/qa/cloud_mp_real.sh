#!/usr/bin/env bash
# QA lane qa-mp (2026-12-10): real multiplayer through the game UI, several games on one runner (tools/qa/mp_real.gd).
#   MODE=story (default): host + alice + bob + cara + dan + vers under xvfb (rendering, shots); cara is killed by the
#                         host (the drop test: socket closed) and restarted as cara2, who rejoins from the Recent list;
#                         near the end the host freezes cara2 with SIGSTOP (the silent-peer test) and SIGCONTs it.
#   MODE=perf           : headless host + (N-1) clients join at once and walk for PLAY seconds (N=6 default).
#   MODE=sunon          : headless host + sam (lane sun-a): the host types "/sun on" mid-day; both cross the next
#                         planet dawn and two more days with matching hashes; a save after it is v8 and reloads.
# Godot comes from the cloudtest --setup (./Godot_v4.7.2-stable_linux.x86_64), else it is fetched here.
# Output: qa_out/mp_real/ (logs, shots, bus); the summary line is "MPQA SUMMARY ...": PASS, FAIL, SKIP (could not
# run here, reason in the line) and N/A (not in this build) are counted separately.
set -u
MODE=${MODE:-story}
N=${N:-6}
PLAY=${PLAY:-180}
OUT=qa_out/mp_real
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
fi
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
URL=ws://127.0.0.1:41730
nproc; free -m | head -2

run() {   # run <role> <profile> [extra godot args...]
	local role=$1 prof=$2; shift 2
	if [ "$MODE" = sunon ]; then
		"$G" --headless --path . "$@" -s tools/qa/mp_real.gd -- --role="$role" --mode=sunon --cap=2400 --out="$OUT" --profile="$prof" --mp-url="$URL" >"$OUT/$role.log" 2>&1 &
	elif [ "$MODE" = perf ]; then
		"$G" --headless --path . "$@" -s tools/qa/mp_real.gd -- --role="$role" --mode=perf --play="$PLAY" --out="$OUT" --profile="$prof" --mp-url="$URL" >"$OUT/$role.log" 2>&1 &
	else
		xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 "$@" -s tools/qa/mp_real.gd -- --role="$role" --mode=story --out="$OUT" --profile="$prof" --mp-url="$URL" >"$OUT/$role.log" 2>&1 &
	fi
	PIDS+=("$!")
	echo "started $role profile $prof pid $!"
}

PIDS=()
T0=$(date +%s)
if [ "$MODE" = perf ]; then
	export MPQA_N=$N
	run host 1
	sleep 2
	for i in $(seq 2 "$N"); do run "p$i" "$i"; done
	wait
elif [ "$MODE" = sunon ]; then
	run host 1
	sleep 2
	run sam 2
	wait
else
	run host 1
	sleep 4
	run alice 2
	run bob 3
	run cara 4
	run dan 5
	run vers 6
	# cara2 = cara's game started again after the host killed it (the drop test); she rejoins from the Recent list
	for _ in $(seq 1 1500); do
		[ -f "$OUT/bus/host_quit" ] && break
		[ -f "$OUT/bus/end" ] && break
		alive=0; for p in "${PIDS[@]}"; do kill -0 "$p" 2>/dev/null && alive=1; done
		[ "$alive" = 0 ] && break   # every game already exited (e.g. a parse error): do not idle 25 min
		sleep 1
	done
	if [ -f "$OUT/bus/host_quit" ]; then run cara2 4; fi
	wait "${PIDS[0]}"   # the host ends first (it runs the silent-peer test) ...
	# ... and never leaves cara2 frozen: SIGCONT it in case the host died between its SIGSTOP and SIGCONT
	[ -f "$OUT/bus/pid_cara2" ] && kill -CONT "$(cat "$OUT/bus/pid_cara2")" 2>/dev/null
	wait
fi
echo "wall $(( $(date +%s) - T0 )) s"
echo "=== checks ==="
grep -h "MPQA CHECK\|MPQA FAIL\|MPQA DONE\|MPQA PERF\|SUNON " "$OUT"/*.log
echo "=== notes ==="
grep -h "MPQA NOTE" "$OUT"/*.log | grep -v " flag " | cut -c1-400
echo "=== errors ==="
grep -h "SCRIPT ERROR\|ERROR:\|Parse Error" "$OUT"/*.log | sort | uniq -c | sort -rn | head -30
# "MPQA CHECK <role> <STATUS> <item> | ..." -> field 4 is the status
CHK=$(grep -ho "MPQA CHECK .*" "$OUT"/*.log)
P=$(printf '%s\n' "$CHK" | awk '$4=="PASS"' | grep -c .)
F=$(printf '%s\n' "$CHK" | awk '$4=="FAIL"' | grep -c .)
S=$(printf '%s\n' "$CHK" | awk '$4=="SKIP"' | grep -c .)
NA=$(printf '%s\n' "$CHK" | awk '$4=="N/A"' | grep -c .)
F=$(( F + $(grep -h "MPQA FAIL" "$OUT"/*.log | grep -c .) ))
D=$(cat "$OUT"/*.log | grep -c "MPQA DONE")
echo "MPQA SUMMARY mode $MODE pass $P fail $F skip $S na $NA done-roles $D"
