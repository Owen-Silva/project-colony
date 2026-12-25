#!/usr/bin/env bash
# The SPACE TEST build for Windows, made and started once on a Windows runner (cloudtest --os windows, Git Bash).
# Nothing is published: the exe only leaves the runner as this run's artifact (build/space/ProjectColony-SpaceTest.exe).
#   1. every script loads (space_parse.gd) and the unit tests of the build's name, folder and words pass;
#   2. stamp (space-test-dev.<sha>) and export the preset "Windows Space Test"; size + sha256;
#   3. a made-up save folder of the released game stands beside it (never a real save), listed and hashed before;
#   4. the exe starts from a folder of its own: save folder, title, a new world, a window (40 s), the badge's picture;
#   5. the released game's folder is byte for byte the same, and no other folder of a Colony game was made.
# Judge by "SPACETEST BUILD OK|BAD". Logs: build/**.
# cloudtest --committed --detach --os windows --timeout 40 --artifacts "build/**" -- "bash tools/cloud_export_space_test_win.sh"
set -u
mkdir -p build/space gd
bad() { echo "BAD: $1"; echo "SPACETEST BUILD BAD"; exit 1; }
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
curl -sSL -o gd/g.zip "$REL/Godot_v4.7.2-stable_win64.exe.zip" || bad "godot download"
7z x -y -ogd gd/g.zip >/dev/null
G=gd/Godot_v4.7.2-stable_win64_console.exe
[ -f "$G" ] || G=gd/Godot_v4.7.2-stable_win64.exe
bash tools/godot_import.sh "$G" . build/import.log || bad "import"

timeout 600 "$G" --headless --path . -s tools/qa/space_parse.gd >build/parse.log 2>&1
grep -aE "PARSE|Parse Error|Compile Error" build/parse.log | head -20
grep -q "PARSE GATE OK" build/parse.log || bad "a script does not load"
COLONY_TEST_ONLY=test_dev_build timeout 600 "$G" --headless --path . -s tests/run_tests.gd >build/unit.log 2>&1
grep -aE "FAIL|SCRIPT ERROR|passed" build/unit.log | head -20
grep -qE "[1-9][0-9]* passed, 0 failed" build/unit.log || bad "unit tests"
grep -q "SCRIPT ERROR" build/unit.log && bad "script error in the unit tests"

TPL="$(cygpath "$APPDATA")/Godot/export_templates/4.7.2.stable"
mkdir -p "$TPL"
curl -sSL -o gd/tpl.zip "$REL/Godot_v4.7.2-stable_export_templates.tpz" || bad "template download"
7z x -y -ogd/tpl gd/tpl.zip "templates/windows_*" "templates/version.txt" >/dev/null
cp -r gd/tpl/templates/. "$TPL/"
STAMP_BASE=space-test bash tools/dev_stamp.sh | tee build/dev_stamp.txt
grep -q "^DEV STAMP space-test-dev" build/dev_stamp.txt || bad "stamp"
EXE=build/space/ProjectColony-SpaceTest.exe
"$G" --headless --path . --export-release "Windows Space Test" "$EXE" >build/export.log 2>&1
echo "export exit: $?"
grep -iE "error|warn" build/export.log | head -20
[ -s "$EXE" ] || bad "no exe"
echo "EXPORT OK $EXE $(stat -c %s "$EXE") bytes sha256 $(sha256sum "$EXE" | cut -d' ' -f1)" | tee build/space/SHA256.txt

# The released game's folder, made up here: what the starts below must leave alone.
ROAM="$(cygpath "$APPDATA")/Godot/app_userdata"
OLD="$ROAM/Project Colony"
rm -rf "$ROAM/Project Colony" "$ROAM/Project Colony Dev" "$ROAM/Project Colony Space Test"
mkdir -p "$OLD/saves" "$OLD/worlds/made_up"
echo '{"made":"up","for":"this test"}' >"$OLD/settings.cfg"
head -c 200000 /dev/urandom >"$OLD/saves/made_up.sav"
head -c 100000 /dev/urandom >"$OLD/worlds/made_up/world.dat"
list() { (cd "$OLD" && find . -type d | sort; find . -type f -print0 | sort -z | xargs -0 stat -c "%n %s %Y"; find . -type f -print0 | sort -z | xargs -0 sha256sum); }
list >build/old_before.txt

NBAD=0
no() { echo "NO: $1"; NBAD=$((NBAD + 1)); }
LINES="SCRIPT ERROR|^ERROR:|USER ERROR|crash|Failed to load|Cannot open file|Resource file not found|No loader found|Parse Error|Error calling method"
NOISE="WASAPI|HRESULT|Unreferenced static string|leaked at exit|PagedAllocator"
mkdir -p run_space
cp "$EXE" run_space/
X=run_space/ProjectColony-SpaceTest.exe
start() {   # $1 = label, $2 = seconds, then the arguments
	local l=$1 t=$2 n e
	shift 2
	timeout "$t" "$X" "$@" --log-file "$PWD/build/$l.log" >"build/$l.out" 2>&1
	e=$?
	cat "build/$l.out" >>"build/$l.log"
	n=$(grep -aiE "$LINES" "build/$l.log" | grep -avcE "$NOISE")
	echo "[$l] exit=$e bad_lines=$n log_lines=$(wc -l <"build/$l.log")"
	grep -aiE "$LINES" "build/$l.log" | grep -avE "$NOISE" | head -10
	[ "$n" = 0 ] || no "$l has error lines"
	[ "$e" = 0 ] || { [ "$l" = window ] && [ "$e" = 124 ]; } || no "$l ended with $e"
}
start userdir 120 --headless --quit-after 300 --print-user-dir
D=$(grep -ah "^USER DIR: " build/userdir.log | head -1 | tr -d '\r')
echo "$D"
echo "$D" | grep -qE "/Godot/app_userdata/Project Colony Space Test \(space-test-dev\.[0-9a-f]{7}\)" || no "the save folder or the version"
start title 180 --headless --quit-after 1500
start world 300 --headless --no-title --seed=424242 --quit-after 4000 --music-first=5
start window 40 --no-title --seed=424242
mkdir -p build/shots
start badge 120 --quit-after 3000 --dev-badge-shot="$(cygpath -m "$PWD")/build/shots/badge.png"
ls -l build/shots
grep -ah "UPDATER" build/*.log | tr -d '\r' | sort | uniq -c | head -5

list >build/old_after.txt
if cmp -s build/old_before.txt build/old_after.txt; then echo "RELEASED GAME'S FOLDER: the same ($(grep -c . build/old_after.txt) lines)"
else no "the released game's folder changed"; diff build/old_before.txt build/old_after.txt | head -20; fi
echo "folders on the runner:"; ls "$ROAM"
[ -d "$ROAM/Project Colony Space Test" ] || no "no folder of its own"
[ ! -e "$ROAM/Project Colony Dev" ] || no "the dev build's folder was made"
echo "its own folder:"; ls "$ROAM/Project Colony Space Test" | head -20
echo "SPACETEST BUILD $([ $NBAD = 0 ] && echo OK || echo "BAD ($NBAD)")"
[ $NBAD = 0 ]
