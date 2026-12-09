#!/usr/bin/env bash
# Lane lockstep: two game instances (host + guest) over a localhost WebSocket in ONE cloud job (tools/lockstep_duo.gd).
# The host builds a real colony (balance player + bot), the guest joins mid-game, both play scripted commands for
# MINUTES game minutes after the join (fast, no real-time pacing), the guest stalls once (the host must wait) and
# leaves + rejoins once. Judge: "DUO VERDICT ok" = every hash checkpoint both logged is equal, 0 desyncs, both ended
# cleanly; anything else prints "DUO VERDICT BAD" and exits 1. Logs: duo_out/host.log, duo_out/client.log.
# cloudtest --committed --timeout 40 --artifacts "duo_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_lockstep_duo.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
MIN=${MINUTES:-32}
START=${START:-survival}    # START=town: the sandbox's developed, chartered town (economy running)
OUT=duo_out
rm -rf "$OUT"; mkdir -p "$OUT"
$G --headless --path . --import >"$OUT/import.log" 2>&1
git log --oneline -1
$G --headless --path . -s tools/lockstep_duo.gd -- --mp --role=host --minutes="$MIN" --start="$START" --out="$OUT" >"$OUT/host.log" 2>&1 &
HP=$!
sleep 3
$G --headless --path . -s tools/lockstep_duo.gd -- --mp --role=client --out="$OUT" >"$OUT/client.log" 2>&1 &
CP=$!
wait $HP; HE=$?
wait $CP; CE=$?
echo "host exit $HE, client exit $CE"
grep -h -E "^DUO (host up|guest in|joined|client|finish|end|desync|ended)|^MP " "$OUT/host.log" "$OUT/client.log" | head -40
echo "script errors: $(cat "$OUT/host.log" "$OUT/client.log" | grep -c 'SCRIPT ERROR')"
grep -h -A3 "SCRIPT ERROR" "$OUT/host.log" "$OUT/client.log" | head -20
python3 - "$OUT" "$HE" "$CE" <<'PY'
import re, sys, os
out, he, ce = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def cps(name):
    d = {}
    for line in open(os.path.join(out, name), errors="replace"):
        m = re.match(r"DUO cp u=(\d+) tick=(\d+) h=(-?\d+)", line)
        if m:
            d[int(m.group(1))] = (int(m.group(2)), m.group(3))
    return d
h, c = cps("host.log"), cps("client.log")
both = sorted(set(h) & set(c))
bad = [u for u in both if h[u] != c[u]]
txt = open(os.path.join(out, "host.log"), errors="replace").read() + open(os.path.join(out, "client.log"), errors="replace").read()
desyncs = txt.count("DUO desync")
errs = txt.count("SCRIPT ERROR")
span = (h[both[0]][0], h[both[-1]][0]) if both else (0, 0)
print("DUO checkpoints host %d, client %d, compared %d, equal %d, different %d; ticks %d..%d (%.1f game min compared)" % (
    len(h), len(c), len(both), len(both) - len(bad), len(bad), span[0], span[1], (span[1] - span[0]) / 1800.0))
if bad:
    print("DUO first difference at turn %d: host %s client %s" % (bad[0], h[bad[0]], c[bad[0]]))
ok = he == 0 and ce == 0 and not bad and desyncs == 0 and errs == 0 and len(both) > 100
print("DUO desyncs %d, script errors %d" % (desyncs, errs))
print("DUO VERDICT %s" % ("ok" if ok else "BAD"))
sys.exit(0 if ok else 1)
PY
