#!/usr/bin/env bash
# Lane space-w2, cloud: the galaxy tests on Windows (win64 console exe under Git Bash) or Linux, so the pinned digests
# in tests/test_space_galaxy.gd are proven equal on both. Judge by the "N passed, M failed" line and "SPACEX OK|BAD".
# All test_space* files take 20 to 40 minutes. A run that is stopped before its summary says so: it proves nothing.
# Only some of them: their name as the first argument, or in ONLY.
# test_orbit_ground: compare its "[ORBIT4 HASH" lines of the two runs. test_orbit_play: its "ORBITPLAY" lines.
# cloudtest --committed --os windows --timeout 90 --artifacts "space_out/**" -- "bash tools/qa/cloud_space_xplat.sh"
set -u
mkdir -p space_out ../godot_dl
REL=https://github.com/godotengine/godot/releases/download/4.7.2-stable
case "$(uname -s)" in
	MINGW*|MSYS*|CYGWIN*) OSN=windows; ZIP=Godot_v4.7.2-stable_win64.exe.zip; G=../godot_dl/Godot_v4.7.2-stable_win64_console.exe ;;
	*) OSN=linux; ZIP=Godot_v4.7.2-stable_linux.x86_64.zip; G=../godot_dl/Godot_v4.7.2-stable_linux.x86_64 ;;
esac
curl -sSL -o ../godot_dl/g.zip "$REL/$ZIP"
# The Windows runner's Git Bash has no unzip
if command -v unzip >/dev/null 2>&1; then
	unzip -q -o ../godot_dl/g.zip -d ../godot_dl
else
	python3 -m zipfile -e ../godot_dl/g.zip ../godot_dl || python -m zipfile -e ../godot_dl/g.zip ../godot_dl
fi
if [ ! -f "$G" ]; then
	echo "SPACEX BAD $OSN (Godot was not unpacked)"
	exit 1
fi
chmod +x "$G" 2>/dev/null
echo "os=$OSN arch=$(uname -m)"
git log --oneline -1 2>/dev/null
"$G" --headless --path . --import >space_out/import.log 2>&1
LIMIT=${LIMIT:-4500}
COLONY_TEST_LOCK=0 COLONY_TEST_ONLY="${1:-${ONLY:-test_space}}" timeout "$LIMIT" "$G" --headless --path . -s tests/run_tests.gd >space_out/suite.log 2>&1
ran=$?
grep -aE "^FAIL|SPACESTAT|SPACEROUTES|ORBIT4|ORBITPLAY|SCRIPT ERROR|Parse Error|^  error|  FAILED|script errors|passed, " space_out/suite.log | head -60
if grep -qE "^[0-9]+ passed, 0 failed" space_out/suite.log && grep -q "^script errors: 0" space_out/suite.log; then
	echo "SPACEX OK $OSN"
elif [ $ran = 124 ] || ! grep -qE "^[0-9]+ passed, " space_out/suite.log; then
	echo "last test: $(grep -aoE "(PASS|FAIL) test_[a-z0-9_.]*:test_[a-z0-9_]+" space_out/suite.log | tail -1)"
	echo "SPACEX BAD $OSN (no summary: stopped or crashed, exit $ran, limit $LIMIT s)"
else
	echo "SPACEX BAD $OSN"
fi
