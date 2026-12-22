#!/usr/bin/env bash
# Lane sun-l3: tests/test_weather.gd alone on this OS (cloudtest Linux or Windows). Prints the runner's lines for the
# file, "WXDIGEST <n>" (the cross-platform digest; tests/test_weather.gd pins it as WX_DIGEST) and one gate line:
#   WEATHER XPLAT [<os>] ok digest=<n> | WEATHER XPLAT [<os>] BAD <why>
# Linux:   cloudtest --committed --timeout 30 --artifacts "xplat_out/**" -- "bash tools/cloud_weather_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 40 --artifacts "xplat_out/**" -- "bash tools/cloud_weather_xplat.sh"
set -u
OUT=xplat_out
mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "WEATHER XPLAT [unknown] BAD unknown_os $(uname -s)"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "WEATHER XPLAT [$OSN] BAD no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -f "$G" ] || { echo "WEATHER XPLAT [$OSN] BAD godot_missing"; exit 1; }
echo "os=$OSN arch=$(uname -m)"
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >"$OUT/import_$OSN.log" 2>&1
COLONY_TEST_ONLY=test_weather COLONY_TEST_LOCK=0 "$G" --headless --path . -s tests/run_tests.gd >"$OUT/weather_$OSN.log" 2>&1
grep -aE "^(PASS|FAIL|SKIP)|^  \[|passed, [0-9]+ failed|WXDIGEST|WXKINDS|SCRIPT ERROR|Parse Error" "$OUT/weather_$OSN.log" | cut -c1-300
SUM=$(grep -aoE "[0-9]+ passed, [0-9]+ failed" "$OUT/weather_$OSN.log" | tail -1)
DIG=$(grep -aoE "WXDIGEST -?[0-9]+" "$OUT/weather_$OSN.log" | tail -1 | cut -d' ' -f2)
DIG2=$(grep -aoE "WXDIGEST2 -?[0-9]+" "$OUT/weather_$OSN.log" | tail -1 | cut -d' ' -f2)
ERR=$(grep -ac "SCRIPT ERROR" "$OUT/weather_$OSN.log")
FAILS=$(echo "$SUM" | grep -oE "[0-9]+ failed" | cut -d' ' -f1)
if [ -z "$SUM" ] || [ -z "$DIG" ] || [ "${FAILS:-1}" != "0" ] || [ "$ERR" != "0" ]; then
	echo "WEATHER XPLAT [$OSN] BAD summary='$SUM' digest=${DIG:-none} digest2=${DIG2:-none} script_errors=$ERR"
	exit 1
fi
echo "WEATHER XPLAT [$OSN] ok digest=$DIG digest2=$DIG2 ($SUM)"
