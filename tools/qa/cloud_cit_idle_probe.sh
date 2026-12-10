#!/usr/bin/env bash
# Lane cit-idle: crew-test probe (tools/cit_crew_probe_idle.gd, pay 5 and 1) and the grow test, on this tree and on
# BASE (default bfab8135, the cit-herd tip). Run from the repo root after the SH setup (Godot in $PWD).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-bfab8135}
rm -rf ../base_src
git clone -q https://github.com/Owen-Silva/project-colony.git ../base_src && git -C ../base_src checkout -q "$BASE"
cp tools/cit_crew_probe_idle.gd ../base_src/tools/
for side in lane base; do
	d=.; [ $side = base ] && d=../base_src
	(cd $d && $G --headless --path . --import >/dev/null 2>&1)
	for p in 5 1; do
		(cd $d && timeout 600 $G --headless --path . -s tools/cit_crew_probe_idle.gd -- --pay=$p --min=11 2>&1) \
			| grep -E "^PROBE|SCRIPT ERROR" | sed "s/^/$side pay$p: /"
	done
	(cd $d && COLONY_TEST_LOCK=0 COLONY_TEST_ONLY=test_cit_grow timeout 900 $G --headless --path . -s tests/run_tests.gd 2>&1) \
		| grep -E "CITGROW|FAIL|summary" | sed "s/^/$side grow: /"
done
