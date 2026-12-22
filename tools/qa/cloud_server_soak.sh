#!/usr/bin/env bash
# Server soak (lane fs-soak, 2026-12-15): a LONG friends-server session on one runner. One headless server process
# (`-- --server <id>`) and up to six scripted friends (tools/qa/server_soak.gd), each its own process and player key,
# with churn on a schedule (seconds since the start, E = SOAK_MIN minutes):
#   p0  admin (the server's own key) the whole run; asks the server to stop at 60% (restart) and at E (the end)
#   p1  joins at 15 s; leaves cleanly at 25%; a new process joins again 2 min later
#   p2  joins at 40 s; killed (SIGKILL: the game crashed) at 35%; a new process joins again 90 s later
#   p3  joins at 8%; frozen (SIGSTOP, a hung PC) at 45% for 40 s, then woken: the server times it out, it joins again
#   p4  the late joiner: first join at 50% (a world several in-game days old at speed 3)
#   p5  joins at 75%, leaves at 88%
#   the server restarts (admin stop + save, the job starts it again) at 60%; everyone online joins again
#   army (militia for up to 3 colonies, engage/retreat orders: PvP) from 40%; outposts (Boatbuilding unlocked) at 30%
# Measured: every 20 s each process's RSS + CPU ticks (soak_out/metrics.csv), the world's save folder size
# (soak_out/saves.csv), script errors per log; every friend's "SOAK win" lines (turn gaps, tick time, Godot static
# memory, objects: soak_out/clients.csv); every checkpoint hash of every friend compared by (turn, tick).
# Prints "SOAK SAMPLE ..." every 5 min and exactly one summary line at the end:
#   SOAK OK min=.. turns=.. days=.. ...      or      SOAK BAD <why> min=.. ...   (exit 1)
# cloudtest --committed --timeout <SOAK_MIN+25> --artifacts "soak_out/**" --setup "$SH" -- "SOAK_MIN=20 bash tools/qa/cloud_server_soak.sh"
set -u
MIN=${SOAK_MIN:-20}
OUT=soak_out
P=41791
rm -rf "$OUT"; mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
G=$GD/Godot_v4.7.2-stable_linux.x86_64
[ -x ./Godot_v4.7.2-stable_linux.x86_64 ] && G=./Godot_v4.7.2-stable_linux.x86_64
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/Godot_v4.7.2-stable_linux.x86_64.zip" || { echo "SOAK BAD godot download failed"; exit 1; }
	unzip -q -o "$GD/g.zip" -d "$GD"; chmod +x "$G"
fi
echo "godot=$G min=$MIN port=$P cpus=$(nproc) mem=$(free -m | awk '/Mem:/{print $2}')MB"
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >"$OUT/import.log" 2>&1
echo "import exit: $?"
timeout 600 "$G" --headless --path . -s tools/qa/navy_soak_world.gd -- --create="Soak World" >"$OUT/create.log" 2>&1   # lane navy-n12: a coastal seed
grep -a "^NAVYWORLD" "$OUT/create.log" | tr -d '\r'
ID=$(grep -a "^CHECK WORLD " "$OUT/create.log" | tr -d '\r' | awk '{print $3}')
[ -n "$ID" ] || { tail -20 "$OUT/create.log"; echo "SOAK BAD could not create the world"; exit 1; }
echo "world: $ID"

E=$((MIN * 60))
pct() { echo $((E * $1 / 100)); }
R=$(pct 60); ARMY=$(pct 40); OUTP=$(pct 30); NAVY=$(pct 5)   # lane navy-n12: p0 / p1 ports, ships, planes, freight from NAVY
T0=$(date +%s)
now() { echo $(( $(date +%s) - T0 )); }
ev() { echo "$(now),$1" >>"$OUT/events.csv"; echo "SOAK JOB t=$(now) $1"; }
echo "t,event" >"$OUT/events.csv"
echo "t,proc,pid,rss_kb,cpu_ticks" >"$OUT/metrics.csv"
echo "t,save_bytes,files" >"$OUT/saves.csv"

SRV=0; SRVN=0; CODE=""
start_server() {
	SRVN=$((SRVN + 1))
	local L="$OUT/server-$SRVN.log"
	"$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >"$L" 2>&1 &
	SRV=$!
	local t=$(date +%s)
	for _ in $(seq 1 240); do
		grep -aq "COLONY SERVER READY" "$L" && break
		kill -0 $SRV 2>/dev/null || break
		sleep 0.5
	done
	local rl; rl=$(grep -a "COLONY SERVER READY" "$L" | tr -d '\r' | tail -1)
	local c; c=$(echo "$rl" | sed -n 's/.* code=\([^ ]*\).*/\1/p')
	[ -n "$c" ] && CODE=$c
	ev "server $SRVN start pid=$SRV ready_after=$(( $(date +%s) - t ))s ready=$([ -n "$rl" ] && echo yes || echo NO)"
}

declare -A PID RUNS
launch() {   # role profile extra-args...
	local r=$1 prof=$2; shift 2
	RUNS[$r]=$(( ${RUNS[$r]:-0} + 1 ))
	local pa=""; [ "$prof" != "1" ] && pa="--profile=$prof"
	local cd=""; [ "$r" != "p0" ] && cd="--code=$CODE"
	"$G" --headless --max-fps 60 --path . -s tools/qa/server_soak.gd -- --role=$r --port=$P --t0=$T0 --end_at=$E \
		--out="$OUT" $pa $cd "$@" >"$OUT/$r-${RUNS[$r]}.log" 2>&1 &
	PID[$r]=$!
	ev "launch $r run ${RUNS[$r]} pid=${PID[$r]} $*"
}
alive() { [ -n "${PID[$1]:-}" ] && kill -0 "${PID[$1]}" 2>/dev/null; }

start_server
[ -n "$CODE" ] || { tail -30 "$OUT/server-1.log"; echo "SOAK BAD no READY line from the server"; exit 1; }

declare -A DONE
due() { [ -z "${DONE[$1]:-}" ] && [ "$(now)" -ge "$2" ] && DONE[$1]=1; }
last_sample=-100; last_print=0
while :; do
	t=$(now)
	due p0 0 && launch p0 1 --stop_at=$R --army_at=$ARMY --outpost_at=$OUTP --navy_at=$NAVY
	due p1 15 && launch p1 2 --army_at=$ARMY --outpost_at=$OUTP --leave_at=$(pct 25) --navy_at=$NAVY
	due p2 40 && launch p2 3 --army_at=$ARMY --outpost_at=$OUTP
	due p3 "$(pct 8)" && launch p3 4 --outpost_at=$OUTP
	due p1leave "$(pct 25)" && ev "p1 leaves (clean close, its own --leave_at)"
	due p1back $(( $(pct 25) + 120 )) && launch p1 2 --army_at=$ARMY --navy_at=$NAVY
	due p2kill "$(pct 35)" && { ev "p2 SIGKILL (crash)"; alive p2 && kill -KILL "${PID[p2]}"; }
	due p2back $(( $(pct 35) + 90 )) && launch p2 3 --army_at=$ARMY
	due p3stop "$(pct 45)" && { ev "p3 SIGSTOP (hung 40 s)"; alive p3 && kill -STOP "${PID[p3]}"; }
	due p3cont $(( $(pct 45) + 40 )) && { ev "p3 SIGCONT"; alive p3 && kill -CONT "${PID[p3]}"; }
	due p4 "$(pct 50)" && launch p4 5
	due p5 "$(pct 75)" && launch p5 6 --leave_at=$(pct 88)
	# the server: started again after a planned stop (restart) or a crash, until the end
	if ! kill -0 $SRV 2>/dev/null; then
		wait $SRV 2>/dev/null; se=$?
		ev "server $SRVN exited code=$se"
		if [ "$t" -lt $((E - 30)) ]; then
			sleep 2
			start_server
		else
			SRV_END=$se
			break
		fi
	fi
	if [ $((t - last_sample)) -ge 20 ]; then
		last_sample=$t
		for r in srv p0 p1 p2 p3 p4 p5; do
			if [ $r = srv ]; then pp=$SRV; else pp=${PID[$r]:-}; fi
			[ -n "$pp" ] && [ -r /proc/$pp/status ] || continue
			rss=$(awk '/VmRSS/{print $2}' /proc/$pp/status 2>/dev/null)
			cpu=$(awk '{print $14+$15}' /proc/$pp/stat 2>/dev/null)
			echo "$t,$r,$pp,${rss:-0},${cpu:-0}" >>"$OUT/metrics.csv"
		done
		sb=$(find "$UD/worlds/$ID" -path "*/backups" -prune -o -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1;n++} END{print s+0","n+0}')
		echo "$t,$sb" >>"$OUT/saves.csv"
	fi
	if [ $((t - last_print)) -ge 300 ]; then
		last_print=$t
		srss=$(awk -F, -v p=$SRV '$3==p{v=$4} END{print int(v/1024)}' "$OUT/metrics.csv")
		crss=$(awk -F, -v t=$last_sample '$1==t && $2!="srv"{s+=$4} END{print int(s/1024)}' "$OUT/metrics.csv")
		errs=$(cat "$OUT"/server-*.log "$OUT"/p*.log 2>/dev/null | grep -ac -E "SCRIPT ERROR|Parse Error|Program crashed|CrashHandler")
		lw=$(grep -ah "^SOAK win role=p0" "$OUT"/p0-*.log 2>/dev/null | tail -1 | tr -d '\r' | cut -c1-200)
		echo "SOAK SAMPLE t=$t srv_rss_mb=$srss clients_rss_mb=$crss save=$(tail -1 "$OUT/saves.csv" | cut -d, -f2) errs=$errs servers=$SRVN | $lw"
	fi
	[ "$t" -gt $((E + 300)) ] && { ev "server still up 300 s after the end: killing it"; kill $SRV 2>/dev/null; SRV_END=999; break; }
	sleep 2
done
# give the friends 60 s to take the stop, then end what is left (own PIDs only)
for _ in $(seq 1 30); do
	left=0; for r in p0 p1 p2 p3 p4 p5; do alive $r && left=1; done
	[ $left = 0 ] && break; sleep 2
done
for r in p0 p1 p2 p3 p4 p5; do alive $r && { ev "$r still running after the end: killed"; kill -CONT "${PID[$r]}" 2>/dev/null; kill "${PID[$r]}"; }; done
ev "end server_exit=${SRV_END:-?} servers=$SRVN wall=$(now)s"
echo "--- events ---"; tail -60 "$OUT/events.csv"
echo "--- client ev (non-letter) ---"
grep -ah "^SOAK ev" "$OUT"/p*.log | tr -d '\r' | grep -v " letter n=" | grep -v "sleep vote\|sleeping=\| NAVY " | cut -c1-220 | head -120
echo "--- navy (no dumps) ---"
grep -ah " NAVY " "$OUT"/p*.log | tr -d '\r' | grep -v " NAVY dump " | cut -c1-260 | tail -100
echo "--- errors ---"
grep -aHn -E "SCRIPT ERROR|Parse Error|Compile Error|Program crashed|CrashHandler|^ERROR:" "$OUT"/server-*.log "$OUT"/p*.log | head -30
echo "--- server lines ---"
grep -ah -iE "joining|joined|left|timed out|refused|DESYNC|RESYNC|stopp|saved|autosave|READY" "$OUT"/server-*.log | tr -d '\r' | cut -c1-200 | tail -40
ls -la "$UD/worlds/$ID" > "$OUT/save_files.txt" 2>&1 || true
ls -la "$UD/worlds/$ID/backups" >> "$OUT/save_files.txt" 2>&1 || true
# lane server-prep: the save at the end, and the dated backups (game/server_backup.gd)
echo "SOAK FILES world_json=$(stat -c %s "$UD/worlds/$ID/world.json" 2>/dev/null) backups=$(ls "$UD/worlds/$ID/backups" 2>/dev/null | wc -l) backups_kb=$(du -sk "$UD/worlds/$ID/backups" 2>/dev/null | cut -f1) backup_fails=$(cat "$OUT"/server-*.log | grep -ac "backup failed")"
python3 tools/qa/server_soak_judge.py "$OUT" "$E" "${SRV_END:-999}" "$SRVN"
