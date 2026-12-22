#!/usr/bin/env bash
# A player's saved world survives the update from release FROM to release TO (cloudtest --os windows, Git Bash).
# Both games are the PUBLISHED exes, updating from the real latest GitHub release; the save folder is a temp APPDATA.
#   A. server way: FROM's source makes a played world (tools/make_update_world.gd: day 2, ~20 buildings, hero walked
#      off). FROM's exe loads it (`-- --server <id>`), a player from FROM's source joins and leaves with "stop", so
#      FROM's exe writes the save. FROM's exe updates itself (--update-auto). The files must be untouched by that; then
#      the updated exe serves the same world the same way and saves it.
#   B. player's way, in the real window: FROM's exe starts with its network blocked by a firewall rule (its first check
#      fails, it retries after 60 s), "Continue" is clicked so the world is OPEN, the rule goes away, the update
#      starts by itself with the world open (--update-auto = the Update button's start_update). It must save first.
#      Then "Continue" is clicked in the relaunched TO game and its window closed, which saves again.
# Equal every time: day and every building; in B also the hero position (tools/world_facts.py). A server puts a player
# who joins back at home on purpose (sim.gd set_present), so A cannot test the hero. B therefore opens the made world
# itself, where the hero stands away from home.
# WAY=server runs A only. CLICK=x,y = the Continue button on the runner's screen (look at build/uw_b_title.png).
# Prints "UPDATEWORLD OK <n> checks" or "UPDATEWORLD BAD <failed>/<n>"; "RATE LIMITED, not a verdict" + exit 75 = GitHub
# refused the API call, run it again later. After a new release: FROM=<the one before> TO=<the new one>.
# cloudtest --committed --os windows --timeout 45 --artifacts "build/uw_*" -- "FROM=v0.2.8 TO=v0.2.9 CLICK=870,718 bash tools/cloud_updater_world_win.sh"
set -u
FROM=${FROM:?FROM=vX.Y.Z (the published build that updates itself)}
TO=${TO:?TO=vX.Y.Z (must be the latest release)}
WAY=${WAY:-both}
CLICK=${CLICK:-}
. tools/updater_win_lib.sh || { echo "UPDATEWORLD BAD: tools/updater_win_lib.sh is missing"; exit 1; }
mkdir -p build/gd
stop() { echo "UPDATEWORLD BAD (stopped: $*)"; exit 1; }
latest_release
check "latest release is $TO" "$([ "$LATEST" = "$TO" ]; echo $?)"
SHA_FROM=$(published_sha "$FROM"); SHA_TO=$(published_sha "$TO")
curl -sSfL -o build/from.exe "$REPO/releases/download/$FROM/ProjectColony.exe"
check "downloaded $FROM exe has its published sha256" "$([ -n "$SHA_FROM" ] && [ "$(sha build/from.exe)" = "$SHA_FROM" ]; echo $?)"
[ "$BADN" = 0 ] || stop "no exe to test"

curl -sSfL -o build/gd/g.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip || stop "godot download"
7z x -y -obuild/gd build/gd/g.zip >/dev/null
G="$PWD/build/gd/Godot_v4.7.2-stable_win64_console.exe"
[ -f "$G" ] || stop "no godot"
for v in "$FROM" "$TO"; do   # the join client must be the same version as the server it joins
	git clone -q --depth 1 --branch "$v" "$REPO" "build/src_$v" || stop "clone $v"
	bash tools/godot_import.sh "$G" "build/src_$v" "build/uw_import_$v.log" || stop "import $v"
done
cp tools/make_update_world.gd "build/src_$FROM/tools/" || stop "copy the world maker"

mkdir -p build/udA/Local
export APPDATA="$(winpath build/udA)"
worlds() { echo "build/$1/Godot/app_userdata/Project Colony/worlds"; }
timeout 900 "$G" --headless --path "build/src_$FROM" -s tools/make_update_world.gd -- --name="Update World" >build/uw_make.log 2>&1
grep -a "^MAKE WORLD" build/uw_make.log | tr -d '\r' | tee build/uw_make.txt
ID=$(sed -nE 's/^MAKE WORLD OK id=([^ ]+) .*/\1/p' build/uw_make.txt)
[ -n "$ID" ] || { tail -20 build/uw_make.log; stop "no world"; }
W="$(worlds udA)/$ID"
[ -f "$W/world.json" ] || stop "the save is not where the game keeps it: $W"
keep() { cp "$1/world.json" "build/uw_$2.json"; echo "$2: $(python tools/world_facts.py show "build/uw_$2.json")"; }
same() {   # $1 = label, $2 / $3 = kept saves, $4 = compare (default) or compare-nohero
	python tools/world_facts.py "${4:-compare}" "build/uw_$2.json" "build/uw_$3.json" >build/uw_cmp.txt 2>&1
	local rc=$?
	tr -d '\r' <build/uw_cmp.txt | sed 's/^/   /' | head -20
	check "$1" "$rc"
}
keep "$W" made

serve() {   # $1 = exe, $2 = version (its source joins), $3 = name, $4 = port: load the world, one player in and out, saved
	local log="build/uw_$3.log" jl="build/uw_$3_join.log" pid rc=-1 i
	"$1" --headless --log-file "$(winpath "$log")" -- --server "$ID" "--port=$4" >"build/uw_$3.out" 2>&1 &
	pid=$!
	for i in $(seq 1 120); do
		cat "$log" "build/uw_$3.out" 2>/dev/null | grep -aq "COLONY SERVER READY" && break
		kill -0 $pid 2>/dev/null || break
		sleep 1
	done
	timeout 150 "$G" --headless --path "build/src_$2" -s tools/server_join_check.gd -- --join "--port=$4" --stop >"$jl" 2>&1
	grep -a "^CHECK " "$jl" | tr -d '\r' | sed 's/^/   join: /'
	for i in $(seq 1 30); do kill -0 $pid 2>/dev/null || break; sleep 1; done
	if kill -0 $pid 2>/dev/null; then kill $pid; else wait $pid; rc=$?; fi
	cat "build/uw_$3.out" >>"$log"
	grep -ahE "UPDATER: running|^COLONY SERVER STOPPED|^Project Colony server:" "$log" | tr -d '\r' | awk '!seen[$0]++' | sed 's/^/   /'
	check "$3: a player joined the world on the $2 exe" "$(grep -aq '^CHECK JOIN OK pid=0 admin=true stop=true' "$jl"; echo $?)"
	check "$3: the $2 exe saved the world and stopped (exit $rc)" "$([ "$rc" = 0 ] && grep -aq 'stopping, world saved' "$log"; echo $?)"
}
updated() {   # $1 = exe path, $2 = log of the old run: installed, on disk, relaunched. Sets NEWPID
	exe_rate_limited "$2" "UPDATER: update available"
	check "$3 started as $FROM" "$(haslog "$2" "UPDATER: running $FROM")"
	check "$3 installed $TO and relaunched" "$(haslog "$2" "UPDATER: installed $TO, launched pid")"
	check "$3 exe on disk has the published $TO sha256" "$([ -n "$SHA_TO" ] && [ "$(sha "$1")" = "$SHA_TO" ]; echo $?)"
	NEWPID=$(sed -nE 's/.*launched pid ([0-9]+).*/\1/p' "$2" | tail -1)
}

echo "== A. server way"
rm -rf build/udB; cp -r build/udA build/udB   # B gets the made world, before a server moves its hero home
mkdir -p build/runA; cp build/from.exe build/runA/ProjectColony.exe
serve build/runA/ProjectColony.exe "$FROM" A_old 41791
keep "$W" A_old
same "A: $FROM loaded and saved the made world: same day and buildings" made A_old compare-nohero
files() { (cd "$W" && sha256sum *.json | sort -k2); }
files >build/uw_A_files0.txt
timeout 420 build/runA/ProjectColony.exe --headless --update-auto --log-file "$(winpath build/uw_A_update.log)" >build/uw_A_update.out 2>&1
echo "   old exe exit=$?"
cat build/uw_A_update.out >>build/uw_A_update.log
grep -ah "UPDATER:" build/uw_A_update.log | awk '!seen[$0]++' | sed 's/^/   /' | tail -8
updated build/runA/ProjectColony.exe build/uw_A_update.log "A:"
sleep 15   # the relaunched game reaches its title and lists the worlds
[ -n "$NEWPID" ] && taskkill /PID "$NEWPID" /F >/dev/null 2>&1
sleep 2
files >build/uw_A_files1.txt
check "A: the update and the first $TO start left every save file as it was" "$(cmp -s build/uw_A_files0.txt build/uw_A_files1.txt; echo $?)"
serve build/runA/ProjectColony.exe "$TO" A_new 41792
keep "$W" A_new
same "A: $TO has the same day and buildings" A_old A_new compare-nohero

if [ "$WAY" != server ]; then
	echo "== B. player's way, world open while it updates"
	export APPDATA="$(winpath build/udB)"
	W="$(worlds udB)/$ID"
	mkdir -p build/runB; cp build/from.exe build/runB/ProjectColony.exe
	cat >build/uw_win.ps1 <<'P'
param([string]$do, [string]$a, [int]$x, [int]$y)
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type -Name U -Namespace W -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y); [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, System.UIntPtr e);'
[void][W.U]::SetProcessDPIAware()
if ($do -eq 'shot') {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size)
  $i.Save($a); Write-Output "screen $($b.Width)x$($b.Height)"
}
if ($do -eq 'click') {
  [void][W.U]::SetCursorPos($x - 5, $y); Start-Sleep -Milliseconds 200
  [void][W.U]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
  [W.U]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 120
  [W.U]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
}
P
	ps() { powershell -NoProfile -ExecutionPolicy Bypass -File build/uw_win.ps1 "$@" | tr -d '\r'; }
	shot() { echo "   $1: $(ps shot "$(winpath "build/uw_$1.png")")"; }
	RULE="uw-block-$$"
	powershell -NoProfile -Command "New-NetFirewallRule -DisplayName '$RULE' -Direction Outbound -Action Block -Program '$(cygpath -w "$PWD/build/runB/ProjectColony.exe")' | Out-Null; Get-NetFirewallProfile | ForEach-Object { \$_.Name + ' firewall on: ' + \$_.Enabled }"
	LB=build/uw_B_update.log
	build/runB/ProjectColony.exe --update-auto --log-file "$(winpath $LB)" >build/uw_B_update.out 2>&1 &
	PB=$!
	for i in $(seq 1 50); do grep -aqE "UPDATER: (check failed|update available)" $LB 2>/dev/null && break; sleep 1; done
	check "B: the first check failed (network blocked), so the world can be opened first" "$(haslog $LB "UPDATER: check failed")"
	sleep 4
	shot b_title
	[ -n "$CLICK" ] && ps click -x "${CLICK%,*}" -y "${CLICK#*,}"
	sleep 12
	shot b_playing
	powershell -NoProfile -Command "Remove-NetFirewallRule -DisplayName '$RULE'"
	for i in $(seq 1 300); do kill -0 $PB 2>/dev/null || break; sleep 1; done
	kill -0 $PB 2>/dev/null && { shot b_stuck; kill $PB; }
	cat build/uw_B_update.out >>$LB
	grep -ah "UPDATER:" $LB | awk '!seen[$0]++' | sed 's/^/   /' | tail -10
	updated build/runB/ProjectColony.exe $LB "B:"
	check "B: the open world was saved before the update" "$(haslog $LB "UPDATER: saved world before update (ok)")"
	keep "$W" B_old
	same "B: the save made by the update matches the world that was opened, hero position too" made B_old
	check "B: that save is newer (the world really ran)" "$(cmp -s build/uw_made.json build/uw_B_old.json; [ $? = 1 ]; echo $?)"
	sleep 20
	shot b_new_title
	[ -n "$CLICK" ] && ps click -x "${CLICK%,*}" -y "${CLICK#*,}"
	sleep 15
	shot b_new_playing
	[ -n "$NEWPID" ] && taskkill /PID "$NEWPID" >/dev/null 2>&1   # no /F: the window's close button, which saves
	alive() { [ -n "$NEWPID" ] && [ -n "$(powershell -NoProfile -Command "(Get-Process -Id $NEWPID -ErrorAction SilentlyContinue).Id" | tr -d '\r')" ]; }
	for i in $(seq 1 30); do alive || break; sleep 1; done
	alive && { shot b_close_stuck; taskkill /PID "$NEWPID" /F >/dev/null 2>&1; }
	keep "$W" B_new
	check "B: the $TO game loaded and saved the world" "$(cmp -s build/uw_B_old.json build/uw_B_new.json; [ $? = 1 ]; echo $?)"
	same "B: $TO has the same day, hero position and buildings" B_old B_new
fi

SE=$(cat build/uw_*.log | grep -acE 'SCRIPT ERROR|CrashHandler|Program crashed')
grep -ahE "SCRIPT ERROR|CrashHandler|Program crashed" build/uw_*.log | sort | uniq -c | head -10
check "no script error or crash in any log ($SE)" "$([ "$SE" = 0 ]; echo $?)"
if [ "$BADN" = 0 ]; then echo "UPDATEWORLD OK $N checks"; else echo "UPDATEWORLD BAD $BADN/$N"; exit 1; fi
