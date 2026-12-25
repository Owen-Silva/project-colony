#!/usr/bin/env bash
# "Server world opened again" (lane v033-join), cloud only: one server world is hosted three times on the SAME folder.
#   A  a new world; the owner (p0, speed 3: a day is about 200 s) and three friends join and build; the owner bans the third.
#   B  after a normal stop: the server opens the world again, p0..p2 come back without a code, the banned one knocks with the
#      new code; they play on for a day, then the server is killed (-9) in the middle of a save.
#   C  the server opens what the kill left; p0..p2 come back and play on for a day; a new friend comes in with the kept
#      code; a normal stop.
# After every stop a COPY of the world folder is loaded and written down; the judge (tools/qa/server_reopen_judge.py) holds
# it against what the players had before and what they get after: same day, same buildings, players, ban and code, no desync.
# Judge by the last line: "SERVER REOPEN OK ..." or "SERVER REOPEN BAD <why; why>".
# The keys and the invite code never leave the runner: they are blanked in every log before the job ends.
#   cloudtest --committed --detach --timeout 40 --artifacts "reopen_out/**" -- "bash tools/qa/cloud_server_reopen.sh"
# BASE=<sha>: the parse check covers the scripts changed since it (default: every script). A_S / DAY_S: seconds of A, of a day.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo "cloud only: it kills servers and writes worlds"; exit 1; }
A_S=${A_S:-270}; DAY_S=${DAY_S:-230}; P=41793
HERE=$PWD; OUT=$HERE/reopen_out; PRIV=$HERE/../reopen_private
UD="$HOME/.local/share/godot/app_userdata/Project Colony"
rm -rf "$OUT" "$PRIV"; mkdir -p "$OUT" "$PRIV"; chmod 700 "$PRIV"
stopbad() { echo "SERVER REOPEN BAD $1"; exit 1; }
export G=$HERE/Godot_v4.7.2-stable_linux.x86_64
if [ ! -x "$G" ]; then
	GD=$HERE/../godot_dl; mkdir -p "$GD"; G=$GD/Godot_v4.7.2-stable_linux.x86_64
	curl -sSL -o "$GD/g.zip" https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip || stopbad "engine download"
	unzip -q -o "$GD/g.zip" -d "$GD"; chmod +x "$G"
fi
bash tools/qa/cloud_left_parse.sh "${BASE:-all}" || stopbad "parse check"

CODE=""; SRV=0; ID=""
declare -A PID
T0=$(date +%s)
now() { echo $(($(date +%s) - T0)); }
say() { echo "REOPEN JOB t=$(now) $1" | tee -a "$OUT/job.log"; }
last_code() { grep -ahE "COLONY SERVER (READY|NEW CODE)" "$1" | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p' | tail -1; }
clean() {   # every code there ever was, and any word after code=, out of the logs
	for p in "${PID[@]}" $SRV; do [ "$p" != 0 ] && kill -9 "$p" 2>/dev/null; done
	sleep 1
	local c
	for f in "$OUT"/server-*.log; do [ -f "$f" ] && sed -n 's/.* code=\([^ ]*\).*/\1/p' "$f" | tr -d '\r'; done | sort -u >"$PRIV/codes"
	while read -r c; do [ -n "$c" ] && sed -i "s/$c/<code>/g" "$OUT"/*.log; done <"$PRIV/codes"
	sed -i -E 's/code=[^ ]*/code=<code>/g; s/(nvite code:? )[A-Z0-9]{4}-[A-Z0-9]{4}/\1<code>/g' "$OUT"/*.log
	rm -rf "$PRIV"
}
trap clean EXIT
serve() {   # phase
	local L="$OUT/server-$1.log"
	"$G" --headless --path . -- --server "$ID" --port=$P --name=Owner --civ=Owners >"$L" 2>&1 &
	SRV=$!
	for _ in $(seq 1 360); do
		grep -aq "COLONY SERVER READY" "$L" && break
		kill -0 $SRV 2>/dev/null || break
		sleep 0.5
	done
	grep -aq "COLONY SERVER READY" "$L" || { sed -E 's/code=[^ ]*/code=<code>/' "$L" | tail -20; stopbad "phase $1: the server did not open the world"; }
	say "phase $1 server is up"
}
friend() {   # phase, role, end_at, extra args
	local ph=$1 r=$2 e=$3 pa=""; shift 3
	[ "$r" != p0 ] && pa="--profile=$((${r#p} + 1))"
	"$G" --headless --max-fps 60 --path . -s tools/qa/server_reopen.gd -- --role=$r --port=$P --t0=$T0 --end_at=$e --win_s=10 \
		--out="$OUT" $pa "$@" >"$OUT/$r-$ph.log" 2>&1 &
	PID[$r]=$!
}
wait_gone() {   # pid, seconds: its exit code, 999 = still there (closed then)
	local i
	for i in $(seq 1 "$2"); do kill -0 "$1" 2>/dev/null || { wait "$1" 2>/dev/null; return; }; sleep 1; done
	kill -9 "$1" 2>/dev/null; say "process still there after $2 s: closed"
	return 99
}
disk() {   # name: what a copy of the world folder holds; mp.json aside for the judge
	rm -rf "$PRIV/w"; mkdir -p "$PRIV/w"; cp -r "$UD/worlds/$ID" "$PRIV/w/" || stopbad "no world folder"
	cp "$UD/worlds/$ID/mp.json" "$PRIV/mp-$1.json" 2>/dev/null
	timeout 200 "$G" --headless --path . -s tools/qa/server_reopen.gd -- --check="$PRIV/w/" --world="$ID" >"$OUT/disk-$1.log" 2>&1
}

timeout 900 "$G" --headless --path . -s tools/qa/navy_soak_world.gd -- --create="Reopen" >"$OUT/create.log" 2>&1
ID=$(grep -a "^CHECK WORLD " "$OUT/create.log" | tr -d '\r' | awk '{print $3}')
[ -n "$ID" ] || { tail -20 "$OUT/create.log"; stopbad "could not create the world"; }

# --- A: a new world, a ban, a normal stop
serve A; FIRST=$(last_code "$OUT/server-A.log"); S=$(now); E=$((S + A_S))
friend A p0 $E --ban_at=$((S + 100)) --ban=Friend3
sleep 10
for r in p1 p2; do friend A $r $E --code="$FIRST"; sleep 5; done
friend A p3 $((S + 125)) --code="$FIRST"   # (so he does not knock for ever after the ban)
wait_gone $SRV $((A_S + 120)); say "phase A server exit=$?"
SRV=0
for r in p0 p1 p2 p3; do wait_gone "${PID[$r]}" 60; done
CODE=$(last_code "$OUT/server-A.log")
say "phase A new_code_after_ban=$([ -n "$CODE" ] && [ "$CODE" != "$FIRST" ] && echo yes || echo no)"
disk A

# --- B: opened again; a day; killed in the middle of a save
serve B; S=$(now)
say "phase B code_kept=$([ "$(last_code "$OUT/server-B.log")" = "$CODE" ] && echo yes || echo no) $(python3 tools/qa/server_reopen_judge.py mp "$PRIV/mp-A.json" "$UD/worlds/$ID/mp.json")"
for r in p0 p1 p2; do friend B $r $((S + 1200)); sleep 2; done
sleep 15; friend B p3 $(($(now) + 26)) --code="$CODE"
left=$((S + DAY_S - $(now))); [ $left -gt 0 ] && sleep $left
# Stopped first, then looked at, then killed: so the save file is really half way when the server goes.
say "phase B $(timeout 420 python3 tools/qa/server_reopen_judge.py kill $SRV "$UD/worlds/$ID/world.tmp.json" || echo "kill=missed")"
kill -9 $SRV 2>/dev/null; wait $SRV 2>/dev/null; SRV=0
sleep 8   # the friends notice that the server is gone
for r in p0 p1 p2 p3; do kill -9 "${PID[$r]}" 2>/dev/null; wait "${PID[$r]}" 2>/dev/null; done
disk B

# --- C: what the kill left; a day; a new friend with the kept code; a normal stop
serve C; S=$(now); E=$((S + DAY_S + 20))
say "phase C code_kept=$([ "$(last_code "$OUT/server-C.log")" = "$CODE" ] && echo yes || echo no) $(python3 tools/qa/server_reopen_judge.py mp "$PRIV/mp-A.json" "$UD/worlds/$ID/mp.json")"
for r in p0 p1 p2; do friend C $r $E; sleep 2; done
sleep 30; friend C p4 $E --code="$CODE"
wait_gone $SRV $((DAY_S + 150)); say "phase C server exit=$?"
SRV=0
for r in p0 p1 p2 p4; do wait_gone "${PID[$r]}" 60; done
disk C
python3 tools/qa/server_reopen_judge.py judge "$OUT"
