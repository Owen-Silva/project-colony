#!/usr/bin/env bash
# Real host + client, then single player. Collect shots/mptab_*.png and the three role logs.
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
mkdir -p shots || exit 1
if ! timeout 300 "$G" --headless --path . --import >shots/mptab_import.log 2>&1; then
	echo "MPTAB FAIL import"
	echo "MPTAB SUMMARY pass=0 fail=1"
	exit 1
fi
RUN=()
if command -v xvfb-run >/dev/null 2>&1; then
	RUN=(xvfb-run -a -s "-screen 0 1920x1080x24")
fi
bus=$(mktemp -d "$PWD/shots/mptab.XXXXXX") || exit 1
run() {
	local role=$1 profile=$2
	shift 2
	timeout 360 "${RUN[@]}" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/mptab_qa.gd -- --role="$role" --profile="$profile" --mp-url=ws://127.0.0.1:41730 \
		--bus="$bus" --out=shots --seed="${SEED:-11}" "$@" >"shots/mptab_$role.log" 2>&1
}

run host 1 &
host=$!
sleep 4
run client 2
client_status=$?
wait "$host"
host_status=$?
run solo 3 --no-title
solo_status=$?

# Count all roles once. A crash, timeout or missing completion line also fails the gate.
pass=0
fail=0
report() {
	local role=$1 status=$2 log="shots/mptab_$1.log"
	grep -E '^MPTAB (PASS|FAIL)|SCRIPT ERROR|Parse Error|ERROR:|at: ' "$log"
	pass=$((pass + $(grep -c '^MPTAB PASS ' "$log")))
	fail=$((fail + $(grep -c '^MPTAB FAIL ' "$log")))
	if ! grep -qx "MPTAB DONE $role" "$log" || grep -Eq 'SCRIPT ERROR|Parse Error' "$log" \
		|| { [ "$status" -ne 0 ] && ! grep -q '^MPTAB FAIL ' "$log"; }; then
		echo "MPTAB FAIL ${role}_run (exit $status)"
		fail=$((fail + 1))
	fi
}
report host "$host_status"
report client "$client_status"
report solo "$solo_status"
echo "MPTAB SUMMARY pass=$pass fail=$fail"
[ "$fail" -eq 0 ] || exit 1
echo "MPTAB GATE OK"
