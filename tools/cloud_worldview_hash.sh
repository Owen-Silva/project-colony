#!/usr/bin/env bash
# Lane worldview2: same-game hash check, this tree vs BASE_SHA (default origin/main; needs --fetch-depth 0).
# Runs tools/civlife_trade_hash.gd (full Sim with a primed trade, barter + coin modes; HASH lines = state_hash,
# civ life, trade.canonical()) on both trees over SEEDS, then diffs the HASH lines. Prints "WVHASH equal N of M".
# cloudtest --committed --timeout 40 --fetch-depth 0 --setup "<godot download, as cloud_suite.sh>" -- "bash tools/cloud_worldview_hash.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-origin/main}
SEEDS=${SEEDS:-77,4242,9001,11}
mkdir -p wv_out
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>wv_out/wt.err || { echo "WVHASH base checkout failed: $(head -2 wv_out/wt.err)"; exit 1; }
echo "WVHASH base $(git -C ../base_tree log --oneline -1 | cut -c1-60) head $(git log --oneline -1 | cut -c1-60) seeds $SEEDS"
for side in base head; do
	dir=.
	[ "$side" = "base" ] && dir=../base_tree
	$G --headless --path "$dir" --import >/dev/null 2>&1
	COLONY_HASH_SEEDS=$SEEDS COLONY_HASH_TICKS=${TICKS:-40000} timeout 1500 $G --headless --path "$dir" -s tools/civlife_trade_hash.gd >wv_out/hash_$side.log 2>&1
	grep "^HASH" wv_out/hash_$side.log >wv_out/hash_$side.txt
	echo "== $side"; cat wv_out/hash_$side.txt
done
N=$(wc -l <wv_out/hash_head.txt)
EQ=$(grep -cxFf wv_out/hash_base.txt wv_out/hash_head.txt)
ERRS=$(cat wv_out/hash_*.log | grep -c "SCRIPT ERROR")
echo "WVHASH equal $EQ of $N (base lines $(wc -l <wv_out/hash_base.txt)); script errors: $ERRS"
[ "$N" -gt 0 ] && [ "$EQ" = "$N" ] && [ "$ERRS" = "0" ]
