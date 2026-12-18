#!/usr/bin/env bash
# Lane look-lk3: same-runner art build A/B, BASE vs this checkout, so runner noise cancels.
#   bash tools/cloud_look_lk3_artab.sh <BASE ref> [rounds=3]
# Each round runs tools/look_lk1_sheet.gd --time (3 builds + the test_art calibration per process) on both trees,
# order ABBA, then one --strip per tree for the atlas size. Prints
#   "LK3AB <base|lane> round <r>: best ratio <f> build <ms> calib <ms> terrain <ms> plants <ms>"
#   "LK3AB ATLAS <base|lane> <WxH> used_h=<px> sprites=<n>"
#   "LK3AB MEDIAN <base|lane> ratio <f> build <ms> terrain <ms> plants <ms>" and "LK3AB DELTA ratio <+f%> build <+f%>"
# cloudtest --committed --fetch-depth 0 --timeout 40 --setup "<SGL>" -- "bash tools/cloud_look_lk3_artab.sh e4c02c13"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
HERE=$PWD
BASE=${1:?base ref}
ROUNDS=${2:-3}
B=$HERE/../t_lk3ab_base
git worktree add -q --detach "$B" "$BASE" >/dev/null 2>&1 || { echo "LK3AB no tree for $BASE"; exit 1; }
cp "$HERE/tools/look_lk1_sheet.gd" "$B/tools/look_lk1_sheet.gd"
echo "LK3AB base $(git -C "$B" log --oneline -1 | cut -c1-60)"
echo "LK3AB lane $(git -C "$HERE" log --oneline -1 | cut -c1-60)"
for D in "$B" "$HERE"; do (cd "$D" && timeout 600 $G --headless --path . --import >/dev/null 2>&1); done
OUT=$HERE/artifacts/look_lk3_artab
mkdir -p "$OUT"
one() {   # one() <name> <dir> <round>: best-of-3 line from one process
	local raw
	raw=$(cd "$2" && timeout 900 $G --headless --path . -s tools/look_lk1_sheet.gd -- --time 2>&1)
	echo "$raw" | grep -E "SCRIPT ERROR" | head -3
	local best
	best=$(echo "$raw" | grep -E "^LK1T build" | sed -E 's/.*: ([0-9.]+) ms calib ([0-9.]+) ratio ([0-9.]+).*/\3 \1 \2/' | sort -n | head -1)
	local top
	top=$(echo "$raw" | grep -E "^LK1T top recipes")
	local te pl
	te=$(echo "$top" | grep -oE '[0-9.]+, &?"terrain"' | grep -oE '^[0-9.]+' | head -1)
	pl=$(echo "$top" | grep -oE '[0-9.]+, &?"plants"' | grep -oE '^[0-9.]+' | head -1)
	set -- "$1" "$2" "$3" $best
	echo "LK3AB $1 round $3: best ratio ${4:-?} build ${5:-?} calib ${6:-?} terrain ${te:-?} plants ${pl:-?}" | tee -a "$OUT/rows.txt"
}
for r in $(seq 1 "$ROUNDS"); do
	if [ $((r % 2)) -eq 1 ]; then
		one base "$B" "$r"; one lane "$HERE" "$r"
	else
		one lane "$HERE" "$r"; one base "$B" "$r"
	fi
done
for n in base lane; do
	D=$HERE; [ "$n" = base ] && D=$B
	(cd "$D" && timeout 600 $G --headless --path . -s tools/look_lk1_sheet.gd -- --strip="$OUT/strip_$n" 2>&1) \
		| grep -E "^LK1 atlas" | sed -E "s/^LK1 atlas ([0-9x]+) (used_h=[0-9]+) bytes=[0-9]+ (sprites=[0-9]+).*/LK3AB ATLAS $n \1 \2 \3/"
done
med() {   # med <name> <field>: median of a field over the rounds
	grep "^LK3AB $1 " "$OUT/rows.txt" | sed -E "s/.* $2 ([0-9.?]+).*/\1/" | grep -v '?' | sort -n | awk '{a[NR]=$1} END {if (NR) print a[int((NR+1)/2)]; else print "?"}'
}
for n in base lane; do
	echo "LK3AB MEDIAN $n ratio $(med $n ratio) build $(med $n build) terrain $(med $n terrain) plants $(med $n plants)"
done
awk -v rb="$(med base ratio)" -v rl="$(med lane ratio)" -v bb="$(med base build)" -v bl="$(med lane build)" \
	'BEGIN { if (rb > 0 && bb > 0) printf "LK3AB DELTA ratio %+.1f%% build %+.1f%%\n", (rl / rb - 1) * 100, (bl / bb - 1) * 100; else print "LK3AB DELTA ?" }'
