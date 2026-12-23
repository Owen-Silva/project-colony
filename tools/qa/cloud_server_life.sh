#!/usr/bin/env bash
# The friends server for hours on Linux or Windows (tools/qa/server_life.py says what happens in it).
# Judge by the line "SERVER LIFE OK|BAD", never by the exit code of the job.
# cloudtest --committed [--os windows] --timeout <MIN+30> --artifacts "out/life/**" -- "LIFE_MIN=10 bash tools/qa/cloud_server_life.sh"
set -u
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
mkdir -p ../gd out/life
case "$(uname -s)" in
Linux) Z=Godot_v4.7.2-stable_linux.x86_64.zip G=../gd/Godot_v4.7.2-stable_linux.x86_64 I=$G PY=python3 ;;
*) Z=Godot_v4.7.2-stable_win64.exe.zip G=../gd/Godot_v4.7.2-stable_win64.exe I=../gd/Godot_v4.7.2-stable_win64_console.exe PY=python ;;
esac
curl -sSL -o ../gd/g.zip "$REL/$Z" || { echo "SERVER LIFE BAD godot download"; exit 1; }
if [ "$PY" = python3 ]; then unzip -q -o ../gd/g.zip -d ../gd; chmod +x "$G"; else 7z x -y -o../gd ../gd/g.zip >/dev/null; fi
$PY -m pip install -q psutil 2>/dev/null || $PY -m pip install -q --break-system-packages psutil || { echo "SERVER LIFE BAD no psutil"; exit 1; }
bash tools/godot_import.sh "$I" . out/import.log || { echo "SERVER LIFE BAD import"; exit 1; }
export PYTHONUTF8=1
$PY -u tools/qa/server_life.py --godot "$G" --minutes "${LIFE_MIN:-10}" --seed "${LIFE_SEED:-1}" --out out/life 2>&1 | tee out/life/report.txt
exit "${PIPESTATUS[0]}"
