#!/usr/bin/env bash
# Lane lockstep (MP-NET): two game instances (host + guest) over a localhost WebSocket in ONE cloud job
# (tools/lockstep_duo.gd). The host builds a real colony (balance player + bot for colony 0) and grants every WORLD
# request; the guest joins mid-game as a NEW colony (its pid from the welcome), both play scripted commands for MINUTES
# game minutes after the join (fast, no real-time pacing), the guest stalls once (the host must wait), leaves and
# rejoins with the same key (same pid and colony, hero back, no code). Judge: "DUO VERDICT ok" = every hash checkpoint
# both logged is equal (> 100 compared), 0 desyncs, 0 script errors, both exit 0, grants > 0, the rejoin proof on both
# machines, 2 colonies, the per-player lines (pop, stock, buildings) and every common state sample equal between the
# logs; anything else prints "DUO VERDICT BAD" and exits 1. Logs: duo_out/host.log, duo_out/client.log.
# Downloads Godot 4.7.2 itself (Linux or Windows Git Bash).
# Linux:   cloudtest --committed --timeout 60 --artifacts "duo_out/**" -- "bash tools/cloud_lockstep_duo.sh"
# Windows: cloudtest --committed --os windows --timeout 60 --artifacts "duo_out/**" -- "bash tools/cloud_lockstep_duo.sh"
# Env: MINUTES (60), START (survival | town), WALL_MIN (wall-clock limit per process, 52). A 60-minute run takes ~2 min.
set -u
MIN=${MINUTES:-60}
START=${START:-survival}    # START=town: the sandbox's developed, chartered town (economy running)
OUT=duo_out
rm -rf "$OUT"; mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64; WALL=${WALL_MIN:-52} ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe; WALL=${WALL_MIN:-52} ;;
	*) echo "unknown OS $(uname -s)"; echo "DUO VERDICT BAD"; exit 1 ;;
esac
PY=python3
command -v python3 >/dev/null 2>&1 && python3 -c "" >/dev/null 2>&1 || PY=python
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "DUO VERDICT BAD"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		$PY -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "DUO VERDICT BAD"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G python=$PY minutes=$MIN wall_min=$WALL"
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
T0=$(date +%s)
"$G" --headless --path . -s tools/lockstep_duo.gd -- --mp --role=host --minutes="$MIN" --start="$START" --out="$OUT" --wall_min="$WALL" >"$OUT/host.log" 2>&1 &
HP=$!
sleep 3
"$G" --headless --path . -s tools/lockstep_duo.gd -- --mp --role=client --out="$OUT" --wall_min="$WALL" >"$OUT/client.log" 2>&1 &
CP=$!
wait $HP; HE=$?
wait $CP; CE=$?
echo "host exit $HE, client exit $CE, wall $(( $(date +%s) - T0 )) s"
grep -h -E "^DUO (host up|guest|joined|client|target|finish|end|desync|ended|rejoin|grants|info|player |players|hash_us|proof)|^MP " "$OUT/host.log" "$OUT/client.log" | head -60
echo "script errors: $(cat "$OUT/host.log" "$OUT/client.log" | grep -c 'SCRIPT ERROR')"
grep -h -A3 "SCRIPT ERROR" "$OUT/host.log" "$OUT/client.log" | head -20
$PY - "$OUT" "$HE" "$CE" <<'PYEOF'
import re, sys, os
out, he, ce = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def read(name):
    return open(os.path.join(out, name), errors="replace").read()
ht, ct = read("host.log"), read("client.log")
def cps(txt):
    d = {}
    for m in re.finditer(r"^DUO cp u=(\d+) tick=(\d+) h=(-?\d+)", txt, re.M):
        d[int(m.group(1))] = (int(m.group(2)), m.group(3))
    return d
def samples(txt):
    d = {}
    for m in re.finditer(r"^DUO pl u=(\d+) pid=(\d+) tick=(\d+) (.*)$", txt, re.M):
        d.setdefault(int(m.group(1)), {})[int(m.group(2))] = (m.group(3), m.group(4).strip())
    return d
def players(txt):
    d = {}
    for m in re.finditer(r"^DUO player pid=(\d+) (.*) u=(\d+) cmds=(\d+)$", txt, re.M):
        d[int(m.group(1))] = (m.group(2).strip(), int(m.group(3)))
    return d
fails = []
h, c = cps(ht), cps(ct)
both = sorted(set(h) & set(c))
bad = [u for u in both if h[u] != c[u]]
span = (h[both[0]][0], h[both[-1]][0]) if both else (0, 0)
print("DUO checkpoints host %d, client %d, compared %d, equal %d, different %d; ticks %d..%d (%.1f game min compared)" % (
    len(h), len(c), len(both), len(both) - len(bad), len(bad), span[0], span[1], (span[1] - span[0]) / 1800.0))
if bad:
    print("DUO first difference at turn %d: host %s client %s" % (bad[0], h[bad[0]], c[bad[0]]))
    fails.append("checkpoints differ")
if len(both) <= 100:
    fails.append("only %d checkpoints compared" % len(both))
desyncs = (ht + ct).count("DUO desync")
errs = (ht + ct).count("SCRIPT ERROR")
if desyncs: fails.append("%d desync lines" % desyncs)
if errs: fails.append("%d script errors" % errs)
if he != 0 or ce != 0: fails.append("exit host %d client %d" % (he, ce))
# grants
m = re.search(r"^DUO grants (\d+)", ht, re.M)
if not m or int(m.group(1)) <= 0: fails.append("no grants")
# rejoin proof
mh = re.search(r"^DUO rejoin pid (-?\d+) -> (-?\d+), present_away=(\w+) present_back=(\w+)", ht, re.M)
mc = re.search(r"^DUO rejoin pid (-?\d+) -> (-?\d+), present_away=\S+ present_back=(\w+)", ct, re.M)
if not mh or mh.group(1) != mh.group(2) or int(mh.group(1)) < 1 or mh.group(3) != "false" or mh.group(4) != "true":
    fails.append("host rejoin proof: %s" % (mh.group(0) if mh else "missing"))
if not mc or mc.group(1) != mc.group(2) or mc.group(3) != "true":
    fails.append("client rejoin proof: %s" % (mc.group(0) if mc else "missing"))
if mh and mc and mh.group(1) != mc.group(1):
    fails.append("host and client disagree on the guest pid (%s vs %s)" % (mh.group(1), mc.group(1)))
mi = re.search(r"^DUO info colonies=(\d+) guest_online=(\w+)", ht, re.M)
if not mi or mi.group(1) != "2" or mi.group(2) != "true":
    fails.append("host players_info: %s" % (mi.group(0) if mi else "missing"))
for nm, txt in (("host", ht), ("client", ct)):
    mp = re.search(r"^DUO players n=(\d+)", txt, re.M)
    if not mp or mp.group(1) != "2": fails.append("%s players: %s" % (nm, mp.group(0) if mp else "missing"))
    if not re.search(r"^DUO proof role=\w+ ok", txt, re.M): fails.append("%s proof not ok" % nm)
# per-player lines (the last sample turn on each side) and every common state sample
ph, pc = players(ht), players(ct)
if len(ph) != 2 or len(pc) != 2:
    fails.append("player lines host %d client %d" % (len(ph), len(pc)))
for pid in sorted(set(ph) | set(pc)):
    a, b = ph.get(pid), pc.get(pid)
    if a is None or b is None or a != b:
        fails.append("player %d differs: host %s client %s" % (pid, a, b))
sh, sc = samples(ht), samples(ct)
common = sorted(set(sh) & set(sc))
sbad = [u for u in common if sh[u] != sc[u]]
mr = re.search(r"^DUO client rejoined at turn (\d+)", ct, re.M)
after = [u for u in common if mr and u >= int(mr.group(1))]
print("DUO samples host %d, client %d, compared %d (after the rejoin %d), different %d" % (len(sh), len(sc), len(common), len(after), len(sbad)))
if sbad:
    print("DUO first sample difference at turn %d: host %s client %s" % (sbad[0], sh[sbad[0]], sc[sbad[0]]))
    fails.append("samples differ")
if not after: fails.append("no state sample compared after the rejoin")
print("DUO desyncs %d, script errors %d" % (desyncs, errs))
for f in fails:
    print("DUO fail: " + f)
print("DUO VERDICT %s" % ("BAD" if fails else "ok"))
sys.exit(1 if fails else 0)
PYEOF
