#!/usr/bin/env bash
# Server mode on Windows (cloudtest --os windows, Git Bash; lane sm-app-server). Installs Godot 4.7.2 win64, imports,
# then, with tools/server_join_check.gd as the client:
#   1. makes a meta-only world and starts `godot --headless --path . -- --server <id> --port=41791` in the background;
#      waits for its one "COLONY SERVER READY port= world= code=" line (never the key)
#   2. joins with this install's key -> colony 0 + admin; leaves
#   3. joins as a second player (--profile=2, the invite code from the READY line) -> a new colony, not admin; leaves
#   4. joins as the admin again and asks the server to stop -> the server closes us, prints "COLONY SERVER STOPPED"
#      and exits 0; the world has a save
#   5. the title's Run as server path: main.server_args + OS.create_process(no console) on a second world (port 41792),
#      join, admin stop, the process ends; that world has a save too
# Prints one "SERVER WIN OK" or "SERVER WIN BAD" line.
# cloudtest --committed --os windows --timeout 30 --artifacts "out/**" -- "bash tools/cloud_server_win.sh"
set -u
mkdir -p out gd
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || { echo "godot download failed"; echo "SERVER WIN BAD"; exit 1; }
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
bash tools/godot_import.sh "$G" . out/import.log || exit 1
echo "import exit: $?"

BAD=0
bad() { echo "BAD: $*"; BAD=1; }
check() {   # $1 = label, $2 = log, $3 = regex the CHECK line must match
	local line
	line=$(grep -a "^CHECK " "$2" | tr -d '\r' | tail -1)
	echo "$1: ${line:-<no CHECK line>}"
	echo "$line" | grep -qE "$3" || { bad "$1 (wanted /$3/)"; tail -15 "$2"; }
}
jc() {   # godot running the check client; $1 = log, rest = its user args
	local log=$1; shift
	timeout 150 "$G" --headless --path . -s tools/server_join_check.gd -- "$@" >"$log" 2>&1
	echo "  (exit $?)"
}
KEYF="$(cygpath "$APPDATA")/Godot/app_userdata/Project Colony/player_id.key"

# 1. A world and its server.
jc out/create_a.log --create="Win Server A"
ID=$(grep -a "^CHECK WORLD " out/create_a.log | tr -d '\r' | awk '{print $3}')
[ -n "$ID" ] || { bad "no world"; tail -20 out/create_a.log; echo "SERVER WIN BAD"; exit 1; }
P=41791
"$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >out/server_a.log 2>&1 &
SRV=$!
for _ in $(seq 1 120); do
	grep -aq "COLONY SERVER READY" out/server_a.log && break
	kill -0 $SRV 2>/dev/null || break
	sleep 1
done
READY=$(grep -a "COLONY SERVER READY" out/server_a.log | tr -d '\r')
echo "server: $READY"
[ "$(echo "$READY" | grep -c .)" = "1" ] || bad "wanted exactly one READY line"
echo "$READY" | grep -qE "^COLONY SERVER READY port=$P world=$ID code=[A-Z0-9-]+$" || bad "READY line format"
CODE=$(echo "$READY" | sed -n 's/.* code=\([^ ]*\).*/\1/p')
if [ -f "$KEYF" ] && grep -aqF -f <(tr -d '\r' < "$KEYF" | grep -v '^-----' | grep .) out/server_a.log; then bad "the server log shows the player key"; fi
[ -f "$KEYF" ] || echo "note: no key file at the default user path (cannot check the log for it)"

if [ -n "$READY" ]; then
	# 2. The admin (this install's key): colony 0.
	jc out/join_admin.log --join --port=$P
	check "admin join" out/join_admin.log "^CHECK JOIN OK pid=0 admin=true stop=false$"
	# 3. A second player with the invite code: a new colony, not admin.
	jc out/join_second.log --join --port=$P --code="$CODE" --name=Second --profile=2
	check "second join" out/join_second.log "^CHECK JOIN OK pid=[1-9][0-9]* admin=false stop=false$"
	# 4. The admin stops the server.
	jc out/join_stop.log --join --port=$P --stop
	check "admin stop" out/join_stop.log "^CHECK JOIN OK pid=0 admin=true stop=true closed="
fi
RC=-1
for _ in $(seq 1 30); do
	kill -0 $SRV 2>/dev/null || break
	sleep 1
done
if kill -0 $SRV 2>/dev/null; then
	bad "the server is still running 30 s after the stop"
	kill $SRV 2>/dev/null
else
	wait $SRV
	RC=$?
fi
echo "server exit: $RC"
[ "$RC" = "0" ] || bad "server exit code $RC"
grep -aq "COLONY SERVER STOPPED world=$ID" out/server_a.log || bad "no STOPPED line"
jc out/saved_a.log --saved="$ID"
check "world saved" out/saved_a.log "^CHECK SAVED yes$"

# 5. Run as server's spawn (main.server_args + OS.create_process, no console), join, stop, process gone.
jc out/create_b.log --create="Win Server B"
IDB=$(grep -a "^CHECK WORLD " out/create_b.log | tr -d '\r' | awk '{print $3}')
if [ -n "$IDB" ]; then
	jc out/spawn_b.log --spawn="$IDB" --port=41792 --timeout=90
	grep -a "^CHECK SPAWNED" out/spawn_b.log | tr -d '\r'
	check "spawned server" out/spawn_b.log "^CHECK JOIN OK pid=0 admin=true stop=true closed=.* exited=yes$"
	jc out/saved_b.log --saved="$IDB"
	check "spawned world saved" out/saved_b.log "^CHECK SAVED yes$"
else
	bad "no second world"
fi

echo "--- errors in the logs ---"
grep -aHn "SCRIPT ERROR\|Parse Error\|Compile Error\|Program crashed\|CrashHandler" out/*.log | grep -v "^out/import.log" | head -20
if grep -aq "SCRIPT ERROR\|Parse Error\|Compile Error\|Program crashed\|CrashHandler" out/server_a.log out/join_*.log out/spawn_b.log out/create_*.log out/saved_*.log 2>/dev/null; then
	bad "script errors or a crash in a log"
fi
grep -aHn "ERROR:" out/server_a.log out/join_*.log out/spawn_b.log 2>/dev/null | head -10
if [ $BAD = 0 ]; then echo "SERVER WIN OK"; exit 0; fi
echo "SERVER WIN BAD"
exit 1
