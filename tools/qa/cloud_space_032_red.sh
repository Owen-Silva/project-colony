#!/usr/bin/env bash
# SPACE + v0.3.2: the three repairs of the join, each taken out of its own copy: its test must fail there and pass here.
#   colony  sim.gd _load_end: a player without a town here is passed over      (test_space_net, wire, join, second)
#   vessel  order_table.gd: Remove boat goes to the planet of the town         (test_space_wire)
#   births  books.gd + rest.gd as in 3aaf7b4b3: births while the player is away (test_space_rest)
# cloudtest --committed --fetch-depth 0 --timeout 100 --artifacts "shots/**" --setup "$SGL" -- "bash tools/qa/cloud_space_032_red.sh"
# Judge by "RED032 GATE OK|BAD".
set -u
R=$PWD
T=${T:-test_space_net,test_space_wire,test_space_join,test_space_second,test_space_rest,test_space_books}
for c in colony vessel births; do cp -r . "/tmp/$c"; done
sed -i '/if p\.colony == null: continue   # SPACE: a player without a town here/d' /tmp/colony/sim/sim.gd
sed -i 's/, "vessel_del": TOWN//' /tmp/vessel/sim/space/order_table.gd
git show 3aaf7b4b3:sim/space/books.gd >/tmp/births/sim/space/books.gd
git show 3aaf7b4b3:sim/space/rest.gd >/tmp/births/sim/space/rest.gd
bad=0
for f in colony/sim/sim.gd vessel/sim/space/order_table.gd births/sim/space/rest.gd; do
	cmp -s "/tmp/$f" "${f#*/}" && { echo "$f: nothing was taken out"; bad=1; }
done
echo "=== as it is"
bash tools/qa/cloud_space_tests.sh "$T" >now.txt 2>&1
grep -aE "^==|^FAIL|SCRIPT ERROR|Parse Error|^  \[|TESTS GATE" now.txt | cut -c1-300
grep -aq "TESTS GATE OK" now.txt || bad=1
for p in colony:test_space_net,test_space_wire,test_space_join,test_space_second vessel:test_space_wire births:test_space_rest; do
	echo "=== without ${p%%:*}"
	(cd "/tmp/${p%%:*}" && bash tools/qa/cloud_space_tests.sh "${p#*:}") >red.txt 2>&1
	grep -aE "^==|^FAIL|SCRIPT ERROR|Parse Error|^  \[|TESTS GATE" red.txt | cut -c1-300 | head -40
	if grep -aqE "Parse Error" red.txt || ! grep -aqE "^FAIL|SCRIPT ERROR" red.txt; then echo "MISSED ${p%%:*}"; bad=1; else echo "CAUGHT ${p%%:*}"; fi
done
echo "RED032 GATE $([ $bad = 0 ] && echo OK || echo BAD)"
