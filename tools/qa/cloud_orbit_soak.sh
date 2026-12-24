#!/usr/bin/env bash
# Lane orbit-join: the long war of tools/qa/orbit_soak.gd in the cloud, headless. SEEDS (default "5 6"), TICKS (60000).
# cloudtest --committed --timeout 120 --artifacts "shots/**" --setup "$SH" -- "bash tools/qa/cloud_orbit_soak.sh"
# Judge by "SOAK GATE OK|BAD" of every seed and the last line "ORBIT SOAK OK|BAD".
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
git log --oneline -1 2>/dev/null
bash tools/godot_import.sh "$G" . || exit 1
mkdir -p shots/soak
bad=0
for s in ${SEEDS:-5 6}; do
	(timeout 6000 "$G" --headless --path . -s tools/qa/orbit_soak.gd -- --ticks=${TICKS:-60000} --seed=$s 2>&1 | head -c 20000000 > shots/soak/$s.log) &
done
wait
for s in ${SEEDS:-5 6}; do
	f=shots/soak/$s.log
	echo "== seed $s"
	grep -aE "^SOAK" $f | grep -vE "^SOAK t=" | cut -c1-900
	grep -aE "^SOAK t=" $f | tail -2
	e=$(grep -acE "SCRIPT ERROR|Parse Error|Error calling|^ERROR" $f)
	echo "errors: $e"
	grep -aE -A2 "SCRIPT ERROR|Parse Error|Error calling|^ERROR" $f | cut -c1-260 | sort | uniq -c | sort -rn | head -8
	grep -aq "^SOAK GATE OK" $f && ! grep -aqE "SCRIPT ERROR|Parse Error|Error calling" $f || bad=1
done
echo "ORBIT SOAK $([ $bad = 0 ] && echo OK || echo BAD)"
exit $bad
