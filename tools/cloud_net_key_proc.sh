#!/usr/bin/env bash
# Player keys with real processes (lane net-key; Windows runner): the exported ProjectColony.exe is the server, and the
# clients are a second release export of the same tree (tools/ kept in, main loop = tools/server_join_check.gd).
#   1 two new players join and get a colony each; one who dialled a name that is not the server's is refused
#   2 player 3's colony is put back on an old key (their old key file, its hash in mp.json, no new key file); server up
#     again: it names that colony; both players in at once, no invite code, same colonies; the old entry is gone
#   3 somebody with a copy of that old key file is a stranger now
#   4 the same with --old-keys=off: refused, the entry stays      5 a server with no --address says so once
#   6 no log of any process holds a key (private, public or old), a signature or a nonce
# Keys are made fresh here, never printed, and die with the runner. Judge by "NETKEY PROC OK pass=N fail=0".
# cloudtest --committed --os windows --timeout 40 --artifacts "nk_out/*.log" -- "bash tools/cloud_net_key_proc.sh"
set -u
O=nk_out; P=41797; PASS=0; FAIL=0; SRV=0; SRVN=0; CODE=""; JP=()
rm -rf $O; mkdir -p $O gd build
ok() { PASS=$((PASS + 1)); echo "NETKEY ok    $*"; }
bad() { FAIL=$((FAIL + 1)); echo "NETKEY FAIL  $*"; }
die() { echo "NETKEY PROC BAD ($*)"; exit 1; }
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || die "godot download"
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"; mkdir -p "$TPL"
curl -sSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || die "template download"
7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
cp -r gd/tpl/templates/. "$TPL/"
"$G" --headless --path . --import >$O/import.log 2>&1
"$G" --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe >$O/export.log 2>&1
[ -s build/ProjectColony.exe ] || { tail -20 $O/export.log; die "server export"; }
# The clients' export (this checkout is thrown away after the run).
sed -i '0,/^extends SceneTree/s//class_name NetKeyClient\nextends SceneTree/' tools/server_join_check.gd
printf '[gd_scene format=3]\n[node name="Empty" type="Node"]\n' >tools/nk_empty.tscn
sed -i 's|^run/main_scene=.*|run/main_scene="res://tools/nk_empty.tscn"\nrun/main_loop_type="NetKeyClient"|' project.godot
sed -i 's|tests/\*, tools/\*, build/\*|tests/*, build/*, gd/*, nk_out/*|' export_presets.cfg
"$G" --headless --path . --import >$O/import2.log 2>&1
"$G" --headless --path . --export-release "Windows Desktop" build/NkClient.exe >$O/export2.log 2>&1
[ -s build/NkClient.exe ] || { tail -20 $O/export2.log; die "client export"; }
printf '\r\n127.0.0.1 colony.test\r\n127.0.0.1 other.colony.test\r\n' >>/c/Windows/System32/drivers/etc/hosts || die "hosts file"
UD="$(cygpath "$APPDATA")/Godot/app_userdata/Project Colony"

line() { grep -aE "^CHECK (JOIN|BAD|WORLD)" "$O/$1.log" | tr -d '\r' | tail -1; }
want() {   # label, log, regex
	local l; l=$(line "$2")
	if echo "$l" | grep -qE "$3"; then ok "$1: $l"; else bad "$1 (wanted /$3/): ${l:-<no line>}"; tail -5 "$O/$2.log"; fi
}
jc() { local n=$1; shift; timeout 200 build/NkClient.exe --headless --max-fps 60 -- "$@" >"$O/$n.log" 2>&1; }
join() { local n=$1 prof=$2; shift 2; jc "$n" --join --log --port=$P --host=colony.test --name="Player$prof" --profile=$prof --timeout=120 "$@"; }
start() {   # the server's extra options
	SRVN=$((SRVN + 1)); L=$O/server$SRVN.log
	build/ProjectColony.exe --headless -- --server "$ID" --port=$P --name=Owner --civ=Owners "$@" >"$L" 2>&1 &
	SRV=$!
	for _ in $(seq 1 120); do grep -aq "COLONY SERVER READY" "$L" && break; kill -0 $SRV 2>/dev/null || break; sleep 1; done
	CODE=$(grep -a "COLONY SERVER READY" "$L" | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p')
	[ -n "$CODE" ] || { tail -8 "$L"; die "server $SRVN did not start"; }
}
stop() {
	: >"$W/server.stop"
	for _ in $(seq 1 60); do kill -0 $SRV 2>/dev/null || break; sleep 1; done
	if kill -0 $SRV 2>/dev/null; then kill $SRV; bad "server $SRVN did not stop"; return; fi
	wait $SRV; local e=$?
	if [ $e = 0 ]; then ok "server $SRVN stopped, exit 0"; else bad "server $SRVN exit $e"; fi
}
# mp.json: "old <pid> <old hash>" puts a colony back on an old key; "who <pid>" says what it is on now
cat >$O/mpj.py <<'PY'
import json, sys
p, op, pid = sys.argv[1], sys.argv[2], int(sys.argv[3])
d = json.load(open(p, encoding="utf-8"))
if op == "old":
    d["players"] = {k: v for k, v in d["players"].items() if int(v) != pid}
    d["players"][sys.argv[4]] = pid
    d["moved"] = []
    json.dump(d, open(p, "w", encoding="utf-8", newline="\n"))
ks = [k for k, v in d["players"].items() if int(v) == pid]
print("new" if ks and all(k.startswith("id1-") and len(k) == 68 for k in ks) else "old" if ks and all(len(k) == 64 for k in ks) else "none %d" % len(ks))
PY
mpj() { python $O/mpj.py "$(cygpath -w "$W/mp.json")" "$@" | tr -d '\r'; }
SECRETS=$O/secrets.txt; : >$SECRETS   # what no log may hold (never uploaded: the artifacts are *.log)
note_keys() {   # private key files as they are, and the old keys
	cat "$UD"/player_id*.key "$UD"/player_key*.txt 2>/dev/null | tr -d '\r' | sed 's/-----[A-Z ]*-----//g' | grep -E '.{20}' >>$SECRETS
}
make_old() {   # player 3 as before this version: an old key file, its hash in mp.json, no new key file
	note_keys
	OLDKEY=$(python -c "import secrets; print(secrets.token_hex(32))" | tr -d '\r')
	OLDHASH=$(printf %s "$OLDKEY" | sha256sum | cut -d' ' -f1)
	printf %s "$OLDKEY" >"$UD/player_key_3.txt"; rm -f "$UD/player_id_3.key"
	printf '%s\n%s\n' "$OLDKEY" "$OLDHASH" >>$SECRETS
	[ "$(mpj old "$P3" "$OLDHASH")" = old ] || bad "could not put colony $P3 on an old key"
}

jc create --create="Key World"
ID=$(line create | awk '{print $3}'); W="$UD/worlds/$ID"
[ -n "$ID" ] || { tail -20 $O/create.log; die "no world"; }
# 1
start --address=colony.test:$P
jc admin --join --log --port=$P --timeout=120; want "1 the server's own player" admin "JOIN OK pid=0 admin=true"
join new2 2 --code="$CODE"; want "1 a new player" new2 "JOIN OK pid=[1-9]"
join new3 3 --code="$CODE"; want "1 another new player" new3 "JOIN OK pid=[1-9]"
P2=$(line new2 | sed -n 's/.* pid=\([0-9]*\).*/\1/p'); P3=$(line new3 | sed -n 's/.* pid=\([0-9]*\).*/\1/p')
if [ -z "$P2" ] || [ -z "$P3" ] || [ "$P2" = "$P3" ]; then tail -5 "$L"; die "no two colonies ($P2, $P3)"; fi
join wrongname 2 --host=other.colony.test; want "1 a name that is not this server's" wrongname "BAD .*does not know the address"
stop; make_old
# 2
start --address=colony.test:$P
if grep -aq "still on an old player key: $P3 (old keys are on)" "$L"; then ok "2 the server names colony $P3"; else bad "2 the server does not name colony $P3"; fi
join both2 2 --hold=15 & JP[2]=$!
join both3 3 --hold=15 & JP[3]=$!
wait ${JP[2]} ${JP[3]}
want "2 the player with a new key" both2 "JOIN OK pid=$P2 .*held=1"
want "2 the player with an old key file" both3 "JOIN OK pid=$P3 .*held=1"
w=$(mpj who "$P3"); if [ "$w" = new ]; then ok "2 the old entry is gone"; else bad "2 colony $P3 is on: $w"; fi
join again3 3; want "2 again, with the new key" again3 "JOIN OK pid=$P3 "
# 3
cp "$UD/player_key_3.txt" "$UD/player_key_4.txt"
join copy4 4; want "3 a copy of the old key" copy4 "CHECK BAD ended"
stop; make_old
# 4
start --address=colony.test:$P --old-keys=off
join off3 3; want "4 old keys off" off3 "BAD .*no longer takes old player keys"
w=$(mpj who "$P3"); if [ "$w" = old ]; then ok "4 the entry stays"; else bad "4 colony $P3 is on: $w"; fi
stop
# 5
start
n=$(grep -ac "No --address is set" "$L"); if [ "$n" = 1 ]; then ok "5 no address: said once"; else bad "5 no address: said $n times"; fi
join any2 2 --host=other.colony.test; want "5 any name works then" any2 "JOIN OK pid=$P2 "
stop; note_keys
# 6 (a signature is 512 hex digits, a nonce 64)
sort -u $SECRETS -o $SECRETS
cat $O/{server,admin,new,wrong,both,again,copy,off,any,create}*.log >$O/all.txt
k=$(grep -acF -f $SECRETS $O/all.txt); h=$(grep -acE '[0-9a-fA-F]{64}' $O/all.txt); b=$(grep -ac 'BEGIN .*KEY' $O/all.txt)
s=$(wc -l <$SECRETS)
echo "NETKEY logs: $(wc -l <$O/all.txt) lines, $s secret lines looked for; hits: keys=$k long_hex=$h key_headers=$b"
if [ "$k$h$b" = 000 ] && [ "$s" -gt 40 ]; then ok "6 no key, signature or nonce in a log"; else bad "6 a log holds one (or too little was looked for)"; fi
e=$(grep -acE "SCRIPT ERROR|Parse Error|Program crashed|CrashHandler" $O/all.txt)
if [ "$e" = 0 ]; then ok "no script errors"; else bad "$e script errors"; grep -aE -A3 "SCRIPT ERROR|Parse Error" $O/all.txt | cut -c1-200 | head -20; fi
if [ $FAIL = 0 ]; then echo "NETKEY PROC OK pass=$PASS fail=0"; exit 0; fi
echo "NETKEY PROC BAD pass=$PASS fail=$FAIL"; exit 1
