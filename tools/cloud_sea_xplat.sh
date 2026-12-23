#!/usr/bin/env bash
# Lane war-l7: test_civ_landing.gd and test_civ_war.gd on this OS (Linux, or cloudtest --os windows). The sea tests print two
# digests of state hashes: a whole raid (sails, lands, robs, leaves) and a search saved half way.
# Verdict: SEAWAR XPLAT ok|FAIL os=<os> digest=<n> search=<n>
# (compare the digests of the two systems; no fixture, it moves with every sim change).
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
	*) echo "unknown OS $(uname -s)"; echo "SEAWAR XPLAT FAIL unknown_os"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "SEAWAR XPLAT FAIL no_godot"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "SEAWAR XPLAT FAIL no_godot"; exit 1; }
echo "os=$OSN arch=$(uname -m)"
"$G" --headless --path . --import > "$OUT/import.log" 2>&1
BAD=0
: > "$OUT/sea.log"
for T in test_civ_landing.gd test_civ_war.gd; do
	COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=$T "$G" --headless --path . -s tests/run_tests.gd > "$OUT/$T.log" 2>&1
	echo "== $T"
	grep -aE "^(FAIL|SAY)|passed,|SCRIPT ERROR|Parse Error" "$OUT/$T.log" | cut -c1-300 | tail -60
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$OUT/$T.log" || BAD=1
	cat "$OUT/$T.log" >> "$OUT/sea.log"
done
D=$(grep -a "^SAY seawar digest" "$OUT/sea.log" | grep -oE "[0-9]+" | head -1)
E=$(grep -a "^SAY seasearch digest" "$OUT/sea.log" | grep -oE "[0-9]+" | head -1)
if [ -n "$D" ] && [ -n "$E" ] && [ $BAD = 0 ]; then
	echo "SEAWAR XPLAT ok os=$OSN digest=$D search=$E"
else
	echo "SEAWAR XPLAT FAIL os=$OSN digest=${D:-none} search=${E:-none}"
	exit 1
fi
