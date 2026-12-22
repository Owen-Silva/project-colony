#!/usr/bin/env bash
# Lane dev-channel: the "Project Colony Dev" Windows export on cloud (cloudtest, Linux runner). Stamps the runner's
# project.godot (tools/dev_stamp.sh: version "<x.y.z>-dev.<sha>" + build date; the repo is never changed), installs
# the 4.7.2 templates, exports the "Windows Dev" preset (feature tag dev, user dir "Project Colony Dev") to
# build/ProjectColony-dev.exe and writes build/ProjectColony-dev.exe.sha256 ("<hex>  ProjectColony-dev.exe").
# Prints "DEV STAMP <version> <date>" then "EXPORT OK <bytes> <sha256>" or "EXPORT BAD". tools/publish_dev.sh uploads them.
# cloudtest --committed --timeout 20 --artifacts "build/**" --setup "sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq unzip >/dev/null && wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_linux.x86_64.zip -O g.zip && unzip -q g.zip" -- "bash tools/cloud_export_dev.sh"
set -u
G=./Godot_v4.7.2-stable_linux.x86_64
TPL_DIR="$HOME/.local/share/godot/export_templates/4.7.2.stable"
mkdir -p build "$TPL_DIR"
bash tools/dev_stamp.sh | tee build/dev_stamp.txt
grep -q "^DEV STAMP .*-dev\.[0-9a-f]\{7\} " build/dev_stamp.txt || { echo "EXPORT BAD"; exit 1; }
if [ ! -f "$TPL_DIR/windows_release_x86_64.exe" ]; then
	wget -q https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz -O tpl.zip || { echo "template download failed"; echo "EXPORT BAD"; exit 1; }
	rm -rf tpl_x && mkdir tpl_x && unzip -q tpl.zip -d tpl_x
	cp -r tpl_x/templates/. "$TPL_DIR/"
	rm -rf tpl_x tpl.zip
fi
bash tools/godot_import.sh "$G" . build/import.log || exit 1
$G --headless --path . --export-release "Windows Dev" build/ProjectColony-dev.exe >build/export.log 2>&1
echo "export exit: $?"
grep -iE "error|warning" build/export.log | head -30
if [ ! -s build/ProjectColony-dev.exe ]; then
	tail -20 build/export.log
	echo "EXPORT BAD"
	exit 1
fi
H=$(sha256sum build/ProjectColony-dev.exe | cut -d' ' -f1)
echo "$H  ProjectColony-dev.exe" >build/ProjectColony-dev.exe.sha256
ls -la build
echo "EXPORT OK $(stat -c %s build/ProjectColony-dev.exe) $H"
