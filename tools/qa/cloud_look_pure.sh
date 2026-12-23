#!/usr/bin/env bash
# Lane look-pure: looking at a panel never changes the world. One cloud run for all of it:
#   1. tests/test_look_pure.gd and the test files round the changed caches (ALSO) on this tree
#   2. the store limit tests of test_look_pure.gd on BASE: must FAIL there (the bug the lane fixed)
#   3. tools/look_pure_long.gd: DAYS game days, every panel read between every two steps, per seed in SEEDS
#   4. the same with --old=1 (reads share the step's answers, as before): must end BAD (the check sees the bug)
# Ends with "LOOKPURE SUMMARY: ...". Needs Godot in the tree (the cloudtest --setup of tools/qa/cloud_cit_herd.sh).
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:-667160247}
DAYS=${DAYS:-6}
OLD_DAYS=${OLD_DAYS:-0.5}
FAMILIES=${FAMILIES:-60}
SEEDS=${SEEDS:-4242 7}
ALSO=${ALSO-test_cit_idle4 test_fix_1222 test_families test_orders test_arms_market test_army_core test_army_orders test_army_wire_supply}
ERR="SCRIPT ERROR|Error calling method"      # callv with a wrong argument prints only the second
PARTS=${PARTS:-tests base long old client}   # client = the real game under xvfb, every screen in turn
OUT=$PWD/lookpure_out
mkdir -p "$OUT"
nproc
bash tools/godot_import.sh "$G" . "$OUT/import.log" || exit 1
want() { case " $PARTS " in *" $1 "*) return 0 ;; esac; return 1; }
if want base; then
	rm -rf ../lp_full ../lp_base
	git clone -q https://github.com/Owen-Silva/project-colony.git ../lp_full
	git -C ../lp_full worktree add -q --detach "$(cd .. && pwd)/lp_base" "$BASE" || exit 1
	cp tests/test_look_pure.gd tests/look_reads.gd tests/look_town.gd ../lp_base/tests/
	bash tools/godot_import.sh "$G" ../lp_base "$OUT/import_base.log" || exit 1
	"$G" --headless --path ../lp_base -s tools/run_test_file.gd -- tests/test_look_pure.gd --only=store_limit >"$OUT/base.log" 2>&1
fi
if want long; then
	for sd in $SEEDS; do
		"$G" --headless --path . -s tools/look_pure_long.gd -- --days="$DAYS" --families="$FAMILIES" --seed="$sd" >"$OUT/long_$sd.log" 2>&1 &
	done
fi
want old && { "$G" --headless --path . -s tools/look_pure_long.gd -- --days="$OLD_DAYS" --families="$FAMILIES" --old=1 >"$OUT/old.log" 2>&1 & }
if want client; then
	xvfb-run -a -s "-screen 0 1280x720x24" "$G" --path . --rendering-driver opengl3 --resolution 1280x720 --audio-driver Dummy --fixed-fps 30 \
		-s tools/qa/look_pure_client.gd -- --ticks="${CLIENT_TICKS:-6000}" >"$OUT/client.log" 2>&1 &
fi
bad=0
if want tests; then
	for f in test_look_pure $ALSO; do
		[ -f "tests/$f.gd" ] || { echo "no tests/$f.gd"; continue; }
		"$G" --headless --path . -s tools/run_test_file.gd -- "tests/$f.gd" >"$OUT/$f.log" 2>&1
		e=$(grep -acE "$ERR" "$OUT/$f.log")
		line=$(grep -aE "^[0-9]+ passed, " "$OUT/$f.log" | tail -1)
		echo "== $f: ${line:-no summary}, script errors $e"
		grep -aE "^FAIL|^  \[|^LOOKPURE" "$OUT/$f.log" | head -20 | cut -c1-600
		grep -aEA2 "$ERR" "$OUT/$f.log" | head -24 | cut -c1-300
		case "$line" in *", 0 failed") [ "$e" = 0 ] || bad=$((bad + 1)) ;; *) bad=$((bad + 1)) ;; esac
	done
	grep -a "^PASS" "$OUT/test_look_pure.log"
fi
wait
base=skipped; long=skipped; old=skipped; client=skipped
if want base; then
	echo "== base $BASE (must fail)"; grep -aE "^PASS|^FAIL|^  \[|passed, |$ERR" "$OUT/base.log" | head -20 | cut -c1-300
	if grep -aq "^FAIL.*store_limit_read" "$OUT/base.log" && ! grep -aqE "$ERR" "$OUT/base.log"; then base="fails as it must"; else base=BAD; bad=$((bad + 1)); fi
fi
if want long; then
	long=ok
	for sd in $SEEDS; do
		echo "== long $sd"; grep -a "^LOOKPURE" "$OUT/long_$sd.log" | tail -4 | cut -c1-900; grep -aEA2 "$ERR" "$OUT/long_$sd.log" | head -12 | cut -c1-300
		grep -aq "^LOOKPURE GATE OK" "$OUT/long_$sd.log" && ! grep -aqE "$ERR" "$OUT/long_$sd.log" || { long=BAD; bad=$((bad + 1)); }
	done
fi
if want old; then
	echo "== old slots (must end BAD)"; grep -a "^LOOKPURE" "$OUT/old.log" | tail -2 | cut -c1-900
	if grep -aqE "^LOOKPURE GATE BAD .* not_made=\[\] differ_at=[0-9]" "$OUT/old.log" && ! grep -aqE "$ERR" "$OUT/old.log"; then old="caught as it must"; else old=BAD; bad=$((bad + 1)); fi
fi
if want client; then
	echo "== client"; grep -a "^LOOKPURE CLIENT" "$OUT/client.log" | tail -4 | cut -c1-1500; grep -aEA2 "$ERR" "$OUT/client.log" | head -18 | cut -c1-300
	if grep -aq "^LOOKPURE CLIENT GATE OK" "$OUT/client.log" && ! grep -aqE "$ERR" "$OUT/client.log"; then client=ok; else client=BAD; bad=$((bad + 1)); fi
fi
echo "LOOKPURE SUMMARY: $bad bad | tests on $(git rev-parse --short HEAD) | base: $base | long: $long | old slots: $old | client: $client"
[ "$bad" = 0 ]
