#!/usr/bin/env bash
# Quit-time resource leak probe (cloudtest, Linux, editor binary). Runs the smoke's "world" run
# (--headless --no-title --seed=424242 --quit-after 4000 --music-first=5) from the project folder with --verbose, so
# Godot names every resource still in use at exit ("Resource still in use: <path> (<class>)"), RUNS times.
# Prints per run: exit code, the leak count line, the named resources, and the bad lines the export smoke counts.
# cloudtest --committed --timeout 20 --artifacts "leak_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_exit_leak.sh"
set -u
G=${G:-./Godot_v4.7.2-stable_linux.x86_64}
RUNS=${RUNS:-2}
mkdir -p leak_out
bash tools/godot_import.sh "$G" . leak_out/import.log || exit 1
echo "import exit: $?"
PAT="SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error"
NOISE="Unreferenced static string|leaked at exit|PagedAllocator"
LEAKS=0
for i in $(seq 1 "$RUNS"); do
	L=leak_out/world_$i.log
	S=$(date +%s)
	timeout 300 $G --headless --path . --verbose --no-title --seed=424242 --quit-after 4000 --music-first=5 >"$L" 2>&1
	E=$?
	echo "== run $i: exit=$E took $(( $(date +%s) - S )) s log_lines=$(wc -l <"$L")"
	grep -m1 "Project Colony: seed" "$L"
	grep -iE "resources still in use" "$L"
	grep -E "Resource still in use" "$L" | head -20
	echo "   smoke-counted bad lines: $(grep -iE "$PAT" "$L" | grep -vcE "$NOISE")"
	grep -iE "$PAT" "$L" | grep -vE "$NOISE" | head -10
	grep -qiE "resources still in use" "$L" && LEAKS=$((LEAKS + 1))
done

# net-left: the same question for a world server and a game that played on it: a server of its own, one friend (the server
# owner's key) in for 20 s, then a clean stop through that friend. NET=0 skips it.
report() {   # name log exit seconds
	echo "== $1: exit=$3 took $4 s"
	grep -aiE "resources still in use|instances were leaked" "$2"
	grep -aE "Resource still in use" "$2" | sort | uniq -c | head -60
	grep -aE "Leaked instance" "$2" | sed -E 's/:-?[0-9]+/:N/g' | sort | uniq -c | sort -rn | head -20
	echo "   smoke-counted bad lines: $(grep -aiE "$PAT" "$2" | grep -vcE "$NOISE")"
	grep -aqiE "resources still in use" "$2" && LEAKS=$((LEAKS + 1))
}
if [ "${NET:-1}" = 1 ]; then
	RUNS=$((RUNS + 2)); P=41797; SL=leak_out/server.log; JL=leak_out/friend.log
	ID=$(timeout 120 $G --headless --path . -s tools/server_join_check.gd -- --create="Leak Server" 2>&1 | grep -a "^CHECK WORLD " | awk '{print $3}')
	timeout 400 $G --headless --path . --verbose -- --server "$ID" --port=$P --name=Owner --civ=Owners >"$SL" 2>&1 &
	SRV=$!
	for _ in $(seq 1 240); do grep -aq "COLONY SERVER READY" "$SL" && break; kill -0 $SRV 2>/dev/null || break; sleep 0.5; done
	S=$(date +%s)
	timeout 200 $G --headless --path . --verbose -s tools/server_join_check.gd -- --join --port=$P --hold=20 --stop --timeout=120 >"$JL" 2>&1
	JE=$?; JT=$(( $(date +%s) - S )); S=$(date +%s)
	wait $SRV; SE=$?
	grep -a "^CHECK " "$JL"
	grep -aE "^COLONY SERVER STOPPED|Project Colony server: (stopping|saved)" "$SL"
	report "server (seconds = from the friend's end to its own)" "$SL" $SE $(( $(date +%s) - S ))
	report "friend" "$JL" $JE $JT
	sed -i -E 's/code=[^ ]+/code=hidden/g' "$SL" "$JL"
fi
echo "leak runs: $LEAKS of $RUNS"
