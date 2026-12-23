#!/usr/bin/env bash
# Space over a real server (lane space-wire): one headless server process and three headless clients (tools/space_gate.gd)
# play TURNS turns (36000 = 20 minutes at the server's 30 a second): one flies to the other planet and back, three times,
# one joins while the first ship is on its way, one stays. The hashes and what each of them sees must be the same all along.
# Prints one summary line: SPACE GATE OK ...  or  SPACE GATE BAD <why> (exit 1). Logs: space_out/*.log
# cloudtest --committed --timeout 60 --setup "$SH" --artifacts "space_out/**" -- "bash tools/cloud_space_gate.sh"
set -u
G=${G:-$PWD/Godot_v4.7.2-stable_linux.x86_64}
O=space_out
P=41771
TURNS=${TURNS:-36000}
rm -rf $O; mkdir -p $O
[ -x "$G" ] || { echo "SPACE GATE BAD no Godot at $G"; exit 1; }
bash tools/godot_import.sh "$G" . $O/import.log || { echo "SPACE GATE BAD import"; exit 1; }
RUN="$G --headless --path . -s tools/space_gate.gd -- --port=$P --out=$O --turns=$TURNS"
timeout 300 $RUN --role=make >$O/make.log 2>&1
ID=$(grep -a "^SG WORLD " $O/make.log | awk '{print $3}')
[ -n "$ID" ] || { tail -20 $O/make.log; echo "SPACE GATE BAD no world"; exit 1; }
timeout 3300 "$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >$O/server.log 2>&1 &
SRV=$!
for _ in $(seq 1 180); do
	grep -aq "COLONY SERVER READY" $O/server.log && break
	kill -0 $SRV 2>/dev/null || break
	sleep 1
done
CODE=$(grep -a "COLONY SERVER READY" $O/server.log | sed -n 's/.* code=\([^ ]*\).*/\1/p')
[ -n "$CODE" ] || { tail -20 $O/server.log; kill $SRV; echo "SPACE GATE BAD the server did not start"; exit 1; }
timeout 3200 $RUN --role=a >$O/a.log 2>&1 & A=$!
sleep 2
timeout 3200 $RUN --role=b --code="$CODE" --profile=2 >$O/b.log 2>&1 & B=$!
timeout 3200 $RUN --role=c --code="$CODE" --profile=3 >$O/c.log 2>&1 & C=$!
wait $C
grep -aq "^SG fail: no cue" $O/c.log && kill $A $B 2>/dev/null      # no ship ever left: the rest proves nothing
wait $A; wait $B
for _ in $(seq 1 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done
kill $SRV 2>/dev/null
grep -ahE "^SG (pads|in|step|fail|desync|end|proof)" $O/a.log $O/b.log $O/c.log | cut -c1-400
grep -aHnE "SCRIPT ERROR|Parse Error|Compile Error|Program crashed|^ERROR:|DESYNC|RESYNC" $O/*.log | head -20
python3 - $O "$TURNS" <<'PY'
import re, sys
o, turns = sys.argv[1], int(sys.argv[2])
L = {k: open("%s/%s.log" % (o, k), errors="replace").read() for k in ("server", "a", "b", "c")}
bad, n = [], {}
for what, rx in (("cp", r"^SG cp u=(\d+) (.*)$"), ("st", r"^SG st u=(\d+) (.*)$")):
    m = {k: dict((int(u), v) for u, v in re.findall(rx, L[k], re.M)) for k in "abc"}
    for x in "ac":
        both = sorted(set(m[x]) & set(m["b"]))
        off = [u for u in both if m[x][u] != m["b"][u]]
        n[what + x] = len(both)
        print("SG compared %s %s/b: %d, different %d" % (what, x, len(both), len(off)))
        if off:
            bad.append("%s of %s and b differ at turn %d: %s | %s" % (what, x, off[0], m[x][off[0]][:300], m["b"][off[0]][:300]))
        if len(both) < 20:
            bad.append("only %d %s compared %s/b" % (len(both), what, x))
for k in L:
    if re.search(r"SCRIPT ERROR|Parse Error|Compile Error|Program crashed|DESYNC|RESYNC", L[k]):
        bad.append("errors or a desync in %s.log" % k)
for k in "abc":
    if "SG proof role=%s ok" % k not in L[k]:
        bad.append("client %s: %s" % (k, (re.findall(r"^SG proof.*$", L[k], re.M) or ["no proof line"])[-1][:300]))
if not re.search(r"^SG in role=c .*on the way", L["c"], re.M):
    bad.append("c did not join while the ship was on its way")
steps = [s for s in ("launch", "there", "fly home", "asleep", "woken", "asleep again")]
for s in steps:
    if len(re.findall(r"^SG step trip=\d+ %s turn" % s, L["a"], re.M)) < 2:
        bad.append("a did '%s' less than twice" % s)
if len(re.findall(r"^SG in role=a", L["a"], re.M)) < 2:
    bad.append("a never came back")
e = re.search(r"^SG end role=b .*first=(\d+) last=(\d+)", L["b"], re.M)
played = int(e.group(2)) - int(e.group(1)) if e else 0
if played < turns - 1000:
    bad.append("b played %d turns" % played)
for x in bad:
    print("SG bad: " + x)
print("SPACE GATE BAD %d problems, first: %s" % (len(bad), bad[0][:300]) if bad else
    "SPACE GATE OK turns=%d checkpoints equal a/b %d c/b %d, looks equal a/b %d c/b %d" % (played, n["cpa"], n["cpc"], n["sta"], n["stc"]))
sys.exit(1 if bad else 0)
PY
