#!/usr/bin/env bash
# Lane coal-way, one cloud run: the helper's guide from its texts, the unit tests that read these words, the bench, the red
# proofs of stone and of coal (each in its own copy), the pictures. Judge by each part's last line. $1 = tests, $2 = red | nored.
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
bash tools/godot_import.sh "$G" . /tmp/imp.log || { echo "IMPORT BAD"; exit 1; }
mkdir -p shots/tests
"$G" --headless --path . -s tools/gen_helper_guide.gd 2>&1 | grep GUIDE
cp server/helper/guide/GUIDE.md server/helper/src/guide.js shots/tests/
git diff --stat -- server/helper
bash tools/qa/cloud_space_tests.sh "$1"
bash tools/qa/cloud_coal_bench.sh
bash tools/qa/cloud_rock_bench.sh | tail -4
if [ "${2:-red}" = red ]; then
	cp -r . /tmp/two
	(cd /tmp/two && HOME=/tmp/two_home XDG_DATA_HOME=/tmp/two_home/share python3 tools/stone_findings.py "$G" test_stone_dry >/tmp/red_stone.log 2>&1) &
	python3 tools/stone_findings.py "$G" test_coal_way >/tmp/red_coal.log 2>&1
	wait
	cut -c1-420 /tmp/red_coal.log
	grep -aE "MISSED|^CLEAN|^FINDINGS" /tmp/red_stone.log | cut -c1-420
fi
bash tools/qa/cloud_coal_way_shots.sh
echo "COAL WAY RUN ENDED"
