#!/usr/bin/env bash
# Slow-link release gate (lane updater-dl): the game's own updater must finish a big download on a slow, flaky home
# link. Before v0.2.5 every HTTPRequest had a 60 s TOTAL timeout, so a 131 MB exe on a ~4.8 Mbit/s link always died at
# ~36 MB ("network error 13"). A throttled local server (tools/slow_http_server.py, <= 300,000 B/s) serves a fake newer
# release named by the test-only --update-url; the game finds it and, with --update-auto, downloads it:
#   A. Windows: the exported v0.0.1 exe updates ITSELF to the exported v0.0.2 exe (>= 60 MB, so well past 60 s):
#      sha verified, swapped, relaunched, the exe on disk hashes as v0.0.2.
#      Linux: the game from source downloads a 64 MB asset (--update-download-only) and verifies its sha.
#   B. The server drops the connection once at ~40%: the updater must retry with a Range request and land (sha ok).
#   C. The server goes silent mid-file (holds the connection open, sends nothing for 70 s): the stall watchdog must
#      cancel, retry with a Range request and land (a 20 MB asset).
# B and C run --update-download-only (download + verify, no install; the install is the same code A just ran).
# Prints "SLOW OK <n> checks" or "SLOW BAD <failed>/<n>" plus "SLOW <case> <bytes> bytes in <s> s". Logs: slow_out/.
# Release gate (both):
# cloudtest --committed --keep-run --timeout 40 --artifacts "slow_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_updater_slow.sh"
# cloudtest --committed --os windows --keep-run --timeout 60 --artifacts "slow_out/**" -- "bash tools/cloud_updater_slow.sh"
set -u
export MSYS_NO_PATHCONV=1
OUT=$PWD/slow_out
mkdir -p "$OUT" build gd
RATE=${SLOW_RATE:-300000}
# one port per case (A 8767, B 8768, C 8769): on Windows a server left from the case before kept 8767 listening
# without answering (run 50243478623: C's check timed out, C's own server saw 0 requests)
PORT0=8767
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WIN=1; PY=python ;; *) WIN=0; PY=python3 ;; esac
winpath() { if [ "$WIN" = 1 ]; then cygpath -m "$1"; else echo "$1"; fi; }

N=0; BADN=0
check() {   # $1 = label, $2 = 0 when ok
	N=$((N + 1))
	if [ "$2" = "0" ]; then echo "CHECK ok   $1"; else echo "CHECK FAIL $1"; BADN=$((BADN + 1)); fi
}
haslog() { grep -q "$2" "$1"; echo $?; }
set_version() {
	sed -i '/^config\/version=/d' project.godot
	sed -i "s/^\[application\]\$/[application]\n\nconfig\/version=\"$1\"/" project.godot
}

# --- the game: Windows = two exports (as tools/cloud_updater_e2e_win.sh), Linux = the editor binary on the source ----
if [ "$WIN" = 1 ]; then
	REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
	curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || { echo "godot download failed"; echo "SLOW BAD"; exit 1; }
	7z x -y -ogd gd/g.zip >/dev/null
	G=gd/Godot_v4.7.2-stable_win64_console.exe
	[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
	TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
	mkdir -p "$TPL"
	curl -sSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || { echo "template download failed"; echo "SLOW BAD"; exit 1; }
	7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
	cp -r gd/tpl/templates/. "$TPL/"
	[ -f export_presets.cfg ] || { echo "no export_presets.cfg"; echo "SLOW BAD"; exit 1; }
	for v in 0.0.1 0.0.2; do
		set_version "$v"
		mkdir -p "build/v$v"
		bash tools/godot_import.sh "$G" . "$OUT/import_$v.log" || exit 1
		"$G" --headless --path . --export-release "Windows Desktop" "build/v$v/ProjectColony.exe" >"$OUT/export_$v.log" 2>&1
		[ -s "build/v$v/ProjectColony.exe" ] || { tail -20 "$OUT/export_$v.log"; echo "EXPORT $v BAD"; echo "SLOW BAD"; exit 1; }
		echo "EXPORT $v OK $(stat -c %s "build/v$v/ProjectColony.exe")"
	done
	git checkout -- project.godot 2>/dev/null
	mkdir -p run && cp build/v0.0.1/ProjectColony.exe run/
	game() { run/ProjectColony.exe --headless "$@"; }
else
	G=$PWD/Godot_v4.7.2-stable_linux.x86_64
	set_version 0.0.1
	bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
	game() { "$G" --headless --path . "$@"; }
fi

# --- the fake releases: one folder per case, each with its asset + .sha256 + latest.json ------------------------------
port_of() { case "$1" in a) echo $PORT0 ;; b) echo $((PORT0 + 1)) ;; *) echo $((PORT0 + 2)) ;; esac; }
mk_rel() {   # $1 = folder, $2 = asset file to serve as ProjectColony.exe
	local BASE="http://127.0.0.1:$(port_of "$1")"
	mkdir -p "srvs/$1"
	cp "$2" "srvs/$1/ProjectColony.exe"
	echo "$(sha256sum "srvs/$1/ProjectColony.exe" | cut -d' ' -f1)  ProjectColony.exe" >"srvs/$1/ProjectColony.exe.sha256"
	cat >"srvs/$1/latest.json" <<EOF
{"tag_name": "v0.0.2", "draft": false, "prerelease": false, "html_url": "$BASE/release",
 "assets": [{"name": "ProjectColony.exe", "browser_download_url": "$BASE/$1/ProjectColony.exe"},
            {"name": "ProjectColony.exe.sha256", "browser_download_url": "$BASE/$1/ProjectColony.exe.sha256"}]}
EOF
}
head -c $((64 * 1048576)) /dev/urandom >build/big.bin
head -c $((20 * 1048576)) /dev/urandom >build/mid.bin
if [ "$WIN" = 1 ]; then mk_rel a build/v0.0.2/ProjectColony.exe; else mk_rel a build/big.bin; fi
mk_rel b build/big.bin
mk_rel c build/mid.bin
ASIZE=$(stat -c %s srvs/a/ProjectColony.exe)
echo "assets: a=$ASIZE b=$(stat -c %s srvs/b/ProjectColony.exe) c=$(stat -c %s srvs/c/ProjectColony.exe) at $RATE B/s"
check "A asset >= 60 MB (so the download runs well past 60 s)" "$([ "$ASIZE" -ge $((60 * 1048576)) ]; echo $?)"
check "throttle <= 300 KB/s" "$([ "$RATE" -le 307200 ]; echo $?)"

listeners() {   # who listens on port $1 (diagnostics)
	if [ "$WIN" = 1 ]; then netstat -ano -p tcp | grep -E "[:.]$1 .*LISTEN" ; else (ss -ltnp 2>/dev/null || netstat -ltnp 2>/dev/null) | grep -E "[:.]$1 "; fi
}
serve() {   # $1 = log name, $2 = folder (sets the port), rest = server flags
	local name=$1
	PORT=$(port_of "$2")
	shift 2
	$PY tools/slow_http_server.py --port $PORT --dir srvs --rate "$RATE" "$@" 2>"$OUT/server_$name.log" &
	SRV=$!
	sleep 2
	# the server must answer before the game starts; else say who holds the port (the probe is not an exe request).
	# Body goes to the shell's /dev/null: with MSYS_NO_PATHCONV=1 a native curl.exe can't open "-o /dev/null" and
	# fails even when the server answered.
	local code
	code=$(curl -s -m 10 -w '%{http_code}' "http://127.0.0.1:$PORT/none" 2>/dev/null | tail -c 3)
	if [ -z "$code" ] || [ "$code" = "000" ]; then
		echo "SERVE $name: no answer on port $PORT; listeners:"
		listeners "$PORT"
	fi
}
unserve() {   # stop the server and make sure its port is free (on Windows also by its Windows pid, never by name)
	local wp=""
	[ "$WIN" = 1 ] && wp=$(cat "/proc/$SRV/winpid" 2>/dev/null)
	kill "$SRV" 2>/dev/null
	[ -n "$wp" ] && taskkill //PID "$wp" //F >/dev/null 2>&1
	wait "$SRV" 2>/dev/null
	local i
	for i in $(seq 1 10); do
		[ -z "$(listeners "$PORT")" ] && return
		sleep 1
	done
	echo "UNSERVE: port $PORT still listening:"
	listeners "$PORT"
}
took() {   # $1 = case, $2 = log: "SLOW <case> <bytes> bytes in <s> s" from the updater's own line
	local l
	l=$(sed -nE 's/.*download-only ok ([0-9]+) bytes in ([0-9.]+) s.*/\1 bytes in \2 s/p' "$2" | tail -1)
	echo "SLOW $1 ${l:-no download-only line}"
}

# --- A: a big download on a slow link -------------------------------------------------------------------------------
serve a a
BASE="http://127.0.0.1:$PORT"
S=$(date +%s)
if [ "$WIN" = 1 ]; then
	timeout 1500 run/ProjectColony.exe --headless --update-url="$BASE/a/latest.json" --update-auto \
		--log-file "$(winpath "$OUT/a.log")" >"$OUT/a.out" 2>&1
	E=$?
	cat "$OUT/a.out" >>"$OUT/a.log"
else
	timeout 1500 bash -c "$(declare -f game); G='$G'; game --update-url=$BASE/a/latest.json --update-auto --update-download-only=$OUT/a.bin" \
		>"$OUT/a.log" 2>&1
	E=$?
fi
T=$(( $(date +%s) - S ))
unserve
grep "UPDATER" "$OUT/a.log" | head -40
echo "SLOW A $ASIZE bytes in $T s (wall, exit $E)"
check "A finished by itself (exit 0)" "$([ "$E" = "0" ]; echo $?)"
check "A took more than 60 s (the old total timeout)" "$([ "$T" -gt 60 ]; echo $?)"
check "A sha256 verified" "$(haslog "$OUT/a.log" "sha256 ok $(cut -d' ' -f1 srvs/a/ProjectColony.exe.sha256)")"
check "A no FAILED" "$(! grep -q 'FAILED' "$OUT/a.log"; echo $?)"
if [ "$WIN" = 1 ]; then
	check "A installed + relaunched" "$(haslog "$OUT/a.log" 'installed v0.0.2, launched pid')"
	NOW=$(sha256sum run/ProjectColony.exe | cut -d' ' -f1)
	check "A exe on disk is v0.0.2" "$([ "$NOW" = "$(sha256sum build/v0.0.2/ProjectColony.exe | cut -d' ' -f1)" ]; echo $?)"
	# the relaunched v0.0.2 (by its pid, never by name): stop it and wait until it is gone
	NPID=$(sed -nE 's/.*launched pid ([0-9]+).*/\1/p' "$OUT/a.log" | tail -1)
	if [ -n "$NPID" ]; then
		for i in $(seq 1 20); do
			tasklist //FI "PID eq $NPID" 2>/dev/null | grep -q " $NPID " || break
			taskkill //PID "$NPID" //F >/dev/null 2>&1
			sleep 1
		done
		echo "A: relaunched pid $NPID gone=$(tasklist //FI "PID eq $NPID" 2>/dev/null | grep -q " $NPID " && echo no || echo yes)"
	fi
	# B and C start from the OLD exe in a folder of their own: run/ may still be held by the relaunched game (run
	# 50236368993: the copy back failed, B and C ran v0.0.2, saw "up to date" and sat until the 1200 s timeout)
	mkdir -p run_bc && cp build/v0.0.1/ProjectColony.exe run_bc/
	game() { run_bc/ProjectColony.exe --headless "$@"; }
else
	took A "$OUT/a.log"
	check "A file on disk matches" "$([ "$(stat -c %s "$OUT/a.bin" 2>/dev/null)" = "$ASIZE" ]; echo $?)"
fi

# --- B / C: download-only through a broken link ---------------------------------------------------------------------
broken() {   # $1 = case, $2 = folder, rest = server flags
	local c=$1 dir=$2
	shift 2
	serve "$c" "$dir" --break-file ProjectColony.exe "$@"
	local BASE="http://127.0.0.1:$PORT"
	local dst
	dst=$(winpath "$OUT/$c.bin")
	S=$(date +%s)
	timeout 1200 bash -c "$(declare -f game); G='${G:-}'; game --update-url=$BASE/$dir/latest.json --update-auto --update-download-only=$dst" \
		>"$OUT/$c.log" 2>&1
	E=$?
	T=$(( $(date +%s) - S ))
	unserve
	grep "UPDATER" "$OUT/$c.log" | head -40
	cat "$OUT/server_$c.log"
	took "$c" "$OUT/$c.log"
	local size
	size=$(stat -c %s "srvs/$dir/ProjectColony.exe")
	check "$c ran the old version (v0.0.1)" "$(haslog "$OUT/$c.log" 'UPDATER: running v0.0.1')"
	check "$c finished by itself (exit 0) after $T s" "$([ "$E" = "0" ]; echo $?)"
	check "$c sha256 verified" "$(haslog "$OUT/$c.log" "sha256 ok $(cut -d' ' -f1 "srvs/$dir/ProjectColony.exe.sha256")")"
	check "$c resumed with a Range request" "$(haslog "$OUT/$c.log" 'UPDATER: resuming at')"
	check "$c server answered 206" "$(haslog "$OUT/server_$c.log" ' -> 206 ')"
	# Godot deletes a broken request's file, so the updater fetches pieces (game/updater.gd SEG_BYTES): after the
	# break only the broken piece may come again. Before: the whole file was re-sent from byte 0 (run 50236339849).
	local zero sent
	zero=$(grep -c 'ProjectColony.exe range=0-' "$OUT/server_$c.log")
	sent=$(sed -nE 's/.*ProjectColony.exe range=.* sent=([0-9]+) .*/\1/p' "$OUT/server_$c.log" | awk '{s += $1} END {print s + 0}')
	echo "SLOW $c server sent ${sent:-0} bytes for a $size-byte file ($zero requests from byte 0)"
	check "$c never started over from byte 0 ($zero requests from 0)" "$([ "$zero" = "1" ]; echo $?)"
	check "$c re-sent at most one 8 MiB piece (sent ${sent:-0} for $size)" "$([ "${sent:-0}" -le $((size + 8 * 1048576)) ]; echo $?)"
	check "$c file on disk is whole" "$([ "$(stat -c %s "$OUT/$c.bin" 2>/dev/null)" = "$size" ]; echo $?)"
	check "$c no FAILED" "$(! grep -q 'FAILED' "$OUT/$c.log"; echo $?)"
}
broken B b --drop-at $((64 * 1048576 * 2 / 5))
check "B server dropped the link" "$(haslog "$OUT/server_B.log" ' drop ')"
broken C c --stall-at $((20 * 1048576 / 2)) --stall-s 70
check "C server stalled" "$(haslog "$OUT/server_C.log" 'stalling at byte')"
check "C watchdog called it stalled" "$(haslog "$OUT/C.log" 'download stalled at')"

grep -h "SCRIPT ERROR" "$OUT"/*.log | head -10
SE=$(cat "$OUT"/*.log | grep -c 'SCRIPT ERROR')
check "no SCRIPT ERROR in any run ($SE)" "$([ "$SE" = "0" ]; echo $?)"
rm -f "$OUT"/*.bin
if [ "$BADN" = "0" ]; then echo "SLOW OK $N checks"; else echo "SLOW BAD $BADN/$N"; exit 1; fi
