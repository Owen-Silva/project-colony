#!/usr/bin/env bash
# Stage 5 merge guard on cloud (cloudtest, Linux): army-free games must hash exactly as on main. Runs
# tools/army_peace_hash.gd (this tree's copy, on both sides) at BASE_SHA (default: the fork point,
# git merge-base origin/main HEAD; needs --fetch-depth 0) and at the current tree, in parallel on the same runner, and
# diffs the PEACE lines ("PEACE time|raids|info|first_army|compared" info lines excluded; the head's raids lines are echoed).
# Gate (c), coordinator 12-10: a game with a "PEACE first_army <seed> <case> t=<T> ..." line on the head is compared only
# for samples t < T on both sides, and its save / reload line is dropped (the army acted from T on).
# Prints "PEACE SAME n=<lines>" or "PEACE DIFF" plus the first differing lines, and "script errors: N". Env PEACE_* pass through to the tool.
# cloudtest --committed --timeout 30 --fetch-depth 0 --artifacts "peace_out/**" --setup "<godot download, as cloud_suite.sh>" -- "bash tools/cloud_army_peace.sh"
set -u
G=$(pwd)/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE_SHA:-$(git merge-base origin/main HEAD 2>/dev/null)}
[ -n "$BASE" ] || { echo "PEACE base: no merge-base with origin/main (fetch-depth 0?)"; exit 1; }
mkdir -p peace_out
rm -rf ../base_tree
git worktree add -q ../base_tree "$BASE" 2>peace_out/wt.err || { echo "PEACE base checkout failed: $(head -2 peace_out/wt.err)"; exit 1; }
cp tools/army_peace_hash.gd ../base_tree/tools/
echo "PEACE base $(git -C ../base_tree log --oneline -1) head $(git log --oneline -1)"
bash tools/godot_import.sh "$G" ../base_tree peace_out/import_base.log || exit 1
bash tools/godot_import.sh "$G" . peace_out/import_head.log || exit 1
timeout 1500 $G --headless --path ../base_tree -s tools/army_peace_hash.gd >peace_out/base.log 2>&1 &
timeout 1500 $G --headless --path . -s tools/army_peace_hash.gd >peace_out/head.log 2>&1 &
wait
grep -h "^PEACE first_army " peace_out/head.log >peace_out/first_army.txt
# drop samples at t >= first_army and the save / reload line of every game the head saw an army event in
gate_c() {
	awk 'FILENAME == ARGV[1] { split($5, a, "="); fa[$3 " " $4] = a[2] + 0; next }
		{ k = $2 " " $3
		  if (k in fa) {
			if ($4 ~ /^t=/) { split($4, b, "="); if (b[2] + 0 >= fa[k]) next }
			else if ($0 ~ / (save|reload)=/) next
		  }
		  print }' peace_out/first_army.txt "$1"
}
grep -E "^PEACE" peace_out/base.log | grep -v -E "^PEACE (time|raids|info|first_army|compared) " >peace_out/base.all
grep -E "^PEACE" peace_out/head.log | grep -v -E "^PEACE (time|raids|info|first_army|compared) " >peace_out/head.all
gate_c peace_out/base.all >peace_out/base.txt
gate_c peace_out/head.all >peace_out/head.txt
grep -h "PEACE time ms" peace_out/base.log peace_out/head.log
grep -h "PEACE time [0-9]" peace_out/head.log | tr '\n' ' '; echo
grep -h "^PEACE raids " peace_out/head.log
grep -h "^PEACE \(first_army\|compared\) " peace_out/head.log
grep -E "save=" peace_out/head.txt
ERRS=$(cat peace_out/base.log peace_out/head.log | grep -c "SCRIPT ERROR")
N=$(grep -c "" peace_out/head.txt)
RC=0
if grep -q "PEACE DONE" peace_out/head.txt && cmp -s peace_out/base.txt peace_out/head.txt; then
	echo "PEACE SAME n=$N"
else
	echo "PEACE DIFF (base $(grep -c "" peace_out/base.txt) lines, head $N lines)"
	diff peace_out/base.txt peace_out/head.txt | head -20
	RC=1
fi
echo "script errors: $ERRS"
grep -h -m 5 "SCRIPT ERROR" peace_out/base.log peace_out/head.log
[ "$ERRS" = "0" ] || RC=1
exit $RC
