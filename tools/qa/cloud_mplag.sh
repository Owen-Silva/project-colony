#!/usr/bin/env bash
# Lane v021-mp-lag: multiplayer input latency and a ping-varying desync soak, two real game instances in ONE cloud job.
# The host listens on PORT; tools/qa/mplag_proxy.py listens on PORT+1 and delays every byte by RTT/2 (+- jitter) both
# ways; the guest joins through the proxy. Real-time turns, 60 frames a second (tools/qa/mplag_probe.gd).
# MODE=probe (default): for each round trip in RTTS ("0 60 150") both sides press "move" from rest every ~1.5 s for
#   SECS seconds; prints per side the time until my hero's drawn position moves (sim_ms) and until the hero actually
#   drawn moves (vis_ms: with the own-hero prediction when game/hero_predict.gd exists). "MPLAG SUMMARY" table at the end.
# MODE=soak: one game of SOAK_SECS seconds (720) with both sides running the scripted bot plus random walking while the
#   ping changes every STEP seconds (45) through a schedule with jitter; judge "MPLAG SOAK ok": every common hash
#   checkpoint equal (> 150 compared), 0 desyncs, 0 resyncs, every PLAYER command each side sent ran on both machines,
#   the host's input delay went up and down at least twice each, >= 10 game minutes, no script errors, both exit 0.
# Downloads Godot 4.7.2 itself (Linux or Windows Git Bash).
# cloudtest --committed --timeout 60 --artifacts "mplag_out/**" -- "bash tools/qa/cloud_mplag.sh"
# cloudtest --committed --timeout 60 --artifacts "mplag_out/**" -- "MODE=soak bash tools/qa/cloud_mplag.sh"
set -u
MODE=${MODE:-probe}
RTTS=${RTTS:-"0 60 150"}
SECS=${SECS:-40}
SOAK_SECS=${SOAK_SECS:-720}
STEP=${STEP:-45}
PORT=${PORT:-41760}
OUT=mplag_out
rm -rf "$OUT"; mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "unknown OS $(uname -s)"; echo "MPLAG VERDICT BAD"; exit 1 ;;
esac
PY=python3
command -v python3 >/dev/null 2>&1 && python3 -c "" >/dev/null 2>&1 || PY=python
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "MPLAG VERDICT BAD"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		$PY -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "MPLAG VERDICT BAD"; exit 1; }
echo "os=$OSN arch=$(uname -m) cpus=$(nproc 2>/dev/null) godot=$G python=$PY mode=$MODE"
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1

# run_pair TAG SECS MODE: proxy + host + client; logs in $OUT/TAG/
run_pair() {
	local tag=$1 secs=$2 mode=$3 d=$OUT/$1
	mkdir -p "$d"
	"$PY" tools/qa/mplag_proxy.py $((PORT + 1)) "$PORT" "$d/ctrl" >"$d/proxy.log" 2>&1 &
	local PP=$!
	"$G" --headless --path . -s tools/qa/mplag_probe.gd -- --role=host --port="$PORT" --out="$d" --secs="$secs" --mode="$mode" --tag="$tag" >"$d/host.log" 2>&1 &
	local HP=$!
	sleep 3
	"$G" --headless --path . -s tools/qa/mplag_probe.gd -- --role=client --url="ws://127.0.0.1:$((PORT + 1))" --out="$d" --secs="$secs" --mode="$mode" --tag="$tag" >"$d/client.log" 2>&1 &
	local CP=$!
	wait $HP; local HE=$?
	wait $CP; local CE=$?
	kill $PP 2>/dev/null; wait $PP 2>/dev/null
	echo "$HE $CE" >"$d/exit"
	echo "[$tag] host exit $HE, client exit $CE"
	grep -h -E "^MPLAG (host up|client joining|joined|start|result|soak|error|desync|resynced)" "$d/host.log" "$d/client.log" | head -12
	echo "[$tag] script errors: $(cat "$d/host.log" "$d/client.log" | grep -c 'SCRIPT ERROR')"
	grep -h -A3 "SCRIPT ERROR" "$d/host.log" "$d/client.log" | head -12
	PORT=$((PORT + 2))
}

T0=$(date +%s)
if [ "$MODE" = "soak" ]; then
	mkdir -p "$OUT/soak"
	echo "5 2" >"$OUT/soak/ctrl"
	( sleep 15
	  for p in "30 10" "75 20" "10 3" "100 30" "15 5" "50 15" "120 25" "5 2" "40 10" "90 20" "10 3" "60 15" "20 5" "150 30" "5 2" "70 20"; do
		echo "$p" >"$OUT/soak/ctrl"; echo "$(( $(date +%s) - T0 )) s: one-way $p" >>"$OUT/soak/schedule.log"; sleep "$STEP"
	  done ) &
	SP=$!
	run_pair soak "$SOAK_SECS" soak
	kill $SP 2>/dev/null
	cat "$OUT/soak/schedule.log" 2>/dev/null | head -20
else
	for r in $RTTS; do
		mkdir -p "$OUT/rtt$r"
		echo "$((r / 2)) 0" >"$OUT/rtt$r/ctrl"
		run_pair "rtt$r" "$SECS" probe
	done
fi
echo "wall $(( $(date +%s) - T0 )) s"

"$PY" - "$OUT" "$MODE" <<'PYEOF'
import re, sys, os
out, mode = sys.argv[1], sys.argv[2]
def read(p):
    try:
        return open(p, errors="replace").read()
    except Exception:
        return ""
fails = []
def kv(line):
    return dict(re.findall(r"(\w+)=(\S+)", line))
if mode != "soak":
    print("MPLAG SUMMARY (ms from the press until my hero moves on screen; sim = the agreed world drawn, vis = what is drawn)")
    print("%-8s %-6s %4s %8s %8s %8s %8s %8s %8s %5s %5s %5s" % ("rtt", "role", "n", "sim_med", "sim_mean", "sim_p90", "vis_med", "vis_mean", "vis_p90", "delay", "ping", "block"))
    for tag in sorted(os.listdir(out)):
        d = os.path.join(out, tag)
        if not tag.startswith("rtt") or not os.path.isdir(d):
            continue
        for role in ("host", "client"):
            txt = read(os.path.join(d, role + ".log"))
            m = re.search(r"^MPLAG result (.*)$", txt, re.M)
            if not m:
                fails.append("%s %s: no result line" % (tag, role)); continue
            r = kv(m.group(1))
            print("%-8s %-6s %4s %8s %8s %8s %8s %8s %8s %5s %5s %5s" % (tag, role, r["n"], r["sim_med"], r["sim_mean"], r["sim_p90"], r["vis_med"], r["vis_mean"], r["vis_p90"], r["d_end"], r["ping"], r["blocked"]))
            if int(r["n"]) < 5: fails.append("%s %s: only %s presses" % (tag, role, r["n"]))
            if txt.count("SCRIPT ERROR"): fails.append("%s %s: script errors" % (tag, role))
            if txt.count("MPLAG desync"): fails.append("%s %s: desync" % (tag, role))
        ex = read(os.path.join(d, "exit")).split()
        if ex != ["0", "0"]: fails.append("%s exits %s" % (tag, ex))
else:
    d = os.path.join(out, "soak")
    ht, ct = read(os.path.join(d, "host.log")), read(os.path.join(d, "client.log"))
    def cps(txt):
        return {int(m.group(1)): (int(m.group(2)), m.group(3)) for m in re.finditer(r"^MPLAG cp u=(\d+) tick=(\d+) h=(-?\d+)", txt, re.M)}
    h, c = cps(ht), cps(ct)
    both = sorted(set(h) & set(c))
    bad = [u for u in both if h[u] != c[u]]
    span = (h[both[0]][0], h[both[-1]][0]) if both else (0, 0)
    gmin = (span[1] - span[0]) / 1800.0
    print("MPLAG checkpoints host %d client %d compared %d different %d; ticks %d..%d (%.1f game min)" % (len(h), len(c), len(both), len(bad), span[0], span[1], gmin))
    if bad: fails.append("checkpoints differ from turn %d: host %s client %s" % (bad[0], h[bad[0]], c[bad[0]]))
    if len(both) <= 150: fails.append("only %d checkpoints compared" % len(both))
    if gmin < 10.0: fails.append("only %.1f game minutes compared" % gmin)
    for nm, txt in (("host", ht), ("client", ct)):
        if txt.count("MPLAG desync"): fails.append("%s: %d desyncs" % (nm, txt.count("MPLAG desync")))
        if txt.count("MPLAG resynced"): fails.append("%s: %d resyncs" % (nm, txt.count("MPLAG resynced")))
        if txt.count("SCRIPT ERROR"): fails.append("%s: script errors" % nm)
    mh = re.search(r"^MPLAG soak (.*)$", ht, re.M)
    mc = re.search(r"^MPLAG soak (.*)$", ct, re.M)
    if not mh or not mc:
        fails.append("soak line missing (host %s client %s)" % (bool(mh), bool(mc)))
    else:
        rh, rc = kv(mh.group(1)), kv(mc.group(1))
        def ran(r):
            return {int(a): int(b) for a, b in (x.split(":") for x in r["ran"].split(",") if ":" in x)}
        ranh, ranc = ran(rh), ran(rc)
        hs, cs = int(rh["slot"]), int(rc["slot"])
        print("MPLAG sent host(slot %d) %s client(slot %d) %s; ran on host %s, ran on client %s" % (hs, rh["sent_play"], cs, rc["sent_play"], ranh, ranc))
        if int(rh["sent_play"]) != ranh.get(hs, 0): fails.append("host sent %s, ran on host %d" % (rh["sent_play"], ranh.get(hs, 0)))
        if int(rc["sent_play"]) != ranh.get(cs, 0): fails.append("client sent %s, ran on host %d" % (rc["sent_play"], ranh.get(cs, 0)))
        if int(rc["sent_play"]) != ranc.get(cs, 0): fails.append("client sent %s, ran on client %d" % (rc["sent_play"], ranc.get(cs, 0)))
        if ranh.get(hs, 0) != ranc.get(hs, 0): print("MPLAG note: host-slot commands ran host %d client %d (any before the join run on the host only)" % (ranh.get(hs, 0), ranc.get(hs, 0)))
        if int(rh["sent_play"]) < 50 or int(rc["sent_play"]) < 50: fails.append("too few commands (host %s client %s)" % (rh["sent_play"], rc["sent_play"]))
        for nm, r in (("host", rh), ("client", rc)):
            if r["why"] != "done": fails.append("%s ended: %s" % (nm, r["why"]))
        print("MPLAG stalls host max %s ms, client max %s ms; frames max host %s client %s ms" % (rh["stall_max"], rc["stall_max"], rh["frame_max"], rc["frame_max"]))
    dl = [(int(m.group(1)), int(m.group(2))) for m in re.finditer(r"^MPLAG dl u=(\d+) d=(\d+)", ht, re.M)]
    ups = sum(1 for a, b in zip(dl, dl[1:]) if b[1] > a[1])
    downs = sum(1 for a, b in zip(dl, dl[1:]) if b[1] < a[1])
    print("MPLAG delay path (host): %s" % " ".join("%d@%d" % (b, a) for a, b in dl[:60]))
    print("MPLAG delay changes up %d down %d" % (ups, downs))
    if ups < 2 or downs < 2: fails.append("delay changes up %d down %d (want >= 2 each)" % (ups, downs))
    ex = read(os.path.join(d, "exit")).split()
    if ex != ["0", "0"]: fails.append("exits %s" % ex)
for f in fails:
    print("MPLAG fail: " + f)
if mode == "soak":
    print("MPLAG SOAK %s" % ("BAD" if fails else "ok"))
else:
    print("MPLAG VERDICT %s" % ("BAD" if fails else "ok"))
sys.exit(1 if fails else 0)
PYEOF
