#!/usr/bin/env bash
# Lane gov-laws: the Government laws that act (work day, night work fires, petitions answered, bounties) give the same
# state hashes on every OS. Downloads Godot 4.7.2 for the runner (Linux x86_64, or the Windows win64 console exe under
# Git Bash), imports, then runs tools/cit_laws_xplat.gd on each of SEEDS (default "11 3") in parallel. Prints each
# seed's CITLAWS lines (compare the "CITLAWS h" / "CITLAWS end" lines between the Linux and Windows logs), then
# "script errors: N" and "CITLAWS XPLAT ok" (every seed printed CITLAWS OK, no script errors) / "CITLAWS XPLAT BAD".
# Linux:   cloudtest --committed --timeout 40 --artifacts "citlaws_out/**" -- "bash tools/cloud_cit_laws_xplat.sh"
# Windows: cloudtest --committed --os windows --timeout 40 --artifacts "citlaws_out/**" -- "bash tools/cloud_cit_laws_xplat.sh"
set -u
SEEDS=${SEEDS:-11 3}
TICKS=${TICKS:-21600}
EVERY=${EVERY:-1800}
OUT=citlaws_out
mkdir -p "$OUT"
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
GD=../godot_dl
mkdir -p "$GD"
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "unknown OS $(uname -s)"; echo "CITLAWS XPLAT BAD"; exit 1 ;;
esac
if [ ! -x "$G" ]; then
	curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "godot download failed"; echo "CITLAWS XPLAT BAD"; exit 1; }
	if command -v unzip >/dev/null 2>&1; then
		unzip -q -o "$GD/g.zip" -d "$GD"
	elif [ "$OSN" != "windows" ]; then
		python3 -m zipfile -e "$GD/g.zip" "$GD"
	else
		powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
	fi
	chmod +x "$G" 2>/dev/null
fi
[ -x "$G" ] || [ -f "$G" ] || { echo "godot binary missing: $G"; ls "$GD"; echo "CITLAWS XPLAT BAD"; exit 1; }
echo "os=$OSN arch=$(uname -m) godot=$G"
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . "$OUT/import_$OSN.log" || exit 1
for sd in $SEEDS; do
	"$G" --headless --path . -s tools/cit_laws_xplat.gd -- --seed="$sd" --ticks="$TICKS" --every="$EVERY" \
		>"$OUT/${OSN}_seed$sd.log" 2>&1 &
done
wait
ALL=ok
ERRS=0
for sd in $SEEDS; do
	L="$OUT/${OSN}_seed$sd.log"
	echo "== $OSN seed $sd"
	grep -h "^CITLAWS" "$L"
	n=$(grep -c "SCRIPT ERROR\|Parse Error\|Failed to load script" "$L")
	if [ "$n" -gt 0 ]; then
		grep -h -A2 "SCRIPT ERROR\|Parse Error\|Failed to load script" "$L" | head -20
	fi
	ERRS=$((ERRS + n))
	grep -q "^CITLAWS OK$" "$L" || ALL=BAD
done
echo "script errors: $ERRS"
[ "$ERRS" -eq 0 ] || ALL=BAD
echo "CITLAWS XPLAT $ALL"
