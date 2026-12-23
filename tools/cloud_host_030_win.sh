#!/usr/bin/env bash
# Rehearsal of the friends server on a clean Windows with the real v0.3.0 test build (tools/host_030_test.ps1 does what
# tools/host/HOST.md says). PART=A: set up, play, stop, crash, start with Windows, backups, X. PART=B: from v0.2.11,
# and the mistakes (odd folders, two servers, taken port, full disk).
# The game file is artifact release-windows-v0.3.0 of run $RUN (needs GITHUB_TOKEN: a cloudtest recipe with githubToken);
# the host folder comes from GitHub's own "Source code (zip)" of the commit under test (KITREF=<full sha>: of
# another one, to see the same script on an older kit).
# Judge by "HOST 030 <part> OK|BAD pass=N fail=N". Codes of these throwaway worlds are not printed.
set -u
export MSYS_NO_PATHCONV=1
PART=${PART:-A}; RUN=${RUN:-51436463332}; SRC=${SRC:-74e98f6bf612ed30ac952a802c5220458f62ea07}; R=Owen-Silva/project-colony
bad() { echo "HOST 030 $PART BAD $*"; exit 1; }
OUT="$PWD/host030_out"; mkdir -p "$OUT" ../gd ../new ../old ../dl ../srv
git rev-parse HEAD
GH_TOKEN="${GITHUB_TOKEN:-}" gh run download "$RUN" -R "$R" -n release-windows-v0.3.0 -D ../dl/new 2>&1 | tail -3
ls -la ../dl/new
NEW=$(find ../dl/new -name ProjectColony.exe | head -1); [ -s "$NEW" ] || bad "no v0.3.0 artifact"
sha256sum "$NEW"
curl -sSfL -o ../dl/source.zip "https://github.com/$R/archive/${KITREF:-$(git rev-parse HEAD)}.zip" || bad "no source zip"
curl -sSfL -o ../gd/g.zip "https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip" && 7z x -y -o../gd ../gd/g.zip >/dev/null || bad "godot download"
G="$(cygpath -m "$PWD/../gd/Godot_v4.7.2-stable_win64_console.exe")"
tree() {   # $1 = commit or tag, $2 = folder: that version's source, for its friends
	git cat-file -e "$1^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "refs/tags/$1:refs/tags/$1" 2>/dev/null || git fetch -q --depth 1 origin "$1"
	git archive "$1" | tar -x -C "$2" || bad "no source $1"
	mkdir -p "$2/tools/qa"; cp tools/qa/host_friend.gd "$2/tools/qa/"; cp tools/server_join_check.gd "$2/tools/"
	bash tools/godot_import.sh "$G" "$(cd "$2" && pwd -W)" "$OUT/import_$(basename "$2").log" || bad "import $1"
}
tree "$(git rev-parse "$SRC" 2>/dev/null || echo "$SRC")" ../new
OLDEXE=none
if [ "$PART" = B ]; then
	tree v0.2.11 ../old
	mkdir -p ../dl/old
	curl -sSfL -o ../dl/old/ProjectColony.exe "https://github.com/$R/releases/download/v0.2.11/ProjectColony.exe" || bad "no v0.2.11"
	OLDEXE="$(cygpath -m "$PWD/../dl/old/ProjectColony.exe")"
	cp "$NEW" ../srv/ProjectColony.exe
	S=$(sha256sum "$NEW" | cut -d' ' -f1); echo "$S  ProjectColony.exe" >../srv/ProjectColony.exe.sha256
	U=http://127.0.0.1:8765
	echo "{\"tag_name\":\"v0.3.0\",\"draft\":false,\"prerelease\":false,\"html_url\":\"$U\",\"assets\":[{\"name\":\"ProjectColony.exe\",\"browser_download_url\":\"$U/ProjectColony.exe\"},{\"name\":\"ProjectColony.exe.sha256\",\"browser_download_url\":\"$U/ProjectColony.exe.sha256\"}]}" >../srv/latest.json
	python -m http.server 8765 --bind 127.0.0.1 --directory ../srv >"$OUT/http.log" 2>&1 &
fi
unset GITHUB_TOKEN GH_TOKEN
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/host_030_test.ps1 -Part "$PART" -NewExe "$(cygpath -m "$PWD/$NEW")" -OldExe "$OLDEXE" \
	-SourceZip "$(cygpath -m "$PWD/../dl/source.zip")" -New "$(cd ../new && pwd -W)" -Old "$(cd ../old && pwd -W)" -Godot "$G" -Out "$(cygpath -m "$OUT")" 2>&1 |
	sed -uE 's/\b[A-Z0-9]{4}-[A-Z0-9]{4}\b/XXXX-XXXX/g' | tee "$OUT/rehearsal.txt"
sed -i -E 's/\b[A-Z0-9]{4}-[A-Z0-9]{4}\b/XXXX-XXXX/g' "$OUT"/*.txt "$OUT"/*.log "$OUT"/*.err 2>/dev/null
grep -q "^HOST 030 $PART OK" "$OUT/rehearsal.txt"
