#!/usr/bin/env bash
# Lane join-5: a subsidised real town before and after the growth rule counts subsidies at every level.
# "old" = BASE (the commit before the rule), "new" = this tree, both run tools/subsidy_ab.gd of THIS tree, once per seed
# and subsidy. BPS "0:2" means 0 bp for 2 days; at 0 bp both sides must end on the same hash.
# cloudtest --committed --fetch-depth 0 --timeout 340 --artifacts "sub_out/*.log" --setup "$SH" -- "BASE=<sha> BPS='5000:36 0:2' bash tools/cloud_subsidy_ab.sh"
set -u
G=$PWD/Godot_v4.7.2-stable_linux.x86_64
BASE=${BASE:?the commit before the rule}
BPS=${BPS:-5000:36 0:2}
SEEDS=${SEEDS:-1 2 3 4}
FAMILIES=${FAMILIES:-60}
OUT=$PWD/sub_out
mkdir -p "$OUT"
rm -rf /tmp/subbase
git worktree add -q /tmp/subbase "$BASE" || exit 1
cp tools/subsidy_ab.gd /tmp/subbase/tools/subsidy_ab.gd
bash tools/godot_import.sh "$G" . "$OUT/import_new.txt" || exit 1
bash tools/godot_import.sh "$G" /tmp/subbase "$OUT/import_old.txt" || exit 1
one() { # <side> <bp:days> <seed>
	local d=. bp=${2%%:*}
	[ "$1" = old ] && d=/tmp/subbase
	"$G" --headless --path "$d" -s tools/subsidy_ab.gd -- --seed="$3" --bp="$bp" --days="${2##*:}" --families="$FAMILIES" >"$OUT/${1}_${bp}_$3.log" 2>&1
	grep -aE "^SUB " "$OUT/${1}_${bp}_$3.log" | sed "s/^/$1 /"
}
export -f one
export G OUT FAMILIES
for b in $BPS; do for s in $SEEDS; do for side in old new; do echo "$side $b $s"; done; done; done |
	xargs -P "$(nproc)" -L 1 bash -c 'one "$@"' _
ERRS=$(cat "$OUT"/*_*.log | grep -ac "SCRIPT ERROR")
want=$(( $(echo $BPS | wc -w) * $(echo $SEEDS | wc -w) * 2 ))
got=$(cat "$OUT"/*_*.log | grep -acE "^SUB END .*hash=")
echo "SUBAB DONE runs=$got of $want script_errors=$ERRS"
[ "$got" = "$want" ] && [ "$ERRS" = 0 ]
