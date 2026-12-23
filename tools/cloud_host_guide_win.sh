#!/usr/bin/env bash
# HOST.md word by word on a Windows that never had the game (tools/host_guide_test.ps1 does the double-clicks).
# Real files: the v0.2.10 zip from the releases page, then this branch exported as 0.2.11 and 0.2.12 and offered by a
# local copy of the releases page, so the game's own updater does the update.
# Friends are tools/server_join_check.gd run from the matching source. Codes of these throwaway worlds are not printed.
# cloudtest --committed --os windows --timeout 60 --artifacts "guide_out/**" -- "bash tools/cloud_host_guide_win.sh"
set -u
export MSYS_NO_PATHCONV=1
OLD=${OLD:-v0.2.10}
OUT="$PWD/guide_out"; mkdir -p "$OUT" build ../gd ../srv/11 ../srv/12
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o ../gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" && 7z x -y -o../gd ../gd/g.zip >/dev/null || { echo "HOST GUIDE BAD download"; exit 1; }
curl -sSL -o ../gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" && 7z x -y -o../gd/tpl ../gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null || { echo "HOST GUIDE BAD templates"; exit 1; }
TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"; mkdir -p "$TPL"; cp -r ../gd/tpl/templates/. "$TPL/"
G="$(cygpath -m "$PWD/../gd/Godot_v4.7.2-stable_win64_console.exe")"

git fetch -q --depth 1 origin "refs/tags/$OLD:refs/tags/$OLD" 2>/dev/null
mkdir -p ../old && git archive "$OLD" | tar -x -C ../old || { echo "HOST GUIDE BAD no $OLD source"; exit 1; }
bash tools/godot_import.sh "$G" "$(cd ../old && pwd -W)" "$OUT/import_old.log" || { echo "HOST GUIDE BAD import old"; exit 1; }
cp project.godot ../project.godot.keep
for V in 11 12; do
	sed -i "s/^config\/version=.*/config\/version=\"0.2.$V\"/" project.godot
	bash tools/godot_import.sh "$G" . "$OUT/import_$V.log" || { echo "HOST GUIDE BAD import"; exit 1; }
	"$G" --headless --path . --export-release "Windows Desktop" build/ProjectColony.exe >"$OUT/export_$V.log" 2>&1
	[ -s build/ProjectColony.exe ] || { tail -15 "$OUT/export_$V.log"; echo "HOST GUIDE BAD export"; exit 1; }
	mv build/ProjectColony.exe "../srv/$V/"
	SHA=$(sha256sum "../srv/$V/ProjectColony.exe" | cut -d' ' -f1); echo "$SHA  ProjectColony.exe" >"../srv/$V/ProjectColony.exe.sha256"
	B=http://127.0.0.1:8765/$V
	echo "{\"tag_name\":\"v0.2.$V\",\"draft\":false,\"prerelease\":false,\"html_url\":\"$B\",\"assets\":[{\"name\":\"ProjectColony.exe\",\"browser_download_url\":\"$B/ProjectColony.exe\"},{\"name\":\"ProjectColony.exe.sha256\",\"browser_download_url\":\"$B/ProjectColony.exe.sha256\"}]}" >"../srv/$V/latest.json"
	echo "exported 0.2.$V $SHA"
done
cp ../project.godot.keep project.godot
python -m http.server 8765 --bind 127.0.0.1 --directory ../srv >"$OUT/http.log" 2>&1 &
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/host_guide_test.ps1 -Repo "$(pwd -W)" -OldRepo "$(cd ../old && pwd -W)" -Godot "$G" -Out "$(cygpath -m "$OUT")" -Tag "$OLD" 2>&1 |
	sed -uE 's/\b[A-Z0-9]{4}-[A-Z0-9]{4}\b/XXXX-XXXX/g' | tee "$OUT/guide.txt"
sed -i -E 's/\b[A-Z0-9]{4}-[A-Z0-9]{4}\b/XXXX-XXXX/g' "$OUT"/*.txt "$OUT"/*.log 2>/dev/null
grep -q '^HOST GUIDE OK' "$OUT/guide.txt"
