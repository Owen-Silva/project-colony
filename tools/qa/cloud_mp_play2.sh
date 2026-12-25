#!/usr/bin/env bash
# Lane play-1216: 2-player real-input session (tools/qa/mp_play2.gd): host plays alone LATE seconds, then a late joiner
# joins the running world; host writes her a letter through the real Letters UI; build picker Outpost/Dock notes.
# Output qa_out/mp_play2/ (logs, shots); summary line "MPQA SUMMARY mode play2 ...".
set -u
LATE=${LATE:-240}
OUT=qa_out/mp_play2
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q -o g.zip
fi
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
timeout 120 "$G" --headless --path . --check-only -s "${SCRIPT:-tools/qa/mp_play2.gd}" >"$OUT/parse.log" 2>&1
if grep -q "Parse Error" "$OUT/parse.log"; then grep -A1 "Parse Error" "$OUT/parse.log"; echo "PARSE BAD, nothing played"; exit 1; fi
echo "PARSE OK"
URL=ws://127.0.0.1:41730
run() {   # run <role> <profile>
	xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
		-s "${SCRIPT:-tools/qa/mp_play2.gd}" -- --role="$1" --mode=story --out="$OUT" --profile="$2" --mp-url="$URL" --late="$LATE" \
		--cap="${CAP:-2400}" >"$OUT/$1.log" 2>&1 &
	PIDS+=("$!")
	echo "started $1 profile $2 pid $!"
}
PIDS=()
T0=$(date +%s)
run host 1
for _ in $(seq 1 $((LATE + 900))); do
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
echo "=== errors ==="
grep -h "SCRIPT ERROR\|ERROR:\|Parse Error" "$OUT"/*.log | sort | uniq -c | sort -rn | head -30
CHK=$(grep -ho "MPQA CHECK .*" "$OUT"/*.log)
P=$(printf '%s\n' "$CHK" | awk '$4=="PASS"' | grep -c .)
F=$(printf '%s\n' "$CHK" | awk '$4=="FAIL"' | grep -c .)
F=$(( F + $(grep -h "MPQA FAIL" "$OUT"/*.log | grep -c .) ))
D=$(cat "$OUT"/*.log | grep -c "MPQA DONE")
echo "MPQA SUMMARY mode play2 pass $P fail $F done-roles $D"
