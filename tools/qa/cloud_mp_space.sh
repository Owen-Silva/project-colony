#!/usr/bin/env bash
# SPACE screens with two players (tools/qa/mp_space.gd): the host flies to the other planet and back, his friend watches.
# Output shots/mp_space/ (logs, shots); summary line "MPQA SUMMARY mode space ...", then "MPSPACE GATE OK|BAD".
# LAND_PROBE=1 makes the table first. Add LAND_AB=1 to omit only g on the host and keep it on the friend.
set -u
OUT=shots/mp_space
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
fi
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
if [ "${LAND_PROBE:-}" = 1 ]; then
	bash tools/qa/cloud_land_finger.sh imported || exit 1
	COLD=$(mktemp -d "$PWD/.godot/mp_space.XXXXXXXX") || exit 1
fi
URL=ws://127.0.0.1:41730   # net/session.gd PORT: a host always listens there
run() {   # run <role> <profile>; with LAND_PROBE=1 each game has its own cache of driver programs, one file each, so they can be counted
	if [ "${LAND_PROBE:-}" = 1 ]; then
		export XDG_DATA_HOME="$COLD/$1/data" XDG_CACHE_HOME="$COLD/$1/cache" XDG_CONFIG_HOME="$COLD/$1/config"
		export MESA_DISK_CACHE_MULTI_FILE=true MESA_SHADER_CACHE_DIR="$COLD/$1/mesa" COLONY_PREWARM_LOG=1
		mkdir -p "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$MESA_SHADER_CACHE_DIR" || exit 1
		if [ "${LAND_AB:-}" = 1 ]; then
			if [ "$1" = host ]; then export COLONY_PREWARM_SWATCH=toswflb; else unset COLONY_PREWARM_SWATCH; fi
		fi
	fi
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
if [ "${LAND_PROBE:-}" = 1 ]; then
	for role in host late; do
		echo "=== first landing $role ==="
		awk '
			NR == FNR {
				if ($1 == "FINGER") {
					name[$3] = $2
					by_size[$3,$4] = $2
				}
				next
			}
			/^SWATCH|^LANDP (first landing:|touchdown|LONG|MASK|CACHE)/ { print }
			/^LANDP BEFORE/ && by_size[$3,$4] ~ /^grade[.]L8/ { print "LANDP WARM", by_size[$3,$4], $3, $4 }
			/^LANDP CACHE (new|grew)/ {
				hit = by_size[$4,$7]
				if (!hit) hit = (name[$4] ? "size-mismatch" : "unknown")
				print "LANDP MATCH", hit, $4, $7
			}
		' shots/land_finger/log.txt "$OUT/$role.log"
	done
fi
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
