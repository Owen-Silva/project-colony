#!/usr/bin/env bash
# Server lockstep gate (lane sm2-gate): ONE headless server process (`-- --server <id>`) and three headless clients
# (tools/server_gate.gd), each its own player key (--profile), in one cloud job:
#   a  profile 1 = the server's own key -> colony 0 + admin; plays colony 0's scripted bot for PHASE turns, gets a
#      link code for colony 0 (admin new_link), drops
#   b  --profile=2 + the invite code from the READY line -> a new colony; plays its bot the whole run
#   c  --profile=3 joins with the link code -> must come back as colony 0 (same pid, same names, admin, its buildings
#      still there), plays PHASE more turns, sees itself in colony 0's linked-PC list, asks the server to stop
# Judge (python below): every hash checkpoint a/b and c/b both logged is equal, every common state sample (every colony's
# pop / stock / buildings) is equal, 0 desyncs (clients and the server's log), 0 script errors, b ran >= 2000 turns, the
# reconnect proof, the server exits 0 with "COLONY SERVER STOPPED" and a save, mp.json maps two keys to colony 0 (one
# linked), no player key in any log. Prints exactly one summary line:
#   SERVER GATE OK turns=<n> hashes=match(<count>) reconnect=ok      or      SERVER GATE BAD <why>   (exit 1)
# Logs: gate_out/{server,a,b,c,import,create,saved}.log. Linux (also runs in Windows Git Bash).
# cloudtest --committed --timeout 40 --artifacts "gate_out/**" -- "bash tools/cloud_server_gate.sh"
# Env: PHASE (turns a plays before the link, and c after it; 3000 = ~100 s each at the server's 30 turns/s).
set -u
PHASE=${PHASE:-3000}
OUT=gate_out
P=41761
rm -rf "$OUT"; mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64
		UD="$HOME/.local/share/godot/app_userdata/Project Colony" ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe
		UD="$(cygpath "$APPDATA")/Godot/app_userdata/Project Colony" ;;
	*) echo "unknown OS $(uname -s)"; echo "SERVER GATE BAD unknown OS"; exit 1 ;;
esac
PY=python3
command -v python3 >/dev/null 2>&1 && python3 -c "" >/dev/null 2>&1 || PY=python
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "SERVER GATE BAD godot download failed"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	else
		$PY -m zipfile -e "$GD/g.zip" "$GD"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -f "$G" ] || { ls "$GD"; echo "SERVER GATE BAD godot binary missing: $G"; exit 1; }
echo "os=$OSN godot=$G python=$PY phase=$PHASE port=$P"
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
echo "import exit: $?"

# A meta-only world (the server lands it on its first start).
timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --create="Gate World" >"$OUT/create.log" 2>&1
ID=$(grep -a "^CHECK WORLD " "$OUT/create.log" | tr -d '\r' | awk '{print $3}')
[ -n "$ID" ] || { tail -20 "$OUT/create.log"; echo "SERVER GATE BAD could not create the world"; exit 1; }
echo "world: $ID"

T0=$(date +%s)
timeout 1500 "$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >"$OUT/server.log" 2>&1 &
SRV=$!
for _ in $(seq 1 180); do
	grep -aq "COLONY SERVER READY" "$OUT/server.log" && break
	kill -0 $SRV 2>/dev/null || break
	sleep 1
done
READY=$(grep -a "COLONY SERVER READY" "$OUT/server.log" | tr -d '\r')
echo "server: $READY (after $(( $(date +%s) - T0 )) s)"
CODE=$(echo "$READY" | sed -n 's/.* code=\([^ ]*\).*/\1/p')
if [ -z "$CODE" ]; then
	tail -30 "$OUT/server.log"
	kill $SRV 2>/dev/null
	echo "SERVER GATE BAD no READY line from the server"
	exit 1
fi
# lane sun-l2: a raw hello with the SAME game version and the previous protocol (PROTO-1) must be refused
OLDP=$(( $(sed -n 's/^const PROTO := \([0-9]*\).*/\1/p' net/session.gd) - 1 ))
GVER=$(sed -n 's/^config\/version="\(.*\)"/\1/p' project.godot | tr -d '\r')
$PY - "$P" "$OLDP" "$GVER" "$CODE" >"$OUT/oldproto.log" 2>&1 <<'PYEOF'
import socket, os, base64, json, struct, sys, time
port, proto, ver, code = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]
print("OLDPROTO sending hello proto=%d ver=%s" % (proto, ver))
s = socket.create_connection(("127.0.0.1", port), timeout=10)
k = base64.b64encode(os.urandom(16)).decode()
s.sendall(("GET / HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
           "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (port, k)).encode())
buf = b""
while b"\r\n\r\n" not in buf:
    d = s.recv(4096)
    if not d: break
    buf += d
head, _, buf = buf.partition(b"\r\n\r\n")
print("OLDPROTO upgrade: " + head.split(b"\r\n")[0].decode("latin1"))
msg = json.dumps({"t": "hello", "proto": proto, "ver": ver, "code": code, "key": "f" * 64}).encode()
m = os.urandom(4)
hdr = bytes([0x81]) + (bytes([0x80 | len(msg)]) if len(msg) < 126 else bytes([0x80 | 126]) + struct.pack(">H", len(msg)))
s.sendall(hdr + m + bytes(b ^ m[i % 4] for i, b in enumerate(msg)))
got, t0 = [], time.time()
def need(n):
    global buf
    while len(buf) < n:
        d = s.recv(4096)
        if not d: raise EOFError
        buf += d
    r, buf = buf[:n], buf[n:]
    return r
try:
    while time.time() - t0 < 10:
        b0, b1 = need(2)
        n = b1 & 0x7f
        if n == 126: n = struct.unpack(">H", need(2))[0]
        elif n == 127: n = struct.unpack(">Q", need(8))[0]
        if b1 & 0x80: need(4)
        data = need(n)
        op = b0 & 0x0f
        if op == 1: got.append(data.decode("utf-8", "replace"))
        if op == 8:
            got.append("[closed %d '%s']" % (struct.unpack(">H", data[:2])[0] if len(data) >= 2 else 0, data[2:].decode("utf-8", "replace")))
            break
except (EOFError, socket.timeout, OSError) as e:
    got.append("[socket %s]" % type(e).__name__)
r = " ".join(got)
print("OLDPROTO reply: " + r[:300])
print("OLDPROTO %s" % ("refused" if "Version mismatch" in r else "NOT refused"))
PYEOF
grep -a "^OLDPROTO" "$OUT/oldproto.log" | tr -d '\r'
CL="$G --headless --path . -s tools/server_gate.gd --"
timeout 1200 $CL --role=a --port=$P --out="$OUT" --phase="$PHASE" >"$OUT/a.log" 2>&1 &
AP=$!
sleep 2
timeout 1200 $CL --role=b --port=$P --out="$OUT" --phase="$PHASE" --code="$CODE" --profile=2 >"$OUT/b.log" 2>&1 &
BP=$!
timeout 1200 $CL --role=c --port=$P --out="$OUT" --phase="$PHASE" --profile=3 >"$OUT/c.log" 2>&1 &
CP=$!
wait $AP; AE=$?
wait $CP; CE=$?
wait $BP; BE=$?
for _ in $(seq 1 60); do
	kill -0 $SRV 2>/dev/null || break
	sleep 1
done
if kill -0 $SRV 2>/dev/null; then
	echo "the server is still running 60 s after the clients ended: killing it"
	kill $SRV 2>/dev/null
	SE=999
	wait $SRV
else
	wait $SRV; SE=$?
fi
echo "exits: server $SE, a $AE, b $BE, c $CE; wall $(( $(date +%s) - T0 )) s"
timeout 120 "$G" --headless --path . -s tools/server_join_check.gd -- --saved="$ID" >"$OUT/saved.log" 2>&1
grep -a "^CHECK " "$OUT/saved.log" | tr -d '\r'
grep -ah -E "^GATE (start|joining|me|world|link|mine|admin_result|stop|ended|finish|end|proof|desync|resynced)|^COLONY SERVER|^Project Colony server|^MP " \
	"$OUT/server.log" "$OUT/a.log" "$OUT/b.log" "$OUT/c.log" | tr -d '\r' | head -80
echo "--- server log (net lines) ---"
grep -a -iE "joining|joined|left|refused|link|admin|DESYNC|RESYNC|stopp" "$OUT/server.log" | tr -d '\r' | head -30
echo "--- errors ---"
grep -aHn -E "SCRIPT ERROR|Parse Error|Compile Error|Program crashed|CrashHandler|^ERROR:" "$OUT"/server.log "$OUT"/a.log "$OUT"/b.log "$OUT"/c.log "$OUT"/create.log "$OUT"/saved.log | head -20
$PY - "$OUT" "$ID" "$UD" "$SE" "$AE" "$BE" "$CE" <<'PYEOF'
import re, sys, os, json, glob
out, wid, ud = sys.argv[1], sys.argv[2], sys.argv[3]
se, ae, be, ce = (int(x) for x in sys.argv[4:8])
def read(n):
    try:
        return open(os.path.join(out, n), errors="replace").read().replace("\r", "")
    except OSError:
        return ""
L = {k: read(k + ".log") for k in ("server", "a", "b", "c", "create", "saved")}
fails = []
def cps(t):
    return {int(m.group(1)): (int(m.group(2)), m.group(3)) for m in re.finditer(r"^GATE cp u=(\d+) tick=(\d+) h=(-?\d+)", t, re.M)}
def samples(t):
    d = {}
    for m in re.finditer(r"^GATE pl u=(\d+) pid=(\d+) (.*)$", t, re.M):
        d.setdefault(int(m.group(1)), {})[int(m.group(2))] = m.group(3).strip()
    return d
ca, cb, cc = cps(L["a"]), cps(L["b"]), cps(L["c"])
compared = 0
for nm, x in (("a", ca), ("c", cc)):
    both = sorted(set(x) & set(cb))
    bad = [u for u in both if x[u] != cb[u]]
    compared += len(both) - len(bad)
    print("GATE checkpoints %s/b: %s %d, b %d, compared %d, different %d" % (nm, nm, len(x), len(cb), len(both), len(bad)))
    if bad:
        fails.append("checkpoint %s/b differs at turn %d (%s vs %s)" % (nm, bad[0], x[bad[0]], cb[bad[0]]))
    if len(both) < 20:
        fails.append("only %d %s/b checkpoints compared" % (len(both), nm))
sa, sb, sc = samples(L["a"]), samples(L["b"]), samples(L["c"])
for nm, x in (("a", sa), ("c", sc)):
    common = sorted(set(x) & set(sb))
    bad = [u for u in common if x[u] != sb[u]]
    print("GATE samples %s/b: compared %d, different %d" % (nm, len(common), len(bad)))
    if bad:
        fails.append("state sample %s/b differs at turn %d: %s vs %s" % (nm, bad[0], x[bad[0]], sb[bad[0]]))
    if len(common) < 3:
        fails.append("only %d %s/b state samples compared" % (len(common), nm))
# desyncs and errors
for k in ("server", "a", "b", "c"):
    n = len(re.findall(r"DESYNC|RESYNC|^GATE desync|^GATE resynced", L[k], re.M))
    if n:
        fails.append("%d desync lines in %s.log" % (n, k))
    e = len(re.findall(r"SCRIPT ERROR|Parse Error|Compile Error|Program crashed|CrashHandler", L[k]))
    if e:
        fails.append("%d script errors / crashes in %s.log" % (e, k))
# every client's own proof
for k in ("a", "b", "c"):
    m = re.search(r"^GATE proof role=%s (ok|BAD.*)$" % k, L[k], re.M)
    if not m or m.group(1) != "ok":
        fails.append("client %s proof: %s" % (k, m.group(1) if m else "missing"))
if (ae, be, ce) != (0, 0, 0):
    fails.append("client exits a %d b %d c %d" % (ae, be, ce))
# turns: b ran the whole run
mb = re.findall(r"^GATE end role=b pid=(\d+) turn=(\d+) first_turn=(\d+) played=(\d+)", L["b"], re.M)
turns = int(mb[-1][1]) if mb else 0
played_b = int(mb[-1][3]) if mb else 0
if played_b < 2000:
    fails.append("b played %d turns (< 2000)" % played_b)
# reconnect: a and c are colony 0 with the same names; c is admin; colony 0 kept what a built
def me(t):
    m = re.search(r"^GATE me role=\w pid=(-?\d+) admin=(\w+) server=(\w+) name=(.*) civ=(.*) turn=(\d+) tick=", t, re.M)
    return m.groups() if m else None
ma, mc = me(L["a"]), me(L["c"])
rec = True
if not ma or not mc:
    rec = False; fails.append("reconnect: missing GATE me line (a %s, c %s)" % (ma, mc))
else:
    print("GATE reconnect a pid=%s admin=%s names=%s/%s; c pid=%s admin=%s names=%s/%s at turn %s" % (ma[0], ma[1], ma[3], ma[4], mc[0], mc[1], mc[3], mc[4], mc[5]))
    if ma[0] != "0" or mc[0] != "0" or ma[1] != "true" or mc[1] != "true" or (ma[3], ma[4]) != (mc[3], mc[4]):
        rec = False; fails.append("reconnect: c is not the same colony as a")
def mine(t, who):
    m = re.search(r"^GATE mine \(%s[^)]*\) turn=(\d+) pid=(\d+) name=(.*) civ=(.*) pop=(\d+) stock=(\d+) buildings=(\d+)" % who, t, re.M)
    return m.groups() if m else None
la = mine(L["a"], "a")
first_c = sorted(u for u in sc if mc and u >= int(mc[5]))
if not la or not first_c or 0 not in sc[first_c[0]]:
    rec = False; fails.append("reconnect: no colony 0 sample from a before the link or from c after it")
else:
    bc = int(re.search(r"buildings=(\d+)", sc[first_c[0]][0]).group(1))
    print("GATE colony 0: a left with %s buildings (turn %s); c's first sample (turn %d) has %d" % (la[6], la[0], first_c[0], bc))
    if bc < int(la[6]) or int(la[6]) < 1:
        rec = False; fails.append("reconnect: colony 0 has %d buildings after the link, a left it with %s" % (bc, la[6]))
if "a PC was linked to colony 0 (link code used)" not in L["server"]:
    rec = False; fails.append("reconnect: the server never logged the link code being used")
if not re.search(r"^GATE link pcs of colony 0: pcs=\d+ linked_online=1", L["c"], re.M):
    rec = False; fails.append("reconnect: c never saw itself as colony 0's linked PC online")
if not rec and not any(f.startswith("reconnect") for f in fails):
    fails.append("reconnect")
# lane sun-l2: the same-version previous-PROTO hello was refused (and the current PROTO joined: the a/b/c checks above)
try:
    op = open(os.path.join(out, "oldproto.log"), encoding="utf-8", errors="replace").read()
except OSError:
    op = ""
if "OLDPROTO refused" not in op:
    fails.append("a same-version previous-PROTO hello was not refused")
# the server: one READY, stopped by its admin, saved, exit 0
if len(re.findall(r"^COLONY SERVER READY port=\d+ world=%s code=[A-Z0-9-]+$" % re.escape(wid), L["server"], re.M)) != 1:
    fails.append("wanted exactly one READY line")
if se != 0:
    fails.append("server exit %d" % se)
if "COLONY SERVER STOPPED world=%s" % wid not in L["server"]:
    fails.append("no STOPPED line")
if "stopping, world saved" not in L["server"]:
    fails.append("the server did not say it saved on the stop")
if "the server was stopped by its admin" not in L["server"]:
    fails.append("the stop did not come from the admin")
if not re.search(r"^CHECK SAVED yes", L["saved"], re.M):
    fails.append("the world has no save after the stop")
# mp.json: two keys on colony 0 (one linked), one on colony 1 (hashes only; nothing printed from it)
try:
    mp = json.load(open(os.path.join(ud, "worlds", wid, "mp.json")))
    pl = mp.get("players", {})
    z = sum(1 for v in pl.values() if int(v) == 0)
    print("GATE mp.json: %d keys, %d on colony 0, %d linked" % (len(pl), z, len(mp.get("linked", {}))))
    if z != 2 or len(mp.get("linked", {})) != 1:
        fails.append("mp.json: %d keys on colony 0, %d linked (wanted 2, 1)" % (z, len(mp.get("linked", {}))))
except Exception as ex:
    fails.append("mp.json unreadable: %s" % ex)
# no player key in any log: not one line of a private key, no old key, no signature (512 hex digits)
keys, nk = [], 0
for kf in glob.glob(os.path.join(ud, "player_id*.key")) + glob.glob(os.path.join(ud, "player_key*.txt")):
    ls_ = [x.strip() for x in open(kf) if len(x.strip()) >= 16 and not x.startswith("-----")]
    nk += 1 if ls_ else 0
    keys += ls_
print("GATE key files checked: %d" % nk)
if nk < 3:
    fails.append("found %d key files (wanted 3: server/a, b, c)" % nk)
for name, t in L.items():
    if any(k in t for k in keys) or re.search("[0-9a-f]{512}|PRIVATE KEY", t):
        fails.append("a player key appears in %s.log" % name)
for f in fails:
    print("GATE fail: " + f)
if fails:
    print("SERVER GATE BAD " + fails[0] + ("" if len(fails) == 1 else " (+%d more)" % (len(fails) - 1)))
    sys.exit(1)
print("SERVER GATE OK turns=%d hashes=match(%d) reconnect=ok" % (turns, compared))
PYEOF
