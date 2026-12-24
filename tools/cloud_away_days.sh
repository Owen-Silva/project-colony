#!/usr/bin/env bash
# v0.3.1: tools/away_days.gd on this OS (Linux, or cloudtest --os windows): two colonies, one player away from day 5 to 288.
# Prints its lines and ONE verdict:
#   AWAY XPLAT ok os=<os> digest=<n>       the run is ok (and its digest is WANT, when WANT is set)
#   AWAY XPLAT FAIL os=<os> <why>
# Both systems must print the same digest. AWAY_TO, AWAY_FROM, AWAY_SEED, AWAY_EVERY, AWAY_MAX_MIN go to the script.
set -u
OUT=xplat_out
mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	Darwin*) OSN=macos; ZIP=Godot_v4.7.2-stable_macos.universal.zip; G=$GD/Godot.app/Contents/MacOS/Godot ;;
	*) echo "unknown OS $(uname -s)"; echo "AWAY XPLAT FAIL unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "AWAY XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "AWAY XPLAT FAIL no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
GD_MAX_MIN=${GD_MAX_MIN:-330}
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
"$G" --headless --path . --import >"$OUT/import_$OSN.log" 2>&1
L="$OUT/away_days_$OSN.log"
gd_run "$L" --headless --path . -s tools/away_days.gd
grep -h "^AWAY" "$L" | grep -v "^AWAY log" | cut -c1-600
echo "town log lines written: $(grep -c "^AWAY log" "$L")"
grep -h -A3 "SCRIPT ERROR" "$L" | head -20
ERR=$(grep -c "SCRIPT ERROR" "$L")
D=$(grep "^AWAY DAYS ok" "$L" | sed -E 's/.* digest=([0-9]+) .*/\1/')
if [ -z "$D" ]; then echo "AWAY XPLAT FAIL os=$OSN run"; exit 1; fi
if [ "$ERR" != "0" ]; then echo "AWAY XPLAT FAIL os=$OSN script_errors=$ERR"; exit 1; fi
if [ -n "${WANT:-}" ] && [ "$WANT" != "$D" ]; then echo "AWAY XPLAT FAIL os=$OSN digest=$D want=$WANT"; exit 1; fi
echo "AWAY XPLAT ok os=$OSN digest=$D"
