#!/usr/bin/env bash
# SPACE screens with two players (tools/qa/mp_space.gd): the host flies to the other planet and back, his friend watches.
# Output shots/mp_space/ (logs, shots); summary line "MPQA SUMMARY mode space ...", then "MPSPACE GATE OK|BAD".
set -u
OUT=shots/mp_space
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
fi
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
URL=ws://127.0.0.1:41730   # net/session.gd PORT: a host always listens there
run() {   # run <role> <profile>; with LAND_PROBE=1 each game has its own cache of driver programs, one file each, so they can be counted
	[ "${LAND_PROBE:-}" = 1 ] && export MESA_DISK_CACHE_MULTI_FILE=true MESA_SHADER_CACHE_DIR=/tmp/mesa_$1 && mkdir -p "/tmp/mesa_$1"
	xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/mp_space.gd -- --role="$1" --mode=story --out="$OUT" --profile="$2" --mp-url="$URL" \
		--cap=2400 >"$OUT/$1.log" 2>&1 &
	PIDS+=("$!")
	echo "started $1 profile $2 pid $!"
}
PIDS=()
T0=$(date +%s)
run host 1
for _ in $(seq 1 1200); do
	[ -f "$OUT/bus/late_go" ] && break
	[ -f "$OUT/bus/end" ] && break
	kill -0 "${PIDS[0]}" 2>/dev/null || break
	sleep 1
done
[ -f "$OUT/bus/late_go" ] && run late 2
wait
echo "wall $(( $(date +%s) - T0 )) s"
echo "=== checks ==="
grep -h "MPQA CHECK\|MPQA FAIL\|MPQA DONE" "$OUT"/*.log
echo "=== notes ==="
grep -h "MPQA NOTE" "$OUT"/*.log | grep -v " flag " | cut -c1-500
[ "${LAND_PROBE:-}" = 1 ] && echo "=== the first landing ===" && grep -h "^LANDP" "$OUT/host.log" | cut -c1-900 | head -60
echo "=== errors ==="
grep -h "SCRIPT ERROR\|ERROR:\|Parse Error" "$OUT"/*.log | sort | uniq -c | sort -rn | head -30
CHK=$(grep -ho "MPQA CHECK .*" "$OUT"/*.log)
P=$(printf '%s\n' "$CHK" | awk '$4=="PASS"' | grep -c .)
F=$(printf '%s\n' "$CHK" | awk '$4=="FAIL"' | grep -c .)
F=$(( F + $(grep -h "MPQA FAIL" "$OUT"/*.log | grep -c .) ))
D=$(cat "$OUT"/*.log | grep -c "MPQA DONE")
R=$(grep -h "fell out of step\|MPQA NOTE .*reloaded" "$OUT"/*.log | grep -c .)      # one reload of a player's world = bad
echo "reloads told to a player: $R"
echo "MPQA SUMMARY mode space pass $P fail $F done-roles $D"
[ "$F" = 0 ] && [ "$D" = 2 ] && [ "$R" = 0 ] && ! grep -q "SCRIPT ERROR" "$OUT"/*.log && echo "MPSPACE GATE OK" || echo "MPSPACE GATE BAD"
