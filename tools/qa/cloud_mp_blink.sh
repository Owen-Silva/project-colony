#!/usr/bin/env bash
# lane join-hitch: pictures of a friend joining (tools/qa/mp_blink.gd): host, alice and late, three real games.
# Judge by "MPQA SUMMARY mode blink", 0 errors, then LOOK at qa_out/mp_blink/shots/blink_*.png.
set -u
LATE=${LATE:-20}   # SOLO=1: first two single player landings, alone on the machine; SOLO=only: just those
OUT=${OUT:-qa_out/mp_blink}
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
fi
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
URL=ws://127.0.0.1:41730
run() {   # run <role> <profile>
	xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s tools/qa/mp_blink.gd -- --role="$1" --mode=story --out="$OUT" --profile="$2" --mp-url="$URL" --late="$LATE" \
		--cap=2400 >"$OUT/$1.log" 2>&1 &
	PIDS+=("$!")
	echo "started $1 profile $2 pid $!"
}
PIDS=()
T0=$(date +%s)
if [ -n "${SOLO:-}" ]; then run solo 4; wait; fi
if [ "${SOLO:-}" != only ]; then
	run host 1
	run alice 2
	run late 3
	wait
fi
echo "wall $(( $(date +%s) - T0 )) s"
echo "=== checks ==="
grep -h "MPQA CHECK\|MPQA FAIL\|MPQA DONE" "$OUT"/*.log
echo "=== notes ==="
grep -h "MPQA NOTE" "$OUT"/*.log | grep -v " flag " | cut -c1-500
echo "=== errors ==="
grep -h "Error calling method\|SCRIPT ERROR\|ERROR:\|Parse Error" "$OUT"/*.log | sort | uniq -c | sort -rn | head -30
CHK=$(grep -ho "MPQA CHECK .*" "$OUT"/*.log)
P=$(printf '%s\n' "$CHK" | awk '$4=="PASS"' | grep -c .)
F=$(printf '%s\n' "$CHK" | awk '$4=="FAIL"' | grep -c .)
F=$(( F + $(grep -h "MPQA FAIL" "$OUT"/*.log | grep -c .) ))
D=$(cat "$OUT"/*.log | grep -c "MPQA DONE")
echo "MPQA SUMMARY mode blink pass $P fail $F done-roles $D"
