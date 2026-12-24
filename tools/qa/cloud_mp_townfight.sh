#!/usr/bin/env bash
# Lane join-5b: a fight in a civ's town between two real networked games (tools/qa/mp_townfight.gd). Needs xvfb.
# Output qa_out/mp_townfight/ (logs, shots). Judge by "TOWNFIGHT MP SUMMARY ... OK": every check passed, both roles done,
# at least 20 common checkpoints with 5 during the fight, none different, no script errors.
set -u
OUT=qa_out/mp_townfight
mkdir -p "$OUT"
G=./Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
run() {   # run <role> <profile>
	xvfb-run -a -s "-screen 0 2560x1600x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 --audio-driver Dummy \
		-s tools/qa/mp_townfight.gd -- --role="$1" --mode=story --out="$OUT" --profile="$2" --mp-url=ws://127.0.0.1:41730 \
		--cap=2100 >"$OUT/$1.log" 2>&1 &
	PIDS+=("$!")
}
PIDS=()
T0=$(date +%s)
run host 1
for _ in $(seq 1 900); do
	[ -f "$OUT/bus/late_go" ] && break
	kill -0 "${PIDS[0]}" 2>/dev/null || break
	sleep 1
done
[ -f "$OUT/bus/late_go" ] && run late 2
wait
echo "wall $(( $(date +%s) - T0 )) s"
grep -ah "MPQA CHECK\|MPQA FAIL\|MPQA DONE\|TFHOOK" "$OUT"/*.log | cut -c1-400
echo "=== notes ==="
grep -ah "MPQA NOTE" "$OUT"/*.log | grep -v " flag \|HITCH" | cut -c1-500 | tail -60
echo "=== errors ==="
grep -ahE -A2 "SCRIPT ERROR|Parse Error|Error calling method" "$OUT"/host.log "$OUT"/late.log 2>/dev/null | head -40 | cut -c1-300
E=$(cat "$OUT"/host.log "$OUT"/late.log 2>/dev/null | grep -acE "SCRIPT ERROR|Parse Error|Error calling method")
python3 - "$OUT" "$E" <<'PY'
import sys
out, errs = sys.argv[1], int(sys.argv[2])
cp, p, f, d = {"host": {}, "late": {}}, 0, 0, 0
for r in cp:
    try:
        lines = open(f"{out}/{r}.log", errors="replace").read().splitlines()
    except OSError:
        lines = []
    for l in lines:
        w = l.split()
        if l.startswith("TFCP ") and len(w) == 6:
            cp[r][int(w[2])] = (w[3], w[4], w[5])
        elif l.startswith("MPQA CHECK "):
            p += w[3] == "PASS"
            f += w[3] == "FAIL"
        elif l.startswith("MPQA FAIL"):
            f += 1
        elif l.startswith("MPQA DONE"):
            d += 1
both = sorted(set(cp["host"]) & set(cp["late"]))
bad = [u for u in both if cp["host"][u] != cp["late"][u]]
fight = [u for u in both if cp["host"][u][2] == "1"]
for u in bad[:5]:
    print("DIFFERENT turn", u, "host", cp["host"][u], "late", cp["late"][u])
if both:
    print("last common checkpoint: turn", both[-1], "host", cp["host"][both[-1]], "late", cp["late"][both[-1]])
ok = f == 0 and p > 0 and d == 2 and errs == 0 and not bad and len(both) >= 20 and len(fight) >= 5
print(f"TOWNFIGHT MP SUMMARY pass {p} fail {f} done-roles {d} checkpoints {len(both)} in-fight {len(fight)} different {len(bad)} script errors {errs} {'OK' if ok else 'BAD'}")
sys.exit(0 if ok else 1)
PY
