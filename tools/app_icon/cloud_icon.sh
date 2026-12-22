#!/usr/bin/env bash
# App icon on cloud (cloudtest --committed, Linux). Two modes:
#   MODE=bake    bake the icon from the game's own emblem (tools/app_icon/bake_icon.gd) into res://icon, import it
#                (so icon/icon.png.import exists), copy everything to icon_out/ (icon/ + prev/) for committing.
#   MODE=verify  (default) 1. the committed icon/* equal a fresh bake byte for byte;
#                2. export the "Windows Desktop" preset, pull the icon group out of the exe (icoutils wrestool) and
#                   compare every size pixel for pixel with icon/icon.ico; save the 256 and 32 as PNGs;
#                3. export the "macOS" preset to a .zip on Linux (runner-only: codesign off, ETC2/ASTC on) and
#                   byte-compare Contents/Resources/*.icns with icon/icon.icns;
#                4. the full suite (tools/cloud_suite.sh).
# cloudtest --committed --timeout 40 --artifacts "icon_out/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip icoutils python3-pil >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/app_icon/cloud_icon.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
OUT=$PWD/icon_out
mkdir -p "$OUT"
MODE=${MODE:-verify}
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
if [ "$MODE" = bake ]; then
	"$G" --headless --path . -s tools/app_icon/bake_icon.gd -- --out=res://icon "--prev=$OUT/prev" 2>&1 | grep -E "ICON|ERROR|at: "
	bash tools/godot_import.sh "$G" . "$OUT/import2.log" || exit 1
	mkdir -p "$OUT/icon" "$OUT/uid" && cp -a icon/. "$OUT/icon/" && cp tools/app_icon/*.uid "$OUT/uid/" 2>/dev/null
	ls -la "$OUT/icon" "$OUT/prev"
	echo "ICON bake done"
	exit 0
fi

FAIL=0
echo "ICON step 1: committed files vs a fresh bake"
"$G" --headless --path . -s tools/app_icon/bake_icon.gd -- --check 2>&1 | grep -E "ICON|ERROR|at: " | tee "$OUT/check.txt"
grep -q "ICON CHECK OK" "$OUT/check.txt" || FAIL=1

echo "ICON step 2: Windows export"
TPL_DIR="$HOME/.local/share/godot/export_templates/4.7.2.stable"
mkdir -p "$TPL_DIR" build
wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz -O tpl.zip || { echo "ICON FAIL template download"; exit 1; }
unzip -q tpl.zip "templates/windows_*" "templates/macos*" "templates/version.txt" -d tpl_x && cp -r tpl_x/templates/. "$TPL_DIR/" && rm -rf tpl_x tpl.zip
"$G" --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe >"$OUT/export_win.log" 2>&1
echo "export exit: $?"
grep -iE "error|warn|icon|rcedit|resource" "$OUT/export_win.log" | head -20
if [ -s build/ProjectColony.exe ]; then
	mkdir -p "$OUT/exe"
	wrestool -l build/ProjectColony.exe | tee "$OUT/exe/resources.txt"
	wrestool -x -t 14 build/ProjectColony.exe -o "$OUT/exe/"
	python3 tools/app_icon/compare_ico.py icon/icon.ico "$OUT/exe" "$OUT" || FAIL=1
else
	echo "ICON FAIL no Windows exe"; FAIL=1
fi

echo "ICON step 3: macOS export (zip, on Linux)"
cp project.godot project.godot.bak
grep -q "import_etc2_astc" project.godot || printf '\n[rendering]\n\ntextures/vram_compression/import_etc2_astc=true\n' >>project.godot
cp export_presets.cfg export_presets.cfg.bak
sed -i 's/^codesign\/codesign=3$/codesign\/codesign=0/' export_presets.cfg
"$G" --headless --path . --export-release "macOS" build/mac.zip >"$OUT/export_mac.log" 2>&1
echo "export exit: $?"
grep -iE "error|warn|icon" "$OUT/export_mac.log" | head -20
mv project.godot.bak project.godot; mv export_presets.cfg.bak export_presets.cfg
if [ -s build/mac.zip ]; then
	rm -rf build/mac && mkdir -p build/mac && unzip -q build/mac.zip -d build/mac
	ICNS=$(find build/mac -path "*Contents/Resources/*.icns" | head -1)
	grep -A1 CFBundleIconFile "$(find build/mac -name Info.plist -path '*Contents/Info.plist' | head -1)" | tr -d '\t'
	if [ -n "$ICNS" ] && cmp -s "$ICNS" icon/icon.icns; then echo "ICON mac $ICNS IDENTICAL to icon/icon.icns"
	else echo "ICON FAIL mac icns ${ICNS:-missing} differs from icon/icon.icns"; FAIL=1; fi
	[ -n "$ICNS" ] && cp "$ICNS" "$OUT/exported.icns"
else
	echo "ICON FAIL no macOS zip"; tail -15 "$OUT/export_mac.log"; FAIL=1
fi
rm -rf build

echo "ICON step 4: full suite"
bash tools/cloud_suite.sh 2>&1 | tail -25
[ "${PIPESTATUS[0]}" = 0 ] || FAIL=1
echo "ICON verify $([ $FAIL = 0 ] && echo OK || echo BAD)"
exit $FAIL
