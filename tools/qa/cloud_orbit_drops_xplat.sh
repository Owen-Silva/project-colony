#!/usr/bin/env bash
# Lane orbit-3: the drop tests on this OS, with the hash of every saved world in them. Downloads Godot like
# tools/cloud_army_pvp_xplat.sh. Compare the HASH lines of a Linux and a Windows run:
# xplat_out/hashes.txt holds only them. Judge by "DROPS XPLAT ok|FAIL" and by the md5 it prints.
#   cloudtest --committed [--os windows] --timeout 60 --artifacts "xplat_out/**" -- "bash tools/qa/cloud_orbit_drops_xplat.sh"
set -u
OUT=xplat_out
mkdir -p "$OUT" ../godot_dl
GD=../godot_dl
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	Linux*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=$GD/Godot_v4.7.2-stable_linux.x86_64 ;;
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=$GD/Godot_v4.7.2-stable_win64_console.exe ;;
	*) echo "DROPS XPLAT FAIL unknown os"; exit 1 ;;
esac
curl -sSL -o "$GD/g.zip" "$REL/$ZIP" || { echo "DROPS XPLAT FAIL no godot"; exit 1; }
if command -v unzip >/dev/null 2>&1; then
	unzip -q -o "$GD/g.zip" -d "$GD"
else
	powershell -NoProfile -Command "Expand-Archive -Force -Path '$(cd "$GD" && pwd -W)/g.zip' -DestinationPath '$(cd "$GD" && pwd -W)'"
fi
chmod +x "$G" 2>/dev/null
[ -f "$G" ] || { echo "DROPS XPLAT FAIL no godot"; exit 1; }
G=$(cd "$GD" && pwd)/$(basename "$G")
bash tools/godot_import.sh "$G" . || { echo "DROPS XPLAT FAIL import"; exit 1; }
bad=0
: > "$OUT/hashes.txt"
for T in test_orbit_drops test_army_dead_target; do
	L=$OUT/${OSN}_$T.log
	COLONY_TEST_ONLY=$T timeout 1500 "$G" --headless --path . -s tests/run_tests.gd > "$L" 2>&1
	tr -d '\r' < "$L" | grep -a "HASH drops" >> "$OUT/hashes.txt"
	echo "== $T: $(grep -aE '[0-9]+ passed' "$L" | tail -1)"
	grep -aE "^FAIL|SCRIPT ERROR|Parse Error|^  \[" "$L" | cut -c1-300 | head -30
	grep -aqE "[1-9][0-9]* passed, 0 failed" "$L" || bad=1
	grep -aqE "SCRIPT ERROR|Parse Error|Error calling" "$L" && bad=1
done
cat "$OUT/hashes.txt"
echo "$(wc -l < "$OUT/hashes.txt") hashes, md5 $(md5sum < "$OUT/hashes.txt" | cut -c1-32)"
echo "DROPS XPLAT $([ $bad = 0 ] && echo ok || echo FAIL) os=$OSN"
