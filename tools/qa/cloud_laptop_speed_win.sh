#!/usr/bin/env bash
# Cloud proof of tools/qa/laptop_speed.py (lane speed-kit), Windows runner only:
# cloudtest --committed --os windows --python 3.12 --timeout 40 --artifacts "speedout/**/*.txt,speedout/**/*.log,speedout/**/*.jsonl" -- "bash tools/qa/cloud_laptop_speed_win.sh"
# The game: the released v0.3.2 exe when it is out, else the same version exported here.
set -u
python -m py_compile tools/qa/laptop_speed.py tools/qa/cloud_laptop_speed_win.py || { echo "LAPTOP KIT CLOUD BAD parse"; exit 1; }
mkdir -p kitexe
URL=https://github.com/Owen-Silva/project-colony/releases/download/v0.3.2/ProjectColony.exe
if curl -fsSL -o kitexe/ProjectColony.exe "$URL"; then
	echo "GAME: the released v0.3.2 exe"
else
	bash tools/cloud_export_smoke_win.sh >export.txt 2>&1
	grep -E "EXPORT OK|SMOKE" export.txt
	cp build/ProjectColony.exe kitexe/ || { tail -20 export.txt; echo "LAPTOP KIT CLOUD BAD no game"; exit 1; }
	echo "GAME: v0.3.2 is not out yet, exported here from $(git rev-parse --short HEAD)"
fi
sha256sum kitexe/ProjectColony.exe
python -u tools/qa/cloud_laptop_speed_win.py kitexe/ProjectColony.exe "$@"
