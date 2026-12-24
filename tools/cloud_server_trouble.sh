#!/usr/bin/env bash
# What goes wrong at a friend's (lane srv-rehearse, 2026-12-22). One headless server, four healthy friends (Owner, Ann,
# Ben, Cat) and one with trouble. For every scene: what each person reads, how long the world stood still for the
# others, and whether the server lives on.
#   slow     Eve on a bad line: 150 ms round trip, 2% loss each way, 1 Mbit/s (a network namespace with tc netem)
#   hiccup   her line drops for 5 s, then for 30 s       sleep  her laptop sleeps 3 min (frozen, line dead), wakes
#   freeze5  Ben's game freezes 5 s                      freeze30  Ben's game freezes 30 s
#   twin     a second person called Ann joins            old    a friend whose game is still v0.2.10
#   newer    this version's game joins a v0.2.10 server  crowd  Eve joins an aged world over the bad line again
# First, on a small server of their own (a world has room for 6 colonies):
#   loadjoin   Dot's game stands still for 13 s right after it said "loaded", just joined
#   loadother  Gus's does the same when somebody else (Fay) joins: both must stay in, same colony, no new world
# JUST=load plays only those two (about 8 minutes).
# The world is played at speed 3 for AGE minutes first, so it is not an empty one.
# cloudtest --committed --timeout 75 --artifacts "tro_out/**" -- "bash tools/cloud_server_trouble.sh"
# Judge by "SERVER TROUBLE OK ..." (else SERVER TROUBLE BAD).
set -u
O=$PWD/tro_out; P=41795; AGE=${AGE:-15}; OLD=${OLD:-v0.2.10}
rm -rf "$O"; mkdir -p "$O" ../godot_dl
G=$(cd ../godot_dl && pwd)/Godot_v4.7.2-stable_linux.x86_64
[ -x "$G" ] || { curl -sSL -o ../godot_dl/g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip && unzip -q -o ../godot_dl/g.zip -d ../godot_dl; chmod +x "$G"; }
[ -x "$G" ] || { echo "SERVER TROUBLE BAD no godot"; exit 1; }
HERE=$PWD; OT=$HERE/../trouble-old
git fetch -q --depth 1 origin "refs/tags/$OLD:refs/tags/$OLD"; git worktree add -q --detach "$OT" "$OLD"
bash tools/godot_import.sh "$G" "$HERE" "$O/import.log" || { echo "SERVER TROUBLE BAD import"; exit 1; }
bash tools/godot_import.sh "$G" "$OT" "$O/import-old.log" || { echo "SERVER TROUBLE BAD import of $OLD"; exit 1; }
cp tools/qa/server_trouble.gd "$OT/tools/qa/"; cp tools/server_join_check.gd "$OT/tools/"

# --- Eve's bad line: her own network namespace behind a slow, lossy cable ---
sudo modprobe sch_netem 2>/dev/null || { sudo apt-get -qq update; sudo apt-get -qq install -y "linux-modules-extra-$(uname -r)" >/dev/null 2>&1; sudo modprobe sch_netem; }
sudo ip netns add eve
sudo ip link add vsrv type veth peer name veve
sudo ip link set veve netns eve
sudo ip addr add 10.99.0.1/24 dev vsrv; sudo ip link set vsrv up
sudo ip netns exec eve ip addr add 10.99.0.2/24 dev veve; sudo ip netns exec eve ip link set veve up; sudo ip netns exec eve ip link set lo up
line() {   # netem settings, both ways
	sudo tc qdisc replace dev vsrv root netem "$@" && sudo ip netns exec eve tc qdisc replace dev veve root netem "$@"
}
SLOW="delay 75ms 10ms loss 2% rate 1mbit"
line $SLOW || { echo "SERVER TROUBLE BAD no netem on this runner"; exit 1; }
# The server listens on this machine only; friends reach it through a tunnel program beside it. socat stands in for the tunnel.
command -v socat >/dev/null || sudo apt-get -qq install -y socat >/dev/null 2>&1 || { sudo apt-get -qq update; sudo apt-get -qq install -y socat >/dev/null 2>&1; }
command -v socat >/dev/null || { echo "SERVER TROUBLE BAD no socat on this runner"; exit 1; }
socat TCP-LISTEN:$P,bind=10.99.0.1,reuseaddr,fork,nodelay TCP:127.0.0.1:$P,nodelay >/dev/null 2>&1 &
echo "--- Eve's line"; sudo ip netns exec eve ping -c 20 -i 0.2 -q 10.99.0.1 | tail -3

T0=$(date +%s)
now() { echo $(( $(date +%s) - T0 )); }
scene() { echo "$(now),$1" >>"$O/scenes.csv"; echo "TROUBLE t=$(now) scene $1"; }
srv() {   # tree, world, port, log
	(cd "$1" && exec "$G" --headless --path . -- --server "$2" --port=$3 --name=Owner --civ=Owners) >"$O/$4.log" 2>&1 &
	SRV=$!
	for _ in $(seq 1 240); do grep -aq "COLONY SERVER READY" "$O/$4.log" && break; sleep 0.5; done
	CODE=$(grep -a "COLONY SERVER READY" "$O/$4.log" | tr -d '\r' | sed -n 's/.* code=\([^ ]*\).*/\1/p')
}
world() { (cd "$1" && "$G" --headless --path . -s tools/server_join_check.gd -- --create="$2") 2>/dev/null | tr -d '\r' | awk '/^CHECK WORLD/{print $3}'; }
declare -A PID
friend() {   # log name, tree, profile, args...
	local n=$1 t=$2 pr=$3; shift 3
	local pa=""; [ "$pr" != 1 ] && pa="--profile=$pr"
	(cd "$t" && exec $VIA "$G" --headless --max-fps 60 --path . -s tools/qa/server_trouble.gd -- --t0=$T0 --code="$CODE" $pa "$@") >"$O/$n.log" 2>&1 &
	for _ in $(seq 1 60); do grep -aq '^TR pid=' "$O/$n.log" 2>/dev/null && break; sleep 0.5; done
	PID[$n]=$(grep -a '^TR pid=' "$O/$n.log" | tr -d '\r' | head -1 | cut -d= -f2)
}
sig() { sudo kill "-$1" "${PID[$2]}"; }
VIA=""
W=$(world "$HERE" Loads); [ -n "$W" ] || { echo "SERVER TROUBLE BAD no world"; exit 1; }
srv "$HERE" "$W" 41797 server-load; [ -n "$CODE" ] || { tail -5 "$O/server-load.log"; echo "SERVER TROUBLE BAD no server"; exit 1; }
S1=$SRV
scene loadjoin
friend Owner-load "$HERE" 1 --name=Owner --port=41797 --until=$(( $(now) + 215 )) --speed=1
sleep 10
friend Dot "$HERE" 9 --name=Dot --civ=Dotland --port=41797 --until=$(( $(now) + 70 )) --freeze=13 --freeze_load=1
sleep 75
scene loadother
friend Gus "$HERE" 10 --name=Gus --civ=Gusland --port=41797 --until=$(( $(now) + 105 )) --freeze=13 --freeze_load=2
sleep 40
friend Fay "$HERE" 11 --name=Fay --civ=Fayland --port=41797 --until=$(( $(now) + 60 ))
sleep 75
if [ "${JUST:-}" != load ]; then
sudo kill "${PID[Owner-load]}"; unset "PID[Owner-load]"; kill $S1; wait $S1; sed -i "s/$CODE/<code>/g" "$O"/*.log
W=$(world "$HERE" Trouble); [ -n "$W" ] || { echo "SERVER TROUBLE BAD no world"; exit 1; }
srv "$HERE" "$W" $P server; [ -n "$CODE" ] || { tail -5 "$O/server.log"; echo "SERVER TROUBLE BAD no server"; exit 1; }
S1=$SRV
END=$((AGE * 60 + 1800))
friend Owner "$HERE" 1 --name=Owner --port=$P --until=$END --bot --fast_until=$((AGE * 60)) --speed=1 --stop
friend Ann "$HERE" 2 --name=Ann --civ=Annland --port=$P --until=$END --bot --rejoin=5
friend Ben "$HERE" 3 --name=Ben --civ=Benland --port=$P --until=$END --bot --rejoin=5
friend Cat "$HERE" 4 --name=Cat --civ=Catland --port=$P --until=$END --bot --rejoin=5
scene age; sleep $((AGE * 60 + 10))
scene calm; sleep 120
scene slow
VIA="sudo ip netns exec eve sudo -u $USER env HOME=$HOME"
friend Eve "$HERE" 5 --name=Eve --civ=Eveland --host=10.99.0.1 --port=$P --until=$END --bot --rejoin=5
VIA=""
sleep 240
scene hiccup5; line loss 100%; sleep 5; line $SLOW; sleep 40
scene hiccup30; line loss 100%; sleep 30; line $SLOW; sleep 60
scene sleep3min; sig STOP Eve; line loss 100%; sleep 180; line $SLOW; sig CONT Eve; sleep 60
scene freeze5; sig STOP Ben; sleep 5; sig CONT Ben; sleep 40
scene freeze30; sig STOP Ben; sleep 30; sig CONT Ben; sleep 60
scene twin
friend Ann-twin "$HERE" 6 --name=Ann --civ=Annland --port=$P --until=$(( $(now) + 60 )) --bot
sleep 70
scene old
friend Old "$OT" 7 --name=Old --civ=Oldland --port=$P --until=$(( $(now) + 30 ))
sleep 35
scene goodjoin
sig TERM Eve; sleep 30
friend Eve-good "$HERE" 5 --name=Eve --civ=Eveland --port=$P --until=$(( $(now) + 60 ))
sleep 65
scene newer
W2=$(world "$OT" OldServer); srv "$OT" "$W2" 41796 server-old
friend New "$HERE" 8 --name=New --civ=Newland --port=41796 --until=$(( $(now) + 30 ))
sleep 35; kill $SRV
fi
scene end
UP=no; kill -0 $S1 2>/dev/null && UP=yes
# end it the owner's way: the stop file
UD="$HOME/.local/share/godot/app_userdata/Project Colony/worlds/$W"
SAVE=$(stat -c %s "$UD/world.json" 2>/dev/null)
: >"$UD/server.stop"; for _ in $(seq 1 60); do kill -0 $S1 2>/dev/null || break; sleep 1; done
wait $S1; SE=$?
sleep 8; for n in "${!PID[@]}"; do sudo kill "${PID[$n]}" 2>/dev/null; done
sed -i "s/$CODE/<code>/g" "$O"/*.log; sed -i -E 's/code=[^ ]*/code=<code>/; s/code [A-Z0-9-]{6,}/code <code>/' "$O"/*.log
python3 tools/qa/server_trouble_report.py "$O" "$UP" "$SE" "${SAVE:-0}"
