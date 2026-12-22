#!/usr/bin/env bash
# Windows release export on cloud (cloudtest, Linux runner): installs the 4.7.2 export templates, imports, exports the
# "Windows Desktop" preset (export_presets.cfg: release, x86_64, pck embedded) to build/ProjectColony.exe.
# Prints "EXPORT OK <bytes> <sha256>" or "EXPORT BAD". Log: build/export.log.
# cloudtest --committed --timeout 20 --artifacts "build/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_export_windows.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
TPL_DIR="$HOME/.local/share/godot/export_templates/4.7.2.stable"
mkdir -p build "$TPL_DIR"
if [ ! -f "$TPL_DIR/windows_release_x86_64.exe" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz -O tpl.zip || { echo "template download failed"; echo "EXPORT BAD"; exit 1; }
	rm -rf tpl_x && mkdir tpl_x && unzip -q tpl.zip -d tpl_x
	cp -r tpl_x/templates/. "$TPL_DIR/"
	rm -rf tpl_x tpl.zip
fi
ls "$TPL_DIR" | grep -i windows
bash tools/godot_import.sh "$G" . build/import.log || exit 1
$G --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe >build/export.log 2>&1
echo "export exit: $?"
grep -iE "error|warning" build/export.log | head -30
if [ ! -s build/ProjectColony.exe ]; then
	tail -20 build/export.log
	echo "EXPORT BAD"
	exit 1
fi
ls build
echo "EXPORT OK $(stat -c %s build/ProjectColony.exe) $(sha256sum build/ProjectColony.exe | cut -d' ' -f1)"
