#!/usr/bin/env bash
# Lane army-xplat (f): the 6-player PvP war replay on this OS. Downloads Godot 4.7.2 for the runner (Linux x86_64,
# Windows win64 console exe under Git Bash, macOS universal) like tools/cloud_lockstep_xplat.sh, imports, then:
#   MODE=replay (default): tools/army_pvp_replay.gd on the ON and OFF fixtures (tools/fixtures/lockstep_xplat_army_pvp
#     .json / _pvp_off.json; FIXTURE_ON / FIXTURE_OFF override), RUNS (1) times each, in parallel. Logs
#     xplat_out/pvp_<os>_<role>_run<N>.log. Prints the PVP start/hooks/flip/prot/end/recorder_match/RESULT lines of
#     run 1, then "script errors: N" and ONE verdict line:
#       PVP XPLAT ok os=<os> on=<notes> off=ok            (both roles ok, recorder hashes equal, no script error)
#       PVP XPLAT FAIL os=<os> <reasons>
#   MODE=record: tools/army_xplat_fixture.gd --scenario=pvp -> xplat_out/lockstep_xplat_army_pvp.json + _off.json,
#     then replays both here (the verdict as above); copy them to tools/fixtures/ to commit.
#     Re-recorded 12-10 on lane/v020-int 60ef27e7 (run 20261210-161353-731635): on = end hash 4161004737, off =
#     332355451, both at tick 57000, recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-10 on lane/world-fog 880df62b (army units are vision sources; run 20261210-210629-49084a):
#     on = 3005436025, off = 2924749757, tick 57000, recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-11 on lane/v021-ladder c9c6e0db (army re-picks staggered by unit id; run 20261211-121452-8392e8):
#     on = 1701522084, off = 440862564, tick 57000, recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-11 on lane/v021-ladder2 4a80821a (kill re-thinks staggered over 3 ticks, blocked rows retry
#     every 2nd tick, closing rows act every 3rd tick; run 20261211-135358-0936e8): on = 895188714, off = 440862564,
#     tick 57000, recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-11 on lane/v021-ladder3 623f9d87 (per-tick pick budget, hot rows walking in act every 3rd
#     tick; run 20261211-145530-97c4fc): on = 3238763485, off = 440862564, tick 57000, recorder_match checked=63
#     diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-11 on lane/v021-ladder4 2676422f (morale on a 2 s phase by unit id; run
#     20261211-172026-9151cb): on = 1782727503, off = 3650950684, tick 57000, recorder_match checked=63 diff=0
#     both, PVP XPLAT ok os=linux.
#     Re-recorded 12-15 on lane/v024-levels-b 8a7cca0a (RES_COUNT 22 -> 27 pads every colony array; run
#     20261215-083831-d0b341): on = 4025717613, off = 455474078, tick 57000, recorder_match checked=63 diff=0 both,
#     PVP XPLAT ok os=linux.
#     Re-recorded 12-21 on lane/lv-port c1e4dfa9 (levels merged onto main ac6a368d; run 20261221-195334-26c784):
#     on = 1887698858, off = 3341789842, tick 57000, recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-23 on lane/join-5b a72cba77d (run 20261223-202402-5bac57), "on" only: 2 of 63 rows, first tick
#     38700, only the players' part (36d39fe5d: a hero is left alone for 30 s after a knock-out). The end hash and
#     "off" are the old ones; recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-24 on lane/v032-join 6aa16787d (nobody ages while his player is away, f4159bd69; run
#     20261224-205937-7b2545): on = 2008273646, off = 1002859433, tick 57000, 7 of 63 rows from tick 51300, only the
#     players' part; recorder_match checked=63 diff=0 both, PVP XPLAT ok os=linux.
#     Re-recorded 12-25 on lane/v034-join aa2dbe573 (an absence counts to the second for everybody, 32abe82de; run
#     20261225-181333-55c6c0): on = 928166529, off = 2771810347, tick 57000, 9 of 63 rows from tick 49500, only the birth
#     ticks and the rest_left of player 3's people (run 20261225-181425-844abb); recorder_match checked=63 diff=0 both,
#     PVP XPLAT ok os=linux.
# Linux:   cloudtest --committed --timeout 60 --artifacts "xplat_out/**" -- "bash tools/cloud_army_pvp_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 60 --artifacts "xplat_out/**" -- "bash tools/cloud_army_pvp_xplat.sh"
# Record:  cloudtest --committed --timeout 60 --artifacts "xplat_out/**" -- "MODE=record bash tools/cloud_army_pvp_xplat.sh"
set -u
MODE=${MODE:-replay}
RUNS=${RUNS:-1}
OUT=xplat_out
mkdir -p "$OUT"
ABS=$(pwd)
ON=${FIXTURE_ON:-res://tools/fixtures/lockstep_xplat_army_pvp.json}
OFF=${FIXTURE_OFF:-res://tools/fixtures/lockstep_xplat_army_pvp_off.json}
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "PVP XPLAT FAIL unknown_os"; exit 1 ;;
esac
# XPLAT_GODOT=<binary>: use this Godot; the tree is already imported (after tools/cloud_suite.sh in the same job).
[ -z "${XPLAT_GODOT:-}" ] || G=$XPLAT_GODOT
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "PVP XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "PVP XPLAT FAIL no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
git log --oneline -1 2>/dev/null
# Hang guard (L11-fix): a parse error in a script a runner loads stops it before quit(), and headless Godot then idles
# until the cloud job times out (gate run 48719070686 sat 60 min). gd_run <log> <godot args...> runs Godot with its
# output in <log>, kills it at the first "Parse Error"/"Compile Error" line (or after GD_MAX_MIN minutes) and says so.
# Passing runs never print those lines (any SCRIPT ERROR already fails the check), so they are unchanged.
GD_MAX_MIN=${GD_MAX_MIN:-45}
gd_run() {
	local log=$1 pid n=0
	shift
	"$G" "$@" >"$log" 2>&1 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		sleep 2
		n=$((n + 2))
		if grep -q "Parse Error\|Compile Error" "$log" 2>/dev/null; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL parse error, Godot killed: $log"
			grep -m3 -A2 "Parse Error\|Compile Error" "$log"
			break
		fi
		if [ "$n" -ge $((GD_MAX_MIN * 60)) ]; then
			kill -9 "$pid" 2>/dev/null
			echo "GUARD FAIL no exit after $GD_MAX_MIN min, Godot killed: $log"
			break
		fi
	done
	wait "$pid" 2>/dev/null
	return 0
}
if [ -z "${XPLAT_GODOT:-}" ]; then
	bash tools/godot_import.sh "$G" . "$OUT/import_$OSN.log" || { echo "PVP XPLAT FAIL import"; exit 1; }
fi

if [ "$MODE" = "record" ]; then
	ON="$ABS/$OUT/lockstep_xplat_army_pvp.json"
	OFF="$ABS/$OUT/lockstep_xplat_army_pvp_off.json"
	gd_run "$OUT/pvp_record.log" --headless --path . -s tools/army_xplat_fixture.gd -- --scenario=pvp --out="$ON" \
		--out_off="$OFF"
	grep -h "^GEN" "$OUT/pvp_record.log" | grep -v "^GEN tick="
	grep -h -A3 "SCRIPT ERROR" "$OUT/pvp_record.log" | head -20
fi

for role in on off; do
	fx=$ON
	[ "$role" = "off" ] && fx=$OFF
	i=1
	while [ "$i" -le "$RUNS" ]; do
		gd_run "$OUT/pvp_${OSN}_${role}_run$i.log" --headless --path . -s tools/army_pvp_replay.gd -- --fixture="$fx" &
		i=$((i + 1))
	done
done
wait
WHY=""
NOTE_ON=""
for role in on off; do
	L="$OUT/pvp_${OSN}_${role}"
	echo "== role $role"
	grep -h "^PVP start\|^PVP hooks\|^PVP note\|^PVP flip\|^PVP prot\|^PVP rec tick=[0-9]* DIFF\|^PVP end\|^PVP recorder_match\|^PVP RESULT\|^PVP error" "${L}_run1.log" | head -60
	i=1
	while [ "$i" -le "$RUNS" ]; do
		R=$(grep "^PVP RESULT" "${L}_run$i.log")
		if [ -z "$R" ]; then
			WHY="$WHY $role:run$i:no_result"
		elif ! echo "$R" | grep -q " ok"; then
			WHY="$WHY $role:run$i:$(echo "$R" | sed 's/^PVP RESULT role=[a-z]* FAIL //' | cut -c1-300)"
		elif [ "$role" = "on" ] && [ "$i" = "1" ]; then
			NOTE_ON=$(echo "$R" | sed 's/^PVP RESULT role=on ok //' | tr ' ' ',')
		fi
		i=$((i + 1))
	done
	if [ "$RUNS" -gt 1 ]; then
		a=$(grep "^PVP tick=\|^PVP end\|^PVP flip\|^PVP prot" "${L}_run1.log" | sed 's/ ms=.*//' | cksum)
		i=2
		while [ "$i" -le "$RUNS" ]; do
			b=$(grep "^PVP tick=\|^PVP end\|^PVP flip\|^PVP prot" "${L}_run$i.log" | sed 's/ ms=.*//' | cksum)
			[ "$a" = "$b" ] || WHY="$WHY $role:run$i:runs_differ"
			i=$((i + 1))
		done
	fi
done
ERRS=$(cat "$OUT"/pvp_"${OSN}"_*_run*.log | grep -c "SCRIPT ERROR")
echo "script errors: $ERRS"
[ "$ERRS" = "0" ] || { WHY="$WHY script_errors=$ERRS"; grep -h -A3 "SCRIPT ERROR" "$OUT"/pvp_"${OSN}"_*_run*.log | head -20; }
if [ -z "$WHY" ]; then
	echo "PVP XPLAT ok os=$OSN on=${NOTE_ON:-ok} off=ok"
else
	echo "PVP XPLAT FAIL os=$OSN$WHY"
fi
