#!/usr/bin/env bash
# Break the friends server on purpose (lane server-prep). One headless server, players from tools/server_join_check.gd
# (each --profile its own key). Every row prints what the player reads, and whether the server lived on:
#   1 six joins in the same second: six different colonies          2 a 7th player / 3 a wrong code / 4 a wrong version
#   5 a player's game killed mid-turn: the others go on, the player gets the same colony back
#   6 the same player back after AWAY_S (600) seconds               7 the world opened by a second server; a restore while it runs
#   8 the server killed while a player is in, then KILLS (8) times in the middle of a save: it starts again, same code,
#     same colony, the world loads                                   9 mp.json cut short by a power cut: repaired at start
#  10 the stop file: saved, exit 0                                  11 restore a backup, start, play on
# cloudtest --committed --timeout 45 --artifacts "brk_out/**" --setup "$SH" -- "bash tools/cloud_server_break.sh"
# Judge by "SERVER BREAK OK pass=N fail=0" (else SERVER BREAK BAD).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
O=brk_out; P=41793; AWAY_S=${AWAY_S:-600}; KILLS=${KILLS:-8}
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
rm -rf $O; mkdir -p $O
PASS=0; FAIL=0; SRV=0; SRVN=0; CODE=""
ok() { PASS=$((PASS + 1)); echo "BREAK ok    $*"; }
bad() { FAIL=$((FAIL + 1)); echo "BREAK FAIL  $*"; }
line() { grep -aE "^CHECK (JOIN|BAD|WORLD)" "$O/$1.log" | tr -d '\r' | tail -1; }
want() {   # label, log, regex
	local l; l=$(line "$2")
	if echo "$l" | grep -qE "$3"; then ok "$1: $l"; else bad "$1 (wanted /$3/): ${l:-<no line>}"; tail -5 "$O/$2.log"; fi
}
jc() { local n=$1; shift; timeout 900 "$G" --headless --max-fps 60 --path . -s tools/server_join_check.gd -- "$@" >"$O/$n.log" 2>&1; }
join() { local n=$1 prof=$2; shift 2; local a=(--join --port=$P --code="${JCODE-$CODE}" --name="Player$prof"); [ "$prof" != 1 ] && a+=(--profile=$prof); jc "$n" "${a[@]}" "$@"; }
start() {
	SRVN=$((SRVN + 1)); local L=$O/server$SRVN.log
	"$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >"$L" 2>&1 &
	SRV=$!
	for _ in $(seq 1 240); do grep -aq "COLONY SERVER READY" "$L" && break; kill -0 $SRV 2>/dev/null || break; sleep 0.5; done
	local c; c=$(grep -a "COLONY SERVER READY" "$L" | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p')
	[ -n "$c" ] || { bad "server $SRVN did not start"; tail -8 "$L"; return 1; }
	if [ -n "$CODE" ] && [ "$c" != "$CODE" ]; then bad "server $SRVN has another invite code"; fi
	CODE=$c
}
up() { if kill -0 $SRV 2>/dev/null; then ok "$1: the server is still up"; else bad "$1: the server died"; start; fi; }
stopfile() { : > "$W/server.stop"; for _ in $(seq 1 40); do kill -0 $SRV 2>/dev/null || break; sleep 0.5; done; wait $SRV; SE=$?; }

timeout 300 $G --headless --path . --import >$O/import.log 2>&1
jc create --create="Break World"
ID=$(line create | awk '{print $3}'); W="$UD/worlds/$ID"
[ -n "$ID" ] || { echo "SERVER BREAK BAD no world"; exit 1; }
start || { echo "SERVER BREAK BAD no server"; exit 1; }

# 1 six at once (they stay while 2-5 happen)
JP=()
for n in 1 2 3 4 5 6; do join six$n $n --hold=100 --timeout=180 & JP[$n]=$!; done
for _ in $(seq 1 180); do [ "$(grep -al '^CHECK IN' $O/six*.log | wc -l)" = 6 ] && break; sleep 1; done
np=$(grep -ah '^CHECK IN' $O/six*.log | sed -n 's/.* pid=\([0-9]*\).*/\1/p' | sort -u | wc -l)
[ "$np" = 6 ] && ok "1 six joins at once: 6 different colonies" || { bad "1 six joins at once: $np colonies in"; grep -ah "^CHECK" $O/six*.log; }
JCODE=AAAA-AAAA join wrongcode 7; want "3 wrong code" wrongcode "Wrong invite code"
join full 7; want "2 full server" full "This world has 6 colonies"
join ver 7 --ver=0.0.1; want "4 wrong version" ver "CHECK BAD ended before the world arrived: .*0\.0\.1"
up "2-4"
# 5 SIGKILL one player mid-turn (the engine under timeout under the subshell: by its own profile argument)
KP=$(pgrep -f -- "--hold=100.*" -a | grep -- "--profile=4" | grep -v timeout | awk '{print $1}' | head -1)
[ -n "$KP" ] && kill -KILL "$KP" && echo "BREAK killed player 4"
join back4 4 --hold=15; want "5 killed player rejoins (pid as before: $(grep -a '^CHECK IN' $O/six4.log | awk '{print $3}'))" back4 "JOIN OK $(grep -a '^CHECK IN' $O/six4.log | awk '{print $3}') .*held=1"
for n in 1 2 3 5 6; do wait ${JP[$n]}; want "5 player $n played on" six$n "JOIN OK .*held=100"; done
up 5
AWAY0=$(date +%s)
# 7 the world is in use
"$G" --headless --path . -- --server "$ID" --port=$((P + 1)) >$O/second.log 2>&1; e=$?
l=$(grep -a "already\|in use\|running\|open" $O/second.log | tail -1)
[ $e = 3 ] && ok "7 a second server on the world: exit 3: $l" || bad "7 second server exit $e: $l"
"$G" --headless --path . -- --server "$ID" --restore=latest >$O/restore_busy.log 2>&1; e=$?
[ $e = 3 ] && ok "7 restore while it runs: exit 3" || bad "7 restore while it runs: exit $e"
up 7
# 6 away
sleep $(( AWAY_S - ($(date +%s) - AWAY0) > 0 ? AWAY_S - ($(date +%s) - AWAY0) : 0 ))
JCODE="" join away 3 --hold=5; want "6 back after $AWAY_S s, no code" away "JOIN OK $(grep -a '^CHECK IN' $O/six3.log | awk '{print $3}') .*held=5"
# 8 server killed with a player in, then in the middle of saves
join insrv 2 --hold=60 & J=$!
for _ in $(seq 1 60); do grep -aq "^CHECK IN" $O/insrv.log 2>/dev/null && break; sleep 1; done
kill -KILL $SRV; wait $SRV 2>/dev/null; wait $J; want "8 what a player reads when the server dies" insrv "CHECK BAD ended after"
start
mid=0
for k in $(seq 1 $KILLS); do
	join k$k 2 --hold=2 &
	J=$!
	for _ in $(seq 1 60); do grep -aq "^CHECK IN" $O/k$k.log 2>/dev/null && break; sleep 0.5; done
	# the player leaves after 2 s: "the last player left" saves. Kill when the save's temp file shows up.
	t1=$(( $(date +%s) + 20 ))
	while [ ! -e "$W/world.tmp.json" ] && [ "$(date +%s)" -lt $t1 ]; do :; done
	[ -e "$W/world.tmp.json" ] && mid=$((mid + 1))
	kill -KILL $SRV; wait $SRV 2>/dev/null; wait $J
	start && JCODE="" join r$k 2 --hold=1 && grep -aq "JOIN OK $(grep -a '^CHECK IN' $O/six2.log | awk '{print $3}') " $O/r$k.log || { bad "8 kill $k: no way back in"; line r$k; }
done
[ $mid -gt 0 ] && ok "8 $KILLS kills, $mid with the save's temp file on disk: started again every time" || bad "8 never hit a save"
# 9 mp.json cut short
kill -KILL $SRV; wait $SRV 2>/dev/null
head -c 40 "$W/mp.json" > "$W/mp.cut" && mv "$W/mp.cut" "$W/mp.json"
start; grep -a "put back" $O/server$SRVN.log
JCODE="" join mpcut 5; want "9 after a cut-short mp.json, no code needed" mpcut "JOIN OK $(grep -a '^CHECK IN' $O/six5.log | awk '{print $3}') "
# 10 stop file (its save makes the backup 11 restores: the first one is from before the friends came)
rm -rf "$W/backups"
stopfile
[ "$SE" = 0 ] && grep -aq "COLONY SERVER STOPPED" $O/server$SRVN.log && ok "10 stop file: exit 0, STOPPED line" || bad "10 stop file: exit $SE"
[ -e "$W/colony.lock" ] && bad "10 the world is still locked" || ok "10 the world is let go"
# 11 restore
N=$(ls "$W/backups" | wc -l)
"$G" --headless --path . -- --server "$ID" --restore=latest >$O/restore.log 2>&1; e=$?
l=$(grep -a "COLONY SERVER RESTORED" $O/restore.log)
[ $e = 0 ] && [ -n "$l" ] && ok "11 restore (of $N backups): $l" || { bad "11 restore exit $e"; tail -5 $O/restore.log; }
start; JCODE="" join after 6 --hold=5; want "11 play on after the restore" after "JOIN OK $(grep -a '^CHECK IN' $O/six6.log | awk '{print $3}') "
stopfile
errs=$(cat $O/server*.log | grep -acE "SCRIPT ERROR|Parse Error|Program crashed")
[ "$errs" = 0 ] && ok "no script errors in $SRVN server runs" || { bad "$errs script errors"; grep -ahE -A3 "SCRIPT ERROR|Parse Error" $O/server*.log | head -12; }
du -sk "$W" "$W/backups" | sed 's|/.*/|../|'
[ $FAIL = 0 ] && echo "SERVER BREAK OK pass=$PASS fail=0" || { echo "SERVER BREAK BAD pass=$PASS fail=$FAIL"; exit 1; }
