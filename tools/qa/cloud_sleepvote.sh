#!/usr/bin/env bash
# Lane v021-sleepvote: the multiplayer night-skip vote through the real game (tools/qa/sleepvote_qa.gd).
# Run 1, normal hosting: host + client + a joiner who comes in mid-skip. Run 2, server mode: a headless server
# (`-- --server <id>`) + its admin (colony 0, the server's own key) + one more player: the server is not counted.
# Shots: shots/sleepvote_*.png. Logs: shots/sleepvote_<role>.log. Ends SLEEPVOTE SUMMARY pass=N fail=M (+ GATE OK).
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots || exit 1
if ! timeout 300 "$G" --headless --path . --import >shots/sleepvote_import.log 2>&1; then
	echo "SLEEPVOTE FAIL import"
	echo "SLEEPVOTE SUMMARY pass=0 fail=1"
	exit 1
fi
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1920x1080x24")
fi
run() {
	local role=$1 profile=$2 port=$3 bus=$4
	shift 4
	timeout 720 "${RUN[@]}" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/sleepvote_qa.gd -- --role="$role" --profile="$profile" --mp-url="ws://127.0.0.1:$port" \
		--bus="$bus" --out=shots --seed="${SEED:-11}" "$@" >"shots/sleepvote_$role.log" 2>&1
}

# Run 1: normal hosting.
bus=$(mktemp -d "$PWD/shots/sv1.XXXXXX") || exit 1
run host 1 41730 "$bus" &
host=$!
sleep 4
run client 2 41730 "$bus" &
client=$!
run joiner 3 41730 "$bus"
joiner_status=$?
wait "$client"
client_status=$?
wait "$host"
host_status=$?

# Run 2: server mode.
P=41762
bus2=$(mktemp -d "$PWD/shots/sv2.XXXXXX") || exit 1
timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --create="Night Server" >shots/sleepvote_create.log 2>&1
ID=$(grep -a "^CHECK WORLD " shots/sleepvote_create.log | tr -d '\r' | awk '{print $3}')
srv_ok=0
if [ -n "$ID" ]; then
	timeout 900 "$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners --profile=5 \
		>shots/sleepvote_server.log 2>&1 &
	SRV=$!
	for _ in $(seq 1 180); do
		grep -aq "COLONY SERVER READY" shots/sleepvote_server.log && break
		kill -0 $SRV 2>/dev/null || break
		sleep 1
	done
	CODE=$(grep -a "COLONY SERVER READY" shots/sleepvote_server.log | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p' | head -1)
	if [ -n "$CODE" ]; then
		srv_ok=1
		printf '%s' "$CODE" >"$bus2/code"
		run sadmin 5 $P "$bus2" &
		sadmin=$!
		sleep 4
		run smia 6 $P "$bus2"
		smia_status=$?
		wait "$sadmin"
		sadmin_status=$?
	fi
	kill $SRV 2>/dev/null
	wait $SRV 2>/dev/null
fi

pass=0
fail=0
report() {
	local role=$1 status=$2 log="shots/sleepvote_$1.log"
	grep -E '^SLEEPVOTE (PASS|FAIL)|SCRIPT ERROR|Parse Error|at: ' "$log" | grep -vE '^   at: .*(drivers|servers|platform|core)/'
	pass=$((pass + $(grep -c '^SLEEPVOTE PASS ' "$log")))
	fail=$((fail + $(grep -c '^SLEEPVOTE FAIL ' "$log")))
	if ! grep -qx "SLEEPVOTE DONE $role" "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log" \
		|| { [ "$status" -ne 0 ] && ! grep -q '^SLEEPVOTE FAIL ' "$log"; }; then
		echo "SLEEPVOTE FAIL ${role}_run (exit $status)"
		tail -15 "$log"
		fail=$((fail + 1))
	fi
}
report host "$host_status"
report client "$client_status"
report joiner "$joiner_status"
if [ "$srv_ok" -eq 1 ]; then
	report sadmin "$sadmin_status"
	report smia "$smia_status"
	if grep -Eq 'SCRIPT ERROR|Parse Error' shots/sleepvote_server.log; then
		grep -E 'SCRIPT ERROR|Parse Error' shots/sleepvote_server.log | head -5
		echo "SLEEPVOTE FAIL server_errors"
		fail=$((fail + 1))
	fi
	if grep -aqE 'DESYNC|saw a desync' shots/sleepvote_server.log shots/sleepvote_sadmin.log shots/sleepvote_smia.log; then
		grep -aE 'DESYNC|saw a desync' shots/sleepvote_server.log shots/sleepvote_sadmin.log shots/sleepvote_smia.log | head -5
		echo "SLEEPVOTE FAIL server_desync"
		fail=$((fail + 1))
	fi
else
	tail -20 shots/sleepvote_create.log shots/sleepvote_server.log 2>/dev/null
	echo "SLEEPVOTE FAIL server_start (world '$ID')"
	fail=$((fail + 1))
fi
if grep -aqE 'DESYNC|saw a desync' shots/sleepvote_host.log shots/sleepvote_client.log shots/sleepvote_joiner.log; then
	grep -aE 'DESYNC|saw a desync' shots/sleepvote_host.log shots/sleepvote_client.log shots/sleepvote_joiner.log | head -5
	echo "SLEEPVOTE FAIL desync"
	fail=$((fail + 1))
fi
echo "SLEEPVOTE SUMMARY pass=$pass fail=$fail"
[ "$fail" -eq 0 ] || exit 1
echo "SLEEPVOTE GATE OK"
