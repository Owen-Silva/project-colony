#!/usr/bin/env bash
# What a friend sees when the server goes quiet (lane srv-fin): a headless server, one friend with the real game window
# at 1280x720, the server frozen (SIGSTOP) while she plays. Shots: quiet_out/quiet_line, quiet_end, quiet_back.
# cloudtest --committed --timeout 20 --artifacts "quiet_out/**" -- "bash tools/cloud_server_quiet_shot.sh"
# Judge by "SERVER QUIET OK" (else SERVER QUIET BAD).
set -u
O=$PWD/quiet_out; P=41797; B=$PWD/quiet_bus
rm -rf "$O" "$B"; mkdir -p "$O" "$B" ../godot_dl
G=$(cd ../godot_dl && pwd)/Godot_v4.7.2-stable_linux.x86_64
[ -x "$G" ] || { curl -sSL -o ../godot_dl/g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip && unzip -q -o ../godot_dl/g.zip -d ../godot_dl; chmod +x "$G"; }
[ -x "$G" ] || { echo "SERVER QUIET BAD no godot"; exit 1; }
command -v xvfb-run >/dev/null || { sudo apt-get -qq update; sudo apt-get -qq install -y xvfb >/dev/null 2>&1; }
bash tools/godot_import.sh "$G" "$PWD" "$O/import.log" || { echo "SERVER QUIET BAD import"; exit 1; }
W=$("$G" --headless --path . -s tools/server_join_check.gd -- --create=Quiet 2>/dev/null | tr -d '\r' | awk '/^CHECK WORLD/{print $3}')
[ -n "$W" ] || { echo "SERVER QUIET BAD no world"; exit 1; }
"$G" --headless --path . -- --server "$W" --port=$P --name=Owner --civ=Owners >"$O/server.log" 2>&1 &
S=$!
for _ in $(seq 1 240); do grep -aq "COLONY SERVER READY" "$O/server.log" && break; sleep 0.5; done
grep -a "COLONY SERVER READY" "$O/server.log" | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p' >"$B/code"
[ -s "$B/code" ] || { tail -5 "$O/server.log"; echo "SERVER QUIET BAD no server"; kill $S; exit 1; }
timeout 420 xvfb-run -a -s "-screen 0 1280x720x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 \
	-s tools/qa/server_quiet_shot.gd -- --mp-url=ws://127.0.0.1:$P --profile=2 --bus="$B" --out=quiet_out >"$O/eve.log" 2>&1 &
E=$!
upto() { while [ ! -f "$B/$1" ] && [ ! -f "$B/done" ] && kill -0 $E 2>/dev/null; do sleep 0.1; done; }
upto ingame; kill -STOP $S
upto ended; kill -CONT $S
wait $E; RC=$?
kill $S 2>/dev/null
C=$(cat "$B/code"); sed -i "s/$C/<code>/g" "$O"/*.log; sed -i -E 's/code=[^ ]*/code=<code>/; s/code [A-Z0-9-]{6,}/code <code>/' "$O"/*.log
grep -E '^QUIET|SCRIPT ERROR|Parse Error|nothing heard' "$O/eve.log"; tail -15 "$O/server.log" | cut -c1-200
if [ $RC = 0 ] && grep -q '^QUIET DONE fails=0' "$O/eve.log" && ! grep -q 'SCRIPT ERROR\|Parse Error' "$O"/{eve,server}.log; then echo "SERVER QUIET OK"; else echo "SERVER QUIET BAD exit $RC"; exit 1; fi
